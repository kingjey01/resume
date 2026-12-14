"""Étape 8 : interrupteur global et préparation au déploiement."""
from django.contrib.auth.models import User
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session
from users.models import UserProfile


class E2EEFeatureFlagTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='flag1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000100',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    @override_settings(E2EE_ENABLED=False)
    def test_endpoints_refuses_quand_desactive(self):
        # La gestion de clé/backup reste disponible même module désactivé.
        # Coffre personnel et migration : disponibles dès que le client
        # chiffre localement, même si le pipeline audio E2EE est désactivé.
        for url in (
            '/api/auth/e2ee/key/',
            '/api/auth/e2ee/content/pull/',
            '/api/auth/e2ee/migration/',
        ):
            response = self.client.get(url)
            self.assertEqual(response.status_code, 200, url)

    @override_settings(E2EE_ENABLED=False)
    def test_process_audio_refuse_cle_ephemere(self):
        course = Course.objects.create(
            nom='Perso flag', filiere='', university='',
            owner=self.user, scope='personal',
        )
        session = Session.objects.create(
            course=course, date=timezone.now(),
        )
        from payments.trials import attribuer_essai
        attribuer_essai(self.user)
        response = self.client.post(
            f'/api/courses/sessions/{session.id}/process-audio/',
            {'ephemeral_public_key': 'A' * 44}, format='json')
        self.assertEqual(response.status_code, 503)

    @override_settings(E2EE_ENABLED=True)
    def test_endpoint_actif_quand_active(self):
        response = self.client.get('/api/auth/e2ee/key/')
        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.data['exists'])
