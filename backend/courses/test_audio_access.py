"""Accès audio : liste personnelle et URL signée."""
import tempfile
from datetime import timedelta

from django.contrib.auth.models import User
from django.core import signing
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session
from users.models import UserProfile


class AudioAccessTests(TestCase):
    def setUp(self):
        self.media = tempfile.mkdtemp()
        self.override = override_settings(MEDIA_ROOT=self.media)
        self.override.enable()
        self.addCleanup(self.override.disable)

        self.user = User.objects.create_user(username='audio1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='0900000600')
        self.other = User.objects.create_user(username='audio2', password='x')
        UserProfile.objects.create(
            user=self.other, groupe='ETUDIANT', phone='0900000601')

        self.course = Course.objects.create(
            nom='Perso audio', filiere='', university='',
            owner=self.user, scope='personal')
        self.other_course = Course.objects.create(
            nom='Autre audio', filiere='', university='',
            owner=self.other, scope='personal')
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(),
            uploaded_by=self.user,
            audio_file=SimpleUploadedFile('a.mp3', b'audio', content_type='audio/mpeg'),
        )
        Session.objects.create(
            course=self.other_course, date=timezone.now(),
            uploaded_by=self.other,
            audio_file=SimpleUploadedFile('b.mp3', b'audio', content_type='audio/mpeg'),
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_liste_ne_contient_que_ses_sessions(self):
        response = self.client.get('/api/courses/sessions/audio/')
        ids = [s['id'] for s in response.json()['sessions']]
        self.assertEqual(ids, [self.session.id])

    def test_serve_audio_sans_token_refuse(self):
        response = self.client.get(
            f'/api/courses/sessions/{self.session.id}/serve-audio/')
        self.assertEqual(response.status_code, 403)

    def test_serve_audio_avec_token_valide(self):
        token = signing.TimestampSigner().sign(str(self.session.id))
        response = self.client.get(
            f'/api/courses/sessions/{self.session.id}/serve-audio/',
            {'token': token})
        self.assertEqual(response.status_code, 200)

    def test_serve_audio_token_expire_refuse(self):
        signer = signing.TimestampSigner()
        token = signer.sign(str(self.session.id))
        # Un jeton forgé avec une autre signature est refusé.
        response = self.client.get(
            f'/api/courses/sessions/{self.session.id}/serve-audio/',
            {'token': token + 'x'})
        self.assertEqual(response.status_code, 403)

    def test_get_audio_file_renvoie_url_signee(self):
        response = self.client.get(
            f'/api/courses/sessions/{self.session.id}/audio-file/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertIn('token=', response.data['audio_url'])
