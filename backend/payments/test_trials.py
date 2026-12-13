"""Période d'essai : attribution, limites, blocage et QCM séparé."""
from datetime import timedelta

from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session
from courses.qcm_quota import get_active_subscription
from courses.summary_quota import reserver_generation
from notifications.models import UserNotification
from payments.models import TrialConfig, UserTrial
from payments.trials import attribuer_essai, essai_snapshot
from users.models import UserProfile


@override_settings(E2EE_ENABLED=False)
class TrialLifecycleTests(TestCase):
    def setUp(self):
        self.config = TrialConfig.objects.create(
            enabled=True, duration_days=3, daily_limit=2, total_limit=6)
        self.user = User.objects.create_user(
            username='trial1', password='x',
            first_name='Aline', last_name='Kasa',
        )
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='0900000500',
        )
        self.course = Course.objects.create(
            nom='Essai', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_attribution_unique_et_notification(self):
        essai = attribuer_essai(self.user)
        self.assertEqual(essai.status, 'active')
        self.assertEqual(essai.duration_days, 3)
        self.assertEqual(essai.daily_limit, 2)
        self.assertEqual(essai.total_limit, 6)
        self.assertEqual(UserTrial.objects.filter(user=self.user).count(), 1)
        self.assertEqual(UserNotification.objects.filter(
            user=self.user, notification__notification_type='system').count(), 1)

        encore = attribuer_essai(self.user)
        self.assertEqual(encore.id, essai.id)
        self.assertEqual(UserNotification.objects.filter(
            user=self.user, notification__notification_type='system').count(), 1)

    def test_limite_quotidienne_et_totale(self):
        attribuer_essai(self.user)
        now = timezone.now()
        sessions = [
            Session.objects.create(course=self.course, date=now,
                                   summary_title=f'S{i}')
            for i in range(7)
        ]
        ok1, snap1, _ = reserver_generation(self.user, sessions[0], now)
        ok2, _, _ = reserver_generation(self.user, sessions[1], now)
        ok3, snap3, _ = reserver_generation(self.user, sessions[2], now)
        self.assertTrue(ok1 and ok2)
        self.assertFalse(ok3)
        self.assertEqual(snap1['trial']['remaining_today'], 1)
        self.assertEqual(snap3['trial']['remaining_today'], 0)

        jour2 = now + timedelta(days=1)
        ok4, _, _ = reserver_generation(self.user, sessions[2], jour2)
        ok5, _, _ = reserver_generation(self.user, sessions[3], jour2)
        self.assertTrue(ok4 and ok5)

        jour3 = now + timedelta(days=2)
        ok6, _, _ = reserver_generation(self.user, sessions[4], jour3)
        self.assertTrue(ok6)
        # 5 consommés ; la 6e passe, la 7e dépasse le total.
        ok7, snap7, _ = reserver_generation(self.user, sessions[5], jour3)
        self.assertTrue(ok7)
        ok8, snap8, _ = reserver_generation(self.user, sessions[6], jour3)
        self.assertFalse(ok8)

    def test_expiration_bloque(self):
        attribuer_essai(self.user)
        apres = timezone.now() + timedelta(days=4)
        session = Session.objects.create(
            course=self.course, date=apres, summary_title='X')
        ok, snap, usage = reserver_generation(self.user, session, apres)
        self.assertFalse(ok)
        self.assertIsNone(usage)
        self.assertFalse(snap['trial']['active'])

    def test_upload_bloque_sans_essai_ni_abonnement(self):
        response = self.client.post(
            '/api/courses/sessions/upload-audio/',
            {
                'course_id': self.course.id,
                'summary_title': 'Cours',
                'summary_price': '0',
                'audio_file': SimpleUploadedFile(
                    'a.mp3', b'audio', content_type='audio/mpeg'),
            }, format='multipart')
        self.assertEqual(response.status_code, 403)

        attribuer_essai(self.user)
        response = self.client.post(
            '/api/courses/sessions/upload-audio/',
            {
                'course_id': self.course.id,
                'summary_title': 'Cours',
                'summary_price': '0',
                'audio_file': SimpleUploadedFile(
                    'a.mp3', b'audio', content_type='audio/mpeg'),
            }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)

    def test_essai_ne_donne_pas_qcm(self):
        attribuer_essai(self.user)
        self.assertIsNone(get_active_subscription(self.user))

    def test_profil_complete_attribue_essai(self):
        self.profile.universite = None
        self.profile.promotion = None
        self.profile.filiere = None
        self.profile.save(update_fields=['universite', 'promotion', 'filiere'])
        response = self.client.post('/api/auth/profile/complete/', {
            'first_name': 'Aline', 'last_name': 'Kasa',
        }, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertTrue(UserTrial.objects.filter(user=self.user).exists())
