"""Parcours public : accès étudiant aux cours, upload et résumés personnels."""
from decimal import Decimal

from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from rest_framework.test import APIClient

from courses.models import Course, Summary
from users.models import UserProfile


class PublicStudentFlowTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(
            username='public1', password='x',
            first_name='Aline', last_name='Kasa',
        )
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='0900000200',
        )
        self.personal = Course.objects.create(
            nom='Cours public', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.shared = Course.objects.create(
            nom='Cours partagé', filiere='', university='', scope='shared',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_upload_token_accessible_etudiant(self):
        response = self.client.post('/api/courses/sessions/upload-token/', {
            'idempotence_key': 'public-key-1',
        }, format='json')
        self.assertIn(response.status_code, (200, 201), response.data)
        self.assertIn('upload_token', response.data)

    def test_upload_audio_personnel_prix_zero(self):
        from payments.trials import attribuer_essai
        attribuer_essai(self.user)
        response = self.client.post(
            '/api/courses/sessions/upload-audio/',
            {
                'course_id': self.personal.id,
                'summary_title': 'Cours 1',
                'summary_price': '0',
                'audio_file': SimpleUploadedFile(
                    'a.mp3', b'audio', content_type='audio/mpeg'),
            },
            format='multipart',
        )
        self.assertEqual(response.status_code, 201, response.data)

    def test_resume_manuel_personnel(self):
        response = self.client.post('/api/courses/summaries/', {
            'titre': 'Mon résumé',
            'texte_resume': 'Contenu personnel',
            'course': self.personal.id,
            'author_type': 'cp',
            'prix': 0,
        }, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        summary = Summary.objects.get(titre='Mon résumé')
        self.assertEqual(summary.scope, 'personal')
        self.assertTrue(summary.is_validated)
        self.assertEqual(summary.author_user, self.user)
        self.assertEqual(summary.prix, Decimal('0'))

    def test_resume_manuel_partage_refuse_etudiant(self):
        response = self.client.post('/api/courses/summaries/', {
            'titre': 'Résumé partagé',
            'texte_resume': 'Contenu',
            'course': self.shared.id,
            'author_type': 'cp',
            'prix': 500,
        }, format='json')
        self.assertEqual(response.status_code, 400)

    def test_otp_profil_sans_cohorte_complet(self):
        self.profile.universite = None
        self.profile.promotion = None
        self.profile.filiere = None
        self.profile.save(update_fields=['universite', 'promotion', 'filiere'])
        from users.utils import normalize_phone
        code = self.profile.generate_otp()
        client = APIClient()
        response = client.post('/api/auth/otp/verify/', {
            'phone': normalize_phone(self.profile.phone),
            'otp_code': code,
        }, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertTrue(response.data['profile_complete'])
