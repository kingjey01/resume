"""Tests du tableau de bord financier des présidents de CP."""
from datetime import date, datetime
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase
from django.urls import reverse
from django.utils import timezone
from rest_framework.test import APIClient

from analytics.models import CommissionPayment, PresidentMandate
from courses.models import Course, Filiere, Promotion, Summary, Universite
from payments.models import Purchase
from users.models import UserProfile


class PresidentFinancialTests(TestCase):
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

        self.president = self._user('president', 'CP')
        self.president2 = self._user('president2', 'CP')
        self.cp1 = self._user('cp1', 'CP')
        self.cp2 = self._user('cp2', 'CP')
        self.student = self._user('student', 'ETUDIANT')
        PresidentMandate.objects.create(
            president=self.president, universite=self.universite,
            academic_year='2025-2026', start_date=date(2026, 1, 1),
            end_date=date(2026, 12, 31),
        )
        self.november = timezone.make_aware(
            datetime(2026, 11, 15, 12, 0),
            timezone.get_default_timezone(),
        )
        self.client = APIClient()

    def _user(self, username, groupe):
        user = User.objects.create_user(username=username, password='x')
        UserProfile.objects.create(
            user=user, groupe=groupe, universite=self.universite,
            filiere=self.filiere, promotion=self.promotion,
        )
        return user

    def _sale(self, cp, amount, when=None):
        summary = Summary.objects.create(
            titre=f'Résumé {cp.username}', texte_resume='Contenu',
            course=self.course, author_type='ai', author_user=cp,
            prix=Decimal(amount), is_validated=True,
        )
        return Purchase.objects.create(
            user=self.student, summary=summary, amount=Decimal(amount),
            payment_method='mobile_money', status='completed',
            transaction_id=f'txn-{summary.id}-{Purchase.objects.count()}',
            completed_at=when or self.november,
        )

    def _get(self, user=None, **params):
        self.client.force_authenticate(user=user or self.president)
        payload = {'period': 'month', 'month': '2026-11'}
        payload.update(params)
        return self.client.get(reverse('president-financial-summary'), payload)

    def test_commission_president_10_pourcent(self):
        self._sale(self.cp1, '10000.00')
        self._sale(self.cp2, '20000.00')

        response = self._get()
        self.assertEqual(response.status_code, 200)
        data = response.data
        self.assertEqual(data['sales_amount'], '30000.00')
        self.assertEqual(data['commission']['acquired'], '3000.00')
        self.assertEqual(data['cp_count'], 2)
        self.assertEqual(len(data['by_cp']), 2)

    def test_paiement_partiel_president(self):
        self._sale(self.cp1, '10000.00')
        CommissionPayment.objects.create(
            beneficiary_type='president', user=self.president,
            universite=self.universite,
            period_start=date(2026, 11, 1), period_end=date(2026, 11, 30),
            amount=Decimal('500.00'), reference='pres-pay-1',
            confirmed_at=self.november,
        )
        data = self._get().data
        self.assertEqual(data['commission']['paid'], '500.00')
        self.assertEqual(data['commission']['remaining'], '500.00')
        self.assertEqual(data['commission']['status'], 'partial')

    def test_vente_hors_mandat_exclue(self):
        self._sale(self.cp1, '10000.00', when=timezone.make_aware(
            datetime(2025, 11, 15, 12, 0),
            timezone.get_default_timezone(),
        ))
        data = self._get().data
        self.assertEqual(data['sales_amount'], '0.00')
        self.assertEqual(data['commission']['acquired'], '0.00')

    def test_acces_reserve_aux_presidents(self):
        self.client.force_authenticate(user=self.cp1)
        self.assertEqual(self._get(self.cp1).status_code, 403)
        self.client.force_authenticate(user=self.president2)
        self.assertEqual(self._get(self.president2).status_code, 403)

    def test_rapport_pdf_president(self):
        self._sale(self.cp1, '10000.00')
        self.client.force_authenticate(user=self.president)
        response = self.client.get(
            reverse('president-financial-pdf'),
            {'period': 'month', 'month': '2026-11'},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response['Content-Type'], 'application/pdf')
        self.assertTrue(response.content.startswith(b'%PDF'))

    def test_dashboard_web_president(self):
        self._sale(self.cp1, '10000.00')
        self.client.force_login(self.president)
        response = self.client.get(
            '/president-dashboard/',
            {'period': 'month', 'month': '2026-11'},
        )
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'Tableau de bord président')

    def test_historique_ventes(self):
        self._sale(self.cp1, '10000.00')
        self.client.force_authenticate(user=self.president)
        response = self.client.get(
            reverse('president-financial-sales'),
            {'period': 'month', 'month': '2026-11'},
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['count'], 1)
        self.assertEqual(response.data['results'][0]['cp_name'], 'cp1')
