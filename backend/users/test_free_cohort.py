"""Parcours université/filière/promotion en saisie libre."""
from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from users.models import UserProfile


class FreeCohortTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='libre1', password='x')
        UserProfile.objects.create(user=self.user, groupe='ETUDIANT')
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_completion_avec_saisie_libre(self):
        response = self.client.post('/api/auth/profile/complete/', {
            'first_name': 'Awa',
            'last_name': 'Test',
            'universite_nom': 'Université Libre',
            'filiere_nom': 'Informatique',
            'promotion_nom': 'L2 2026',
        }, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        p = self.user.profile
        p.refresh_from_db()
        self.assertIsNone(p.universite_id)
        self.assertEqual(p.universite_libre, 'Université Libre')
        self.assertEqual(p.filiere_libre, 'Informatique')
        self.assertEqual(p.promotion_libre, 'L2 2026')

    def test_cp_peut_completer_avec_noms_libres(self):
        self.user.profile.groupe = 'CP'
        self.user.profile.save(update_fields=['groupe'])
        response = self.client.post('/api/auth/profile/complete/', {
            'first_name': 'Chef',
            'last_name': 'Libre',
            'universite_nom': 'UL',
            'filiere_nom': 'Droit',
            'promotion_nom': 'L1',
        }, format='json')
        self.assertEqual(response.status_code, 200, response.data)

    def test_mise_a_jour_saisie_libre(self):
        response = self.client.patch('/api/auth/profile/update/', {
            'universite_libre': 'Nouvelle Université',
            'filiere_libre': 'Gestion',
            'promotion_libre': 'L3',
        }, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        p = self.user.profile
        p.refresh_from_db()
        self.assertEqual(p.universite_libre, 'Nouvelle Université')
        self.assertEqual(p.filiere_libre, 'Gestion')
        self.assertEqual(p.promotion_libre, 'L3')
