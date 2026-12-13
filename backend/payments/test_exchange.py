"""Conversion FC/USD et traçabilité du paiement d'abonnement."""
from datetime import date
from decimal import Decimal
from unittest.mock import patch

from django.contrib.auth.models import User
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from payments.exchange import TauxIndisponible, convertir
from payments.models import Abonnement, ExchangeRate, Purchase, Service
from users.models import UserProfile


class ExchangeTests(TestCase):
    def test_conversion_et_arrondi(self):
        ExchangeRate.objects.create(
            from_currency='USD', to_currency='CDF',
            rate=Decimal('2800'), effective_from=date(2026, 1, 1),
        )
        montant, taux = convertir(
            Decimal('3000'), 'CDF', 'USD', date(2026, 12, 13))
        self.assertEqual(montant, Decimal('1.07'))
        self.assertEqual(taux, Decimal('2800.0000'))

        montant, _ = convertir(
            Decimal('2'), 'USD', 'CDF', date(2026, 12, 13))
        self.assertEqual(montant, Decimal('5600'))

    def test_taux_absent_refuse(self):
        with self.assertRaises(TauxIndisponible):
            convertir(Decimal('1000'), 'CDF', 'USD', date(2026, 12, 13))


@override_settings(DEBUG=True)
class SubscriptionCurrencyTest(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='paycur', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='0900000400',
        )
        self.service = Service.objects.create(
            nom='Formule 5 résumés', description='', type='premium',
            price=Decimal('3000'), currency='CDF', duree_mois=1,
            quota_resumes_mensuel=5,
        )
        ExchangeRate.objects.create(
            from_currency='USD', to_currency='CDF',
            rate=Decimal('2800'), effective_from=date(2026, 1, 1),
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_paiement_en_usd_trace_la_conversion(self):
        with patch('builtins.print'):
            response = self.client.post('/api/initiate-subscription-payment/', {
                'service_id': self.service.id,
                'phone_number': '0900000400',
                'payment_currency': 'USD',
            }, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['currency'], 'USD')
        self.assertEqual(response.data['amount'], '1.07')

        achat = Purchase.objects.get(transaction_id=response.data['reference'])
        self.assertEqual(achat.payment_currency, 'USD')
        self.assertEqual(achat.amount, Decimal('1.07'))
        self.assertEqual(achat.service_amount, Decimal('3000.00'))
        self.assertEqual(achat.exchange_rate, Decimal('2800.0000'))
        self.assertTrue(Abonnement.objects.filter(user=self.user).exists())

    def test_paiement_en_cdf_sans_conversion(self):
        with patch('builtins.print'):
            response = self.client.post('/api/initiate-subscription-payment/', {
                'service_id': self.service.id,
                'phone_number': '0900000400',
                'payment_currency': 'CDF',
            }, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        achat = Purchase.objects.get(transaction_id=response.data['reference'])
        self.assertEqual(achat.amount, Decimal('3000.00'))
        self.assertIsNone(achat.exchange_rate)
