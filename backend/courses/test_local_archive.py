"""Archivage local : purge des contenus personnels après confirmation."""
from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import (
    Course, Exercise, Session, Summary, SummaryGenerationUsage, Transcription,
    UserPersonalizedExercise, UserPersonalizedQuestion,
)
from users.models import UserProfile


class ConfirmLocalArchiveTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='arch1', password='x')
        UserProfile.objects.create(user=self.user, groupe='ETUDIANT')
        self.course = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal')
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(), uploaded_by=self.user,
            processing_status='summarized',
            audio_file=SimpleUploadedFile('a.mp3', b'x', content_type='audio/mpeg'))
        Transcription.objects.create(
            session=self.session, texte_transcription='secret',
            langue='fr', duree_audio=10, confidence=0.9, status='completed')
        self.summary = Summary.objects.create(
            course=self.course, session=self.session, titre='Résumé',
            texte_resume='contenu', author_type='ai', scope='personal',
            author_user=self.user)
        Exercise.objects.create(
            summary=self.summary, created_by=self.user, titre='QCM',
            status='completed')
        self.usage = SummaryGenerationUsage.objects.create(
            user=self.user, session=self.session, source='admin',
            status='completed')
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_archive_local_purge_contenus_et_garde_usage(self):
        response = self.client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(response.status_code, 200, response.data)
        self.session.refresh_from_db()
        self.assertEqual(self.session.processing_status, 'local_archived')
        self.assertFalse(Summary.objects.filter(id=self.summary.id).exists())
        self.assertFalse(Transcription.objects.filter(session=self.session).exists())
        self.assertFalse(Exercise.objects.filter(summary_id=self.summary.id).exists())
        self.assertTrue(SummaryGenerationUsage.objects.filter(
            id=self.usage.id).exists())
        # Idempotent
        again = self.client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(again.status_code, 200)

    def test_autre_utilisateur_refuse(self):
        other = User.objects.create_user(username='arch2', password='x')
        UserProfile.objects.create(user=other, groupe='ETUDIANT')
        client = APIClient()
        client.force_authenticate(user=other)
        response = client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(response.status_code, 404)


    def test_export_qcm_local_contient_les_reponses(self):
        exercice = UserPersonalizedExercise.objects.create(
            user=self.user, summary=self.summary, difficulty='medium',
            seed=1, status='completed', generated_by_ai=True)
        UserPersonalizedQuestion.objects.create(
            personalized_exercise=exercice, question_text='Q1',
            options={'A': 'a', 'B': 'b'}, correct_answer='B',
            explanation='explication', order=0)
        response = self.client.get(
            f'/api/courses/personalized-exercises/{exercice.id}/local-export/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['questions'][0]['correct_answer'], 'B')
        self.assertIn('explanation', response.data['questions'][0])
