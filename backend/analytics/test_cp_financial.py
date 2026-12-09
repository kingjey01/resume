"""Tests du suivi financier privé des Chefs de Promotion."""
from datetime import date, datetime
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase
from django.urls import reverse
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import (
    Course, Filiere, Promotion, Summary, Universite,
)
from analytics.models import CommissionPayment, CommissionRate
from payments.models import Purchase, Service
from users.models import UserProfile


class CPFinancialTests(TestCase):
    def setUp(self):
        self.universite = Universite.objects.create(nom='UNIKIN')
        self.filiere = Filiere.objects.create(nom='Informatique')
        self.promotion = Promotion.objects.create(nom='L2')
        self.course = Course.objects.create(
            nom='Algorithmique', filiere='Informatique', university='UNIKIN',
        )
        self.course.universites.add(self.universite)
        self.course.filieres.add(self.filiere)
        self.course.promotions.add(self.promotion)

        self.cp = self._user('cp1', 'CP')
        self.cp2 = self._user('cp2', 'CP')
        self.student = self._user('etudiant', 'ETUDIANT')
        self.client = APIClient()

        self.november = timezone.make_aware(
            datetime(2026, 11, 15, 12, 0),
            timezone.get_default_timezone(),
        )
        self.october = timezone.make_aware(
            datetime(2026, 10, 15, 12, 0),
            timezone.get_default_timezone(),
        )

    def _user(self, username, groupe):
        user = User.objects.create_user(username=username, password='x')
        UserProfile.objects.create(
            user=user, groupe=groupe, universite=self.universite,
            filiere=self.filiere, promotion=self.promotion,
        )
        return user

    def _summary(self, author, titre, created_at=None, validated=True):
        summary = Summary.objects.create(
            titre=titre, texte_resume='Contenu', course=self.course,
            author_type='ai', author_user=author, prix=Decimal('5000.00'),
            is_validated=validated,
        )
        if created_at:
            Summary.objects.filter(pk=summary.pk).update(created_at=created_at)
        return summary

    def _sale(self, summary, buyer=None, amount='5000.00',
              status='completed', completed_at=None):
        buyer = buyer or self.student
        suffix = f'{summary.id}-{buyer.id}-{Purchase.objects.count()}'
        return Purchase.objects.create(
            user=buyer, summary=summary, amount=Decimal(amount),
            payment_method='mobile_money', status=status,
            transaction_id=f'txn-{suffix}',
            completed_at=completed_at or self.november,
        )

    def _dashboard(self, user=None, **params):
        self.client.force_authenticate(user=user or self.cp)
        payload = {'period': 'month', 'month': '2026-11'}
        payload.update(params)
        return self.client.get(reverse('cp-financial-summary'), payload)

    def test_scenario_a_b_12_sur_20_et_commission_40(self):
        summaries = [
            self._summary(self.cp, f'Résumé {i}', created_at=self.november)
            for i in range(20)
        ]
        buyers = [self.student, self.cp2, self._user('etudiant2', 'ETUDIANT')]
        for i in range(12):
            self._sale(summaries[i], buyer=buyers[i % len(buyers)])

        response = self._dashboard()

        self.assertEqual(response.status_code, 200)
        data = response.data
        self.assertEqual(data['production']['generated_count'], 20)
        self.assertEqual(data['sales']['sold_summaries_count'], 12)
        self.assertEqual(data['sales']['sold_generated_in_period'], 12)
        self.assertEqual(data['unsold']['count'], 8)
        self.assertEqual(data['commercialization_rate'], 60.0)
        self.assertEqual(data['sales']['amount'], '60000.00')
        self.assertEqual(data['commission']['acquired'], '18000.00')
        self.assertEqual(data['commission']['platform_share'], '36000.00')
        self.assertEqual(data['commission']['paid'], '0.00')
        self.assertEqual(data['commission']['remaining'], '18000.00')
        self.assertTrue(data['commission']['payment_tracking_available'])

    def test_scenario_c_abonnements_exclus(self):
        summary = self._summary(self.cp, 'Résumé payant', self.november)
        self._sale(summary, amount='5000.00')
        service = Service.objects.create(
            nom='QCM', description='QCM', type='basic',
            price=Decimal('9000.00'), currency='CDF', duree_mois=1,
        )
        Purchase.objects.create(
            user=self.student, service=service, amount=Decimal('9000.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='abo-cp-fin-1', completed_at=self.november,
        )

        data = self._dashboard().data
        self.assertEqual(data['sales']['amount'], '5000.00')
        self.assertEqual(data['commission']['acquired'], '1500.00')

    def test_scenario_d_vente_d_un_mois_precedent(self):
        old = self._summary(self.cp, 'Ancien résumé', created_at=self.october)
        self._sale(old, amount='5000.00', completed_at=self.november)

        data = self._dashboard().data
        self.assertEqual(data['production']['generated_count'], 0)
        self.assertEqual(data['sales']['sold_summaries_count'], 1)
        self.assertEqual(data['sales']['sold_generated_in_period'], 0)
        self.assertEqual(data['unsold']['count'], 0)
        self.assertEqual(data['sales']['amount'], '5000.00')
        self.assertEqual(data['commission']['acquired'], '1500.00')

    def test_scenario_e_remboursement_exclu(self):
        sold = self._summary(self.cp, 'Vendu', self.november)
        refunded = self._summary(self.cp, 'Remboursé', self.november)
        self._sale(sold, amount='5000.00')
        self._sale(refunded, amount='5000.00', status='refunded')

        data = self._dashboard().data
        self.assertEqual(data['sales']['sold_summaries_count'], 1)
        self.assertEqual(data['sales']['amount'], '5000.00')
        self.assertEqual(data['commission']['acquired'], '1500.00')

    def test_scenario_f_isolation_entre_cp(self):
        mine = self._summary(self.cp, 'Mon résumé', self.november)
        other = self._summary(self.cp2, 'Résumé CP2', self.november)
        self._sale(mine, amount='5000.00')
        self._sale(other, amount='9000.00')

        self.client.force_authenticate(user=self.cp)
        response = self.client.get(
            reverse('cp-financial-sales'),
            {'period': 'month', 'month': '2026-11'},
        )
        self.assertEqual(response.status_code, 200)
        titres = [r['summary_title'] for r in response.data['results']]
        self.assertEqual(titres, ['Mon résumé'])
        self.assertEqual(response.data['count'], 1)

        data = self._dashboard(self.cp).data
        self.assertEqual(data['sales']['amount'], '5000.00')

    def test_acces_refuses_aux_non_cp_et_anonymes(self):
        self.client.force_authenticate(user=self.student)
        self.assertEqual(self._dashboard(self.student).status_code, 403)

        self.client.force_authenticate(user=None)
        response = self.client.get(
            reverse('cp-financial-summary'),
            {'period': 'month', 'month': '2026-11'},
        )
        self.assertIn(response.status_code, (401, 403))

    def test_plusieurs_acheteurs_meme_resume(self):
        summary = self._summary(self.cp, 'Résumé partagé', self.november)
        second = self._user('etudiant3', 'ETUDIANT')
        self._sale(summary, amount='5000.00')
        self._sale(summary, buyer=second, amount='5000.00')

        data = self._dashboard().data
        self.assertEqual(data['sales']['sold_summaries_count'], 1)
        self.assertEqual(data['sales']['transaction_count'], 2)
        self.assertEqual(data['sales']['amount'], '10000.00')
        self.assertEqual(data['commission']['acquired'], '3000.00')

    def test_mois_invalide_et_periode_trop_longue(self):
        self.client.force_authenticate(user=self.cp)
        response = self.client.get(
            reverse('cp-financial-summary'),
            {'period': 'month', 'month': '2026-13'},
        )
        self.assertEqual(response.status_code, 400)

        response = self.client.get(
            reverse('cp-financial-summary'),
            {
                'period': 'custom',
                'start_date': '2024-01-01',
                'end_date': '2026-01-01',
            },
        )
        self.assertEqual(response.status_code, 400)

    def test_paiement_confirme_et_statut(self):
        summary = self._summary(self.cp, 'Résumé payé', self.november)
        self._sale(summary, amount='60000.00')
        CommissionPayment.objects.create(
            beneficiary_type='cp', user=self.cp,
            period_start=date(2026, 11, 1), period_end=date(2026, 11, 30),
            amount=Decimal('5000.00'), reference='pay-cp-1',
            confirmed_at=self.november,
        )
        CommissionPayment.objects.create(
            beneficiary_type='cp', user=self.cp,
            period_start=date(2026, 11, 1), period_end=date(2026, 11, 30),
            amount=Decimal('99000.00'), reference='pay-cp-unconfirmed',
            confirmed_at=None,
        )

        data = self._dashboard().data
        self.assertEqual(data['commission']['acquired'], '18000.00')
        self.assertEqual(data['commission']['paid'], '5000.00')
        self.assertEqual(data['commission']['remaining'], '13000.00')
        self.assertEqual(data['commission']['status'], 'partial')
        self.assertEqual(len(data['commission']['payments']), 1)

    def test_taux_historique(self):
        CommissionRate.objects.create(
            effective_from=timezone.make_aware(
                datetime(2026, 12, 1, 0, 0),
                timezone.get_default_timezone(),
            ),
            cp_rate=Decimal('40.00'),
            president_rate=Decimal('10.00'),
            platform_rate=Decimal('50.00'),
        )
        summary = self._summary(self.cp, 'Décembre', self.november)
        self._sale(
            summary, amount='10000.00',
            completed_at=timezone.make_aware(
                datetime(2026, 12, 10, 12, 0),
                timezone.get_default_timezone(),
            ),
        )
        data = self._dashboard(month='2026-12').data
        self.assertEqual(data['commission']['acquired'], '4000.00')
        self.assertEqual(data['commission']['platform_share'], '5000.00')

    def test_rapport_pdf_cp(self):
        summary = self._summary(self.cp, 'PDF', self.november)
        self._sale(summary, amount='5000.00')
        self.client.force_authenticate(user=self.cp)
        response = self.client.get(
            reverse('cp-financial-pdf'),
            {'period': 'month', 'month': '2026-11'},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Content-Type'], 'application/pdf')
        self.assertTrue(response.content.startswith(b'%PDF'))

    def test_pagination_historique(self):
        for i in range(25):
            summary = self._summary(self.cp, f'Résumé {i}', self.november)
            self._sale(summary)
        self.client.force_authenticate(user=self.cp)
        response = self.client.get(
            reverse('cp-financial-sales'),
            {'period': 'month', 'month': '2026-11', 'page': 2, 'page_size': 10},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['count'], 25)
        self.assertEqual(len(response.data['results']), 10)
        self.assertEqual(response.data['page'], 2)
        self.assertEqual(response.data['total_pages'], 3)
