"""Notifications de transcription et d'échec pour le propriétaire."""
from django.contrib.auth.models import User
from django.test import TestCase
from django.utils import timezone

from courses.models import Course, Session
from notifications.models import AppNotification, UserNotification


class SessionNotificationTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='notif1', password='x')
        self.course = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(),
            uploaded_by=self.user, processing_status='processing',
        )

    def test_transcription_terminee_notifie_proprietaire(self):
        self.session.processing_status = 'transcribed'
        self.session.save()
        notif = AppNotification.objects.get(
            notification_type='transcription_done', session_id=self.session.id)
        self.assertTrue(UserNotification.objects.filter(
            user=self.user, notification=notif).exists())
        # Re-save sans changement : pas de doublon.
        self.session.save()
        self.assertEqual(AppNotification.objects.filter(
            notification_type='transcription_done',
            session_id=self.session.id).count(), 1)

    def test_echec_resume_notifie(self):
        self.session.processing_status = 'failed'
        self.session.error_message = 'Transcription OK, erreur résumé: timeout'
        self.session.save()
        self.assertTrue(AppNotification.objects.filter(
            notification_type='summary_failed',
            session_id=self.session.id).exists())

    def test_echec_transcription_notifie(self):
        self.session.processing_status = 'failed'
        self.session.error_message = 'Erreur transcription: provider'
        self.session.save()
        self.assertTrue(AppNotification.objects.filter(
            notification_type='transcription_failed',
            session_id=self.session.id).exists())
