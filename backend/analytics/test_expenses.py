"""Tests charges et revenu réel du dashboard admin."""
from datetime import date
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase
from django.urls import reverse
from rest_framework.test import APIClient

from analytics.models import Expense
from courses.models import Course, Summary
from payments.models import Purchase, Service
from users.models import UserProfile


class ExpenseRevenueTests(TestCase):
    def setUp(self):
        self.admin = User.objects.create_user(
            username='admin_fin', password='x', is_staff=True,
        )
        UserProfile.objects.create(user=self.admin, groupe='ADMIN')
        self.client = APIClient()
        self.client.force_authenticate(user=self.admin)
        self.course = Course.objects.create(
            nom='Cours', filiere='Info', university='U',
        )
        self.student = User.objects.create_user(username='etud', password='x')
        self.summary = Summary.objects.create(
            titre='Résumé', texte_resume='x', course=self.course,
            author_type='cp', prix=Decimal('1000.00'), is_validated=True,
        )
        Purchase.objects.create(
            user=self.student, summary=self.summary, amount=Decimal('1000.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='exp-tx-summary',
        )
        service = Service.objects.create(
            nom='Abonnement', description='x', type='basic',
            price=Decimal('500.00'), currency='CDF', duree_mois=1,
        )
        Purchase.objects.create(
            user=self.student, service=service, amount=Decimal('500.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='exp-tx-service',
        )
        Expense.objects.create(
            category='tools', label='Hébergement',
            amount=Decimal(300.0), spent_on=date.today(),
        )

    def test_revenu_reel_moins_charges(self):
        response = self.client.get(
            reverse('admin-statistics-revenue'),
            {'period': 'this_month'},
        )
        self.assertEqual(response.status_code, 200)
        data = response.data['data']
        self.assertEqual(data['total']['amount_in_period'], 1500.0)
        self.assertEqual(data['expenses']['amount_in_period'], 300.0)
        self.assertEqual(data['real_revenue']['amount_in_period'], 1200.0)
        self.assertEqual(data['expenses']['by_category'][0]['category'], 'tools')

    def test_charges_exclues_des_abonnements(self):
        Expense.objects.create(
            category='other', label='Divers', amount=Decimal('100.00'),
            spent_on=date.today(),
        )
        response = self.client.get(
            reverse('admin-statistics-revenue'),
            {'period': 'this_month'},
        )
        self.assertEqual(
            response.data['data']['expenses']['amount_in_period'], 400.0
        )
        self.assertEqual(
            response.data['data']['real_revenue']['amount_in_period'], 1100.0
        )
