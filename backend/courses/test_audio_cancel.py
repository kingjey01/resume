"""Annulation et suppression des envois audio personnels."""
from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, SummaryGenerationUsage
from courses.tasks import _finaliser_resume
from users.models import UserProfile


class AudioCancelDeleteTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='cancel1', password='x')
        UserProfile.objects.create(user=self.user, groupe='ETUDIANT')
        self.other = User.objects.create_user(username='cancel2', password='x')
        UserProfile.objects.create(user=self.other, groupe='ETUDIANT')
        self.course = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal')
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(),
            uploaded_by=self.user, processing_status='processing',
            audio_file=SimpleUploadedFile('a.mp3', b'x', content_type='audio/mpeg'))
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_proprietaire_annule(self):
        response = self.client.post(
            f'/api/courses/sessions/{self.session.id}/cancel/')
        self.assertEqual(response.status_code, 200, response.data)
        self.session.refresh_from_db()
        self.assertEqual(self.session.processing_status, 'cancelled')

    def test_autre_utilisateur_ne_peut_pas_annuler(self):
        client = APIClient()
        client.force_authenticate(user=self.other)
        response = client.post(
            f'/api/courses/sessions/{self.session.id}/cancel/')
        self.assertEqual(response.status_code, 404)

    def test_annulation_rembourse_le_quota_reserve(self):
        usage = SummaryGenerationUsage.objects.create(
            user=self.user, session=self.session, source='admin',
            status='reserved')
        response = self.client.post(
            f'/api/courses/sessions/{self.session.id}/cancel/')
        self.assertEqual(response.status_code, 200)
        usage.refresh_from_db()
        self.assertEqual(usage.status, 'refunded')

    def test_finalisation_annulee_supprime_le_resume(self):
        self.session.processing_status = 'cancelled'
        self.session.save(update_fields=['processing_status'])
        from courses.models import Summary
        summary = Summary.objects.create(
            course=self.course, session=self.session, titre='À supprimer',
            texte_resume='x',
            author_type='ai', scope='personal',
            author_user=self.user,
        )
        self.assertFalse(_finaliser_resume(self.session.id, summary, None))
        self.assertFalse(Summary.objects.filter(id=summary.id).exists())

    def test_suppression_personnelle_attente(self):
        self.session.processing_status = 'pending'
        self.session.save(update_fields=['processing_status'])
        response = self.client.delete(
            f'/api/courses/sessions/{self.session.id}/supprimer-audio/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(Session.objects.filter(id=self.session.id).exists())

    def test_suppression_en_cours_refusee(self):
        response = self.client.delete(
            f'/api/courses/sessions/{self.session.id}/supprimer-audio/')
        self.assertEqual(response.status_code, 400)

    def test_autre_utilisateur_ne_peut_pas_supprimer(self):
        self.session.processing_status = 'pending'
        self.session.save(update_fields=['processing_status'])
        client = APIClient()
        client.force_authenticate(user=self.other)
        response = client.delete(
            f'/api/courses/sessions/{self.session.id}/supprimer-audio/')
        self.assertEqual(response.status_code, 404)


    def test_file_audio_garde_les_sessions_terminees_sans_audio(self):
        # Après traitement, le fichier audio est purgé ; la session doit rester
        # dans la file « Terminé ».
        self.session.processing_status = 'summarized'
        self.session.audio_file = None
        self.session.save(update_fields=['processing_status', 'audio_file'])
        response = self.client.get('/api/courses/sessions/audio/')
        self.assertEqual(response.status_code, 200)
        ids = [s['id'] for s in response.json()['sessions']]
        self.assertIn(self.session.id, ids)
