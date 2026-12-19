"""Tests — Tâche 78 : fiabilisation des paiements FlexPay.

Exécuter avec les settings de test (tâches Celery synchrones) :

    python manage.py test payments.tests_reconciliation \
        --settings=resume_backend.settings_test

Les appels réseau vers FlexPay sont simulés (`requests.get` est substitué) :
aucun test n'atteint le fournisseur réel.
"""

import json
import sys
from datetime import timedelta
from decimal import Decimal
from unittest.mock import patch

import requests
from django.contrib.auth.models import User
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import RefreshToken

from courses.models import Course, Summary
from .models import Abonnement, Purchase, Service
from .flexpay_reconciliation import (
    reconcilier_paiements_flexpay,
    verifier_purchase_flexpay,
)

try:
    sys.stdout.reconfigure(encoding='utf-8')
    sys.stderr.reconfigure(encoding='utf-8')
except Exception:
    pass


class _FakeResponse:
    """Réponse HTTP minimale imitant `requests.Response`."""

    def __init__(self, data, status_code=200):
        self.data = data
        self.status_code = status_code

    def raise_for_status(self):
        if self.status_code >= 400:
            raise requests.HTTPError(f'HTTP {self.status_code}')

    def json(self):
        return self.data


def _reponse_flexpay(
    *,
    code='0',
    statut='0',
    reference='REF-78',
    amount='5000',
    currency='CDF',
    avec_transaction=True,
):
    data = {'code': code, 'message': 'OK'}
    if avec_transaction:
        data['transaction'] = {
            'reference': reference,
            'orderNumber': 'ORDER-78',
            'status': statut,
            'amount': amount,
            'amountCustomer': amount,
            'currency': currency,
            'createdAt': '2026-11-13T16:00:00Z',
            'customer': {'phone': '+243990000000'},  # ne doit pas être stocké
        }
    return _FakeResponse(data)


@override_settings(
    FLEXPAY_API_TOKEN='jeton-de-test',
    FLEXPAY_CHECK_URL='',
    DEBUG=True,
    ENABLE_CATALOG_CACHE=False,
)
class ReconciliationFlexPayTest(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.user = User.objects.create_user(
            username='t78_etudiant', password='testpass123',
        )
        cls.payeur = User.objects.create_user(
            username='t78_payeur', password='testpass123',
        )
        cls.service = Service.objects.create(
            nom='QCM t78', description='QCM',
            type='basic', price=5000, currency='CDF',
            duree_mois=1, quota_qcm_mensuel=10,
        )
        cls.course = Course.objects.create(
            nom='Cours t78', filiere='Filière t78',
            university='Université t78',
        )
        cls.summary = Summary.objects.create(
            titre='Résumé t78', texte_resume='Contenu',
            course=cls.course, author_type='cp',
            is_validated=True, prix=2000,
        )

    def _achat(self, **extra):
        defaults = dict(
            user=self.user,
            service=self.service,
            amount=Decimal('5000.00'),
            payment_method='mobile_money',
            source='flexpay',
            status='pending',
            transaction_id='REF-78',
            provider_order_number='ORDER-78',
        )
        defaults.update(extra)
        return Purchase.objects.create(**defaults)

    def _client(self, user=None):
        client = APIClient()
        token = str(RefreshToken.for_user(user or self.user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    # ── Mécanisme 2 : interrogation directe ───────────────────────────────

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_succes_confirme_et_cree_un_seul_abonnement(self, get):
        get.return_value = _reponse_flexpay()
        achat = self._achat()

        with self.captureOnCommitCallbacks(execute=True):
            resultat = verifier_purchase_flexpay(achat.id)

        self.assertEqual(resultat, 'completed')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')
        self.assertIsNotNone(achat.completed_at)
        self.assertIsNone(achat.next_check_at)
        self.assertFalse(achat.needs_review)
        self.assertEqual(Abonnement.objects.filter(user=self.user).count(), 1)

        # Deuxième passe : aucun nouvel appel réseau ni nouvel abonnement.
        get.reset_mock()
        self.assertEqual(verifier_purchase_flexpay(achat.id), 'completed')
        get.assert_not_called()
        self.assertEqual(Abonnement.objects.filter(user=self.user).count(), 1)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_achat_de_resume_confirme_sans_abonnement(self, get):
        get.return_value = _reponse_flexpay(
            reference='REF-RESUME', amount='2000',
        )
        achat = self._achat(
            user=self.payeur, service=None, summary=self.summary,
            amount=Decimal('2000.00'), transaction_id='REF-RESUME',
        )

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'completed')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')
        # Le droit d'accès au résumé découle de la ligne Purchase complétée.
        self.assertFalse(Abonnement.objects.exists())

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_montant_different_ne_credite_pas(self, get):
        get.return_value = _reponse_flexpay(amount='100')
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'needs_review')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')
        self.assertTrue(achat.needs_review)
        self.assertIsNone(achat.next_check_at)
        self.assertFalse(Abonnement.objects.exists())

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_reference_differente_ne_credite_pas(self, get):
        get.return_value = _reponse_flexpay(reference='AUTRE-REF')
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'needs_review')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')
        self.assertTrue(achat.needs_review)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_devise_differente_ne_credite_pas(self, get):
        get.return_value = _reponse_flexpay(currency='USD')
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'needs_review')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')
        self.assertTrue(achat.needs_review)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_paiement_encore_en_cours_reste_en_attente(self, get):
        get.return_value = _reponse_flexpay(statut='2')
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'pending')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')
        self.assertEqual(achat.check_attempts, 1)
        self.assertIsNotNone(achat.last_checked_at)
        self.assertIsNotNone(achat.next_check_at)
        self.assertFalse(achat.needs_review)
        self.assertFalse(Abonnement.objects.exists())

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_api_indisponible_conserve_l_attente_et_replanifie(self, get):
        get.side_effect = requests.ConnectionError('réseau indisponible')
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'error')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')
        self.assertIn('indisponible', achat.reconciliation_note)
        self.assertIsNotNone(achat.next_check_at)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_echec_flexpay_marque_failed_sans_attribution(self, get):
        get.return_value = _reponse_flexpay(statut='1')
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'failed')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'failed')
        self.assertIsNone(achat.next_check_at)
        self.assertFalse(Abonnement.objects.exists())

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_echec_local_ne_devient_jamais_un_succes(self, get):
        achat = self._achat(status='failed')
        self.assertEqual(verifier_purchase_flexpay(achat.id), 'failed')
        get.assert_not_called()
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'failed')

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_source_non_flexpay_ignoree(self, get):
        achat = self._achat(source='apple', apple_transaction_id='APPLE-1')
        self.assertEqual(verifier_purchase_flexpay(achat.id), 'ignored')
        get.assert_not_called()
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_order_number_absent_requiert_investigation(self, get):
        achat = self._achat(provider_order_number=None)
        self.assertEqual(verifier_purchase_flexpay(achat.id), 'unverifiable')
        get.assert_not_called()
        achat.refresh_from_db()
        self.assertTrue(achat.needs_review)
        self.assertIsNone(achat.next_check_at)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_reponse_sans_transaction_ne_confirme_pas(self, get):
        get.return_value = _reponse_flexpay(avec_transaction=False)
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'pending')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')
        self.assertFalse(Abonnement.objects.exists())

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_aucune_donnee_client_dans_l_audit(self, get):
        get.return_value = _reponse_flexpay()
        achat = self._achat()

        verifier_purchase_flexpay(achat.id)
        achat.refresh_from_db()
        audit = achat.provider_last_response
        self.assertIsInstance(audit, dict)
        self.assertNotIn('customer', json.dumps(audit))
        self.assertEqual(audit['transaction']['status'], '0')

    # ── Balayage périodique ────────────────────────────────────────────────

    @patch('payments.flexpay_reconciliation.verifier_purchase_flexpay')
    def test_balayage_ne_traite_que_les_echeances_dues(self, verifier):
        verifier.return_value = 'pending'
        maintenant = timezone.now()
        due = self._achat(transaction_id='REF-DUE', next_check_at=None)
        future = self._achat(
            transaction_id='REF-FUTUR', provider_order_number='ORDER-2',
            next_check_at=maintenant + timedelta(hours=1),
        )

        resultats = reconcilier_paiements_flexpay(limit=50)

        appeles = [appel.args[0] for appel in verifier.call_args_list]
        self.assertIn(due.id, appeles)
        self.assertNotIn(future.id, appeles)
        self.assertEqual(resultats.get('pending'), len(appeles))

    # ── Mécanisme 1 : callback FlexPay ─────────────────────────────────────

    def test_callback_tardif_d_echec_n_ecrase_pas_un_succes(self):
        achat = self._achat(status='completed')
        reponse = self.client.post(
            '/api/flexpay-callback/',
            data=json.dumps({'code': '1', 'reference': 'REF-78'}),
            content_type='application/json',
        )
        self.assertEqual(reponse.status_code, 200)
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_verification_puis_callback_ne_double_pas_l_abonnement(self, get):
        get.return_value = _reponse_flexpay()
        achat = self._achat()

        self.assertEqual(verifier_purchase_flexpay(achat.id), 'completed')
        self.assertEqual(Abonnement.objects.count(), 1)

        # Callback de succès reçu après la réconciliation : doit répondre
        # « déjà confirmé » sans recréer d'abonnement.
        reponse = self.client.post(
            '/api/flexpay-callback/',
            data=json.dumps({'code': '0', 'reference': 'REF-78'}),
            content_type='application/json',
        )
        self.assertEqual(reponse.status_code, 200)
        self.assertEqual(reponse.json().get('id'), '1')
        self.assertEqual(Abonnement.objects.count(), 1)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_callback_de_succes_est_idempotent(self, get):
        get.return_value = _reponse_flexpay()
        achat = self._achat()
        charge = json.dumps({'code': '0', 'reference': 'REF-78',
                             'orderNumber': 'ORDER-78'})

        for _ in range(3):
            reponse = self.client.post(
                '/api/flexpay-callback/', data=charge,
                content_type='application/json',
            )
            self.assertEqual(reponse.status_code, 200)

        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')
        self.assertEqual(Abonnement.objects.count(), 1)

    # ── Endpoint de statut lu par le front ─────────────────────────────────

    def test_endpoint_statut_expose_l_etat_de_verification(self):
        achat = self._achat(needs_review=True)

        reponse = self._client().get(
            f'/api/purchases/check-status/{achat.transaction_id}/'
        )
        self.assertEqual(reponse.status_code, 200)
        data = reponse.json()
        self.assertEqual(data['status'], 'pending')
        self.assertEqual(data['verification_state'], 'review')
        self.assertTrue(data['needs_review'])

    def test_endpoint_statut_confirme_est_lisible_par_le_payeur(self):
        achat = self._achat(
            user=self.user, payer=self.payeur, status='completed',
        )
        reponse = self._client(self.payeur).get(
            f'/api/purchases/check-status/{achat.transaction_id}/'
        )
        self.assertEqual(reponse.status_code, 200)
        self.assertEqual(reponse.json()['verification_state'], 'confirmed')

    def test_endpoint_statut_refuse_un_tiers(self):
        achat = self._achat()
        intrus = User.objects.create_user(
            username='t78_intrus', password='testpass123',
        )
        reponse = self._client(intrus).get(
            f'/api/purchases/check-status/{achat.transaction_id}/'
        )
        self.assertEqual(reponse.status_code, 404)

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_reference_egale_au_numero_de_commande_acceptee(self, get):
        get.return_value = _reponse_flexpay(reference='ORDER-78')
        achat = self._achat()
        self.assertEqual(verifier_purchase_flexpay(achat.id), 'completed')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')
        self.assertEqual(achat.transaction_id, 'REF-78')
        self.assertEqual(achat.provider_order_number, 'ORDER-78')

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_reference_marchand_acceptee(self, get):
        get.return_value = _reponse_flexpay(reference='REF-78')
        achat = self._achat()
        self.assertEqual(verifier_purchase_flexpay(achat.id), 'completed')
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')

    @patch('payments.flexpay_reconciliation.requests.get')
    def test_numero_commande_dans_reference_sans_order_local(self, get):
        data = _reponse_flexpay().json()
        data['transaction']['reference'] = '61619193243820044887'
        data['transaction']['orderNumber'] = '61619193243820044887'
        get.return_value = _FakeResponse(data)
        achat = self._achat(provider_order_number=None)
        achat.provider_order_number = None
        achat.save(update_fields=['provider_order_number'])
        res = verifier_purchase_flexpay(achat.id)
        self.assertIn(res, ('unverifiable', 'needs_review'))
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'pending')

    @override_settings(FLEXPAY_API_TOKEN='jeton-de-test', FLEXPAY_CHECK_URL='')
    @patch('payments.flexpay_reconciliation.requests.get')
    def test_callback_avec_reference_egale_order_number(self, get):
        data = _reponse_flexpay(reference='ORDER-78').json()
        get.return_value = _FakeResponse(data)
        achat = self._achat(provider_order_number='ORDER-78')
        rep = self.client.post(
            '/api/flexpay-callback/',
            data=json.dumps({'code': '0', 'reference': 'ORDER-78',
                             'orderNumber': 'ORDER-78'}),
            content_type='application/json')
        self.assertEqual(rep.status_code, 200)
        achat.refresh_from_db()
        self.assertEqual(achat.status, 'completed')
        self.assertEqual(Abonnement.objects.filter(user=achat.user).count(), 1)

    @patch('payments.flexpay_reconciliation.verifier_purchase_flexpay',
           return_value='pending')
    @patch('payments.tasks.suivi_paiement_flexpay_task.apply_async')
    def test_callback_en_attente_programme_suivi_rapproche(self, apply_async, _v):
        achat = self._achat(provider_order_number='ORDER-78')
        rep = self.client.post(
            '/api/flexpay-callback/',
            data=json.dumps({'code': '0', 'reference': 'REF-78',
                             'orderNumber': 'ORDER-78'}),
            content_type='application/json')
        self.assertEqual(rep.status_code, 200)
        apply_async.assert_called_once()
        self.assertEqual(apply_async.call_args.kwargs['args'], [achat.id])

    @patch('payments.flexpay_reconciliation.verifier_purchase_flexpay',
           return_value='completed')
    def test_tache_suivi_confirme_des_le_premier_passage(self, _v):
        from payments.tasks import suivi_paiement_flexpay_task
        achat = self._achat(provider_order_number='ORDER-78')
        achat.next_check_at = None
        achat.save(update_fields=['next_check_at'])
        res = suivi_paiement_flexpay_task.run(achat.id, 1)
        self.assertEqual(res, 'completed')
