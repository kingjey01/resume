"""Quotas de génération de résumés : gratuit, abonnement, remboursement."""
from datetime import timedelta
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase, override_settings
from django.utils import timezone

from courses.models import (
    Course, Session, SummaryGenerationUsage,
)
from courses.summary_quota import (
    quota_snapshot, rembourser_generation, reserver_generation,
)
from payments.trials import attribuer_essai
from payments.models import Abonnement, Service, TrialConfig, UserTrial
from users.models import UserProfile


@override_settings(E2EE_ENABLED=False)
class SummaryQuotaTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='quota1', password='x')
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='0900000300',
        )
        self.course = Course.objects.create(
            nom='Perso quota', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(), summary_title='S',
        )
        TrialConfig.objects.create(
            enabled=True, duration_days=3, daily_limit=1, total_limit=3)
        attribuer_essai(self.user)

    def test_quota_gratuit_puis_blocage(self):
        ok, snap, usage = reserver_generation(self.user, self.session)
        self.assertTrue(ok)
        self.assertIsNotNone(usage)
        self.assertEqual(snap['trial']['day_used'], 1)
        autre = Session.objects.create(
            course=self.course, date=timezone.now(), summary_title='S2')
        ok2, snap2, usage2 = reserver_generation(self.user, autre)
        self.assertFalse(ok2)
        self.assertIsNone(usage2)
        self.assertEqual(snap2['raison_blocage'], 'trial_daily_limit')

    def test_remboursement_gratuit(self):
        ok, _, usage = reserver_generation(self.user, self.session)
        self.assertTrue(ok)
        rembourser_generation(usage, 'échec test')
        usage_obj = SummaryGenerationUsage.objects.get(id=usage)
        self.assertEqual(usage_obj.status, 'refunded')
        ok2, snap, _ = reserver_generation(self.user, self.session)
        self.assertTrue(ok2)
        self.assertEqual(snap['trial']['day_used'], 1)

    def test_quota_abonnement_et_remboursement(self):
        trial = UserTrial.objects.get(user=self.user)
        trial.total_used = trial.total_limit
        trial.day_used = trial.daily_limit
        trial.save(update_fields=['total_used', 'day_used'])
        service = Service.objects.create(
            nom='Formule résumés', description='', type='premium',
            price=Decimal('3000'), currency='CDF', duree_mois=1,
            allow_summary_generation=True, quota_resumes_mensuel=2,
        )
        abonnement = Abonnement.objects.create(
            user=self.user, service=service, status='active',
            date_fin=timezone.now() + timedelta(days=20),
        )
        self.assertEqual(abonnement.quota_resumes_mensuel, 2)

        s1 = Session.objects.create(course=self.course, date=timezone.now(),
                                    summary_title='1')
        s2 = Session.objects.create(course=self.course, date=timezone.now(),
                                    summary_title='2')
        s3 = Session.objects.create(course=self.course, date=timezone.now(),
                                    summary_title='3')
        ok1, snap1, u1 = reserver_generation(self.user, s1)
        ok2, snap2, u2 = reserver_generation(self.user, s2)
        ok3, snap3, u3 = reserver_generation(self.user, s3)
        self.assertTrue(ok1 and ok2)
        self.assertFalse(ok3)
        self.assertEqual(snap1['subscription_remaining'], 1)
        self.assertEqual(snap2['subscription_remaining'], 0)
        self.assertEqual(u3, None)

        rembourser_generation(u2, 'échec')
        ok4, snap4, u4 = reserver_generation(self.user, s3)
        self.assertTrue(ok4)
        self.assertEqual(snap4['subscription_used'], 2)

    def test_idempotence_meme_session(self):
        ok1, _, u1 = reserver_generation(self.user, self.session)
        ok2, snap2, u2 = reserver_generation(self.user, self.session)
        self.assertTrue(ok1 and ok2)
        self.assertEqual(u1, u2)
        self.assertEqual(snap2['trial']['day_used'], 1)

    def test_snapshot_endpoint(self):
        self.client = __import__('rest_framework.test', fromlist=['APIClient']).APIClient()
        self.client.force_authenticate(user=self.user)
        response = self.client.get('/api/summary-quota/')
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.data['trial']['active'])
        self.assertEqual(response.data['trial']['daily_limit'], 1)

    def test_process_audio_consomme_le_quota(self):
        from unittest.mock import patch
        self.client = __import__('rest_framework.test', fromlist=['APIClient']).APIClient()
        self.client.force_authenticate(user=self.user)
        with patch('courses.tasks.process_audio_session_task.delay'):
            with self.captureOnCommitCallbacks(execute=True):
                premier = self.client.post(
                    f'/api/courses/sessions/{self.session.id}/process-audio/',
                    {}, format='json')
        self.assertEqual(premier.status_code, 200, premier.data)
        self.assertEqual(premier.data['quota']['trial']['day_used'], 1)

        autre = Session.objects.create(
            course=self.course, date=timezone.now(), summary_title='S2')
        with patch('courses.tasks.process_audio_session_task.delay'):
            with self.captureOnCommitCallbacks(execute=True):
                second = self.client.post(
                    f'/api/courses/sessions/{autre.id}/process-audio/',
                    {}, format='json')
        self.assertEqual(second.status_code, 403)
        self.assertFalse(second.data['quota']['peut_generer'])
