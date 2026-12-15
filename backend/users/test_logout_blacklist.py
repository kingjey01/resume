"""Déconnexion : révocation réelle du RefreshToken (blacklist SimpleJWT)."""
from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken
from rest_framework_simplejwt.tokens import RefreshToken

from users.models import UserProfile


class LogoutBlacklistTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='logout1', password='x')
        UserProfile.objects.create(user=self.user, groupe='ETUDIANT')
        self.refresh = RefreshToken.for_user(self.user)
        self.client = APIClient()
        self.client.credentials(
            HTTP_AUTHORIZATION=f'Bearer {self.refresh.access_token}')
        self.client.force_authenticate(user=self.user)

    def test_logout_revoque_le_refresh_token(self):
        response = self.client.post(
            '/api/auth/logout/', {'refresh': str(self.refresh)}, format='json')
        self.assertIn(response.status_code, (200, 205))
        self.assertTrue(BlacklistedToken.objects.filter(
            token__user=self.user).exists())
        # Le refresh révoqué ne peut plus être revalidé.
        with self.assertRaises(TokenError):
            RefreshToken(str(self.refresh)).verify()
