import hashlib
import tempfile
from datetime import timedelta

from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import RefreshToken

from users.models import UserProfile
from .models import Course, Session, UploadToken
from .upload_token import UploadTokenAuthentication


class UploadTokenTest(TestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls._media = tempfile.mkdtemp()
        cls._override = override_settings(MEDIA_ROOT=cls._media)
        cls._override.enable()

    @classmethod
    def tearDownClass(cls):
        cls._override.disable()
        super().tearDownClass()

    @classmethod
    def setUpTestData(cls):
        cls.user = User.objects.create_user(
            username='cp_upload_token', password='testpass123'
        )
        UserProfile.objects.create(user=cls.user, groupe='CP')
        cls.student = User.objects.create_user(
            username='etudiant_upload_token', password='testpass123'
        )
        UserProfile.objects.create(user=cls.student, groupe='ETUDIANT')

        cls.course = Course.objects.create(
            nom='Cours upload token',
            filiere='Filière test',
            university='Université test',
        )

    def _client(self, user):
        client = APIClient()
        token = str(RefreshToken.for_user(user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    def _issue(self, key='cle-test-1'):
        client = self._client(self.user)
        return client.post(
            '/api/courses/sessions/upload-token/',
            {'idempotence_key': key},
            format='json',
        )

    def test_issuance_requires_authentication(self):
        response = APIClient().post(
            '/api/courses/sessions/upload-token/',
            {'idempotence_key': 'cle-sans-auth'},
            format='json',
        )
        self.assertIn(response.status_code, (401, 403))

    def test_issuance_refused_for_student(self):
        client = self._client(self.student)
        response = client.post(
            '/api/courses/sessions/upload-token/',
            {'idempotence_key': 'cle-etudiant'},
            format='json',
        )
        self.assertEqual(response.status_code, 403)

    def test_token_is_hashed_and_bound_to_user_and_key(self):
        response = self._issue('cle-hash')
        self.assertEqual(response.status_code, 201)
        raw = response.json()['upload_token']

        token = UploadToken.objects.get(
            user=self.user, idempotence_key='cle-hash'
        )
        self.assertNotEqual(token.token_hash, raw)
        self.assertEqual(
            token.token_hash,
            hashlib.sha256(raw.encode('utf-8')).hexdigest(),
        )
        self.assertGreater(token.expires_at, timezone.now())
        self.assertIsNone(token.used_at)

    def test_authentication_rejects_expired_token(self):
        response = self._issue('cle-expiree')
        raw = response.json()['upload_token']
        UploadToken.objects.filter(idempotence_key='cle-expiree').update(
            expires_at=timezone.now() - timedelta(minutes=1)
        )

        client = APIClient()
        client.credentials(HTTP_X_UPLOAD_TOKEN=raw)
        response = client.post(
            '/api/courses/sessions/upload-audio/',
            {'idempotence_key': 'cle-expiree'},
            format='json',
        )
        self.assertEqual(response.status_code, 401)

    def test_upload_token_cannot_be_used_for_another_transaction(self):
        raw = self._issue('cle-A').json()['upload_token']

        client = APIClient()
        client.credentials(HTTP_X_UPLOAD_TOKEN=raw)
        response = client.post(
            '/api/courses/sessions/upload-audio/',
            {'idempotence_key': 'cle-B'},
            format='json',
        )
        self.assertEqual(response.status_code, 403)

    def test_upload_with_token_and_idempotent_retry(self):
        key = 'cle-upload-reel'
        raw = self._issue(key).json()['upload_token']

        client = APIClient()
        client.credentials(HTTP_X_UPLOAD_TOKEN=raw)
        data = {
            'course_id': self.course.id,
            'summary_title': 'Résumé test',
            'summary_price': '500',
            'audio_duration': '1',
            'idempotence_key': key,
            'audio_file': SimpleUploadedFile(
                'test.webm', b'0123456789abcdef', content_type='audio/webm'
            ),
        }
        first = client.post(
            '/api/courses/sessions/upload-audio/', data, format='multipart'
        )
        self.assertEqual(first.status_code, 201)

        session = Session.objects.get(idempotence_key=key)
        token = UploadToken.objects.get(user=self.user, idempotence_key=key)
        self.assertIsNotNone(token.used_at)
        self.assertEqual(token.session_id, session.id)

        second = client.post(
            '/api/courses/sessions/upload-audio/',
            {
                **data,
                'audio_file': SimpleUploadedFile(
                    'test.webm',
                    b'0123456789abcdef',
                    content_type='audio/webm',
                ),
            },
            format='multipart',
        )
        self.assertEqual(second.status_code, 201)
        self.assertTrue(second.json().get('deja_recu'))
        self.assertEqual(Session.objects.filter(idempotence_key=key).count(), 1)

    def test_jwt_upload_still_works(self):
        key = 'cle-jwt'
        client = self._client(self.user)
        response = client.post(
            '/api/courses/sessions/upload-audio/',
            {
                'course_id': self.course.id,
                'summary_title': 'Résumé JWT',
                'summary_price': '500',
                'audio_duration': '1',
                'idempotence_key': key,
                'audio_file': SimpleUploadedFile(
                    'test.webm', b'abcdef', content_type='audio/webm'
                ),
            },
            format='multipart',
        )
        self.assertEqual(response.status_code, 201)
        self.assertTrue(Session.objects.filter(idempotence_key=key).exists())

    def test_renewal_invalidates_previous_token(self):
        """Une nouvelle demande pour la même clé remplace l'ancien jeton."""
        raw1 = self._issue('cle-renouvellement').json()['upload_token']
        raw2 = self._issue('cle-renouvellement').json()['upload_token']
        self.assertNotEqual(raw1, raw2)

        client1 = APIClient()
        client1.credentials(HTTP_X_UPLOAD_TOKEN=raw1)
        response1 = client1.post(
            '/api/courses/sessions/upload-audio/',
            {'idempotence_key': 'cle-renouvellement'},
            format='json',
        )
        self.assertEqual(response1.status_code, 401)

        client2 = APIClient()
        client2.credentials(HTTP_X_UPLOAD_TOKEN=raw2)
        response2 = client2.post(
            '/api/courses/sessions/upload-audio/',
            {'idempotence_key': 'cle-renouvellement'},
            format='json',
        )
        # L'authentification passe ; l'absence de course_id renvoie 400.
        self.assertEqual(response2.status_code, 400)

    def test_authentication_class_returns_token_user(self):
        raw = self._issue('cle-auth-class').json()['upload_token']

        from rest_framework.test import APIRequestFactory

        request = APIRequestFactory().post(
            '/api/courses/sessions/upload-audio/',
            data={'idempotence_key': 'cle-auth-class'},
        )
        request.META['HTTP_X_UPLOAD_TOKEN'] = raw
        user, auth = UploadTokenAuthentication().authenticate(request)
        self.assertEqual(user.id, self.user.id)
        self.assertIsInstance(auth, UploadToken)
        self.assertEqual(auth.idempotence_key, 'cle-auth-class')
