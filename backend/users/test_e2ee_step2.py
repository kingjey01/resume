"""Étape 2 E2EE : publication et récupération de l'enveloppe UMK."""
import base64
import hashlib

from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from e2ee.core import creer_enveloppe_cle, ouvrir_enveloppe_cle
from users.models import UserKeyEnvelope, UserProfile

SECRET = 'ABCD-EFGH-JKLM-NPQR-STUV-WXYZ-2345-67AB'
UMK = bytes(range(32))
SALT = bytes(range(16))
NONCE = bytes(range(12))


def verifier_pour(umk):
    return hashlib.sha256(
        b'muhtasari-e2ee-verifier-v1|' + umk
    ).hexdigest()


class KeyEnvelopeTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='e2ee1', password='x')
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000050',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def _enveloppe(self, secret=SECRET, umk=UMK, owner=None, version=1):
        return creer_enveloppe_cle(
            secret, umk, owner or self.profile.public_id, version,
            salt=SALT, wrap_nonce=NONCE,
        )

    def _payload(self, **kwargs):
        enveloppe = self._enveloppe(**kwargs)
        return {
            **enveloppe,
            'verifier_hash': verifier_pour(kwargs.get('umk', UMK)),
        }

    def test_auth_obligatoire(self):
        client = APIClient()
        self.assertEqual(client.get('/api/auth/e2ee/key/').status_code, 401)

    def test_publication_et_lecture(self):
        envoi = self.client.put('/api/auth/e2ee/key/', self._payload(),
                                format='json')
        self.assertEqual(envoi.status_code, 200, envoi.data)
        self.assertTrue(envoi.data['exists'])
        self.assertIsNotNone(envoi.data['activated_at'])

        lecture = self.client.get('/api/auth/e2ee/key/')
        self.assertEqual(lecture.status_code, 200)
        self.assertEqual(lecture.data['key_version'], 1)
        self.assertEqual(lecture.data['wrapped_umk'],
                         self._enveloppe()['wrapped_umk'])
        self.assertNotIn('umk', lecture.data)

    def test_aucune_cle_en_clair_en_base(self):
        self.client.put('/api/auth/e2ee/key/', self._payload(), format='json')
        enveloppe = UserKeyEnvelope.objects.get(user=self.user)
        self.assertNotEqual(enveloppe.wrapped_umk, base64.b64encode(UMK).decode())
        self.assertNotEqual(enveloppe.verifier_hash, UMK.hex())

    def test_multi_appareil_retrouve_la_meme_umk(self):
        self.client.put('/api/auth/e2ee/key/', self._payload(), format='json')
        lecture = self.client.get('/api/auth/e2ee/key/').json()
        umk = ouvrir_enveloppe_cle(SECRET, lecture)
        self.assertEqual(umk, UMK)
        self.assertEqual(
            verifier_pour(umk), lecture['verifier_hash'],
        )

    def test_mauvais_identifiant_public_refuse(self):
        payload = self._payload(owner='ZZZZZZ')
        response = self.client.put('/api/auth/e2ee/key/', payload, format='json')
        self.assertEqual(response.status_code, 400)

    def test_format_inconnu_refuse(self):
        payload = self._payload()
        payload['format'] = 'muhtasari-e2ee-key-v9'
        response = self.client.put('/api/auth/e2ee/key/', payload, format='json')
        self.assertEqual(response.status_code, 400)

    def test_wrapped_umk_mal_forme_refuse(self):
        payload = self._payload()
        payload['wrapped_umk'] = base64.b64encode(b'trop court').decode()
        response = self.client.put('/api/auth/e2ee/key/', payload, format='json')
        self.assertEqual(response.status_code, 400)

    def test_kdf_hors_bornes_refuse(self):
        payload = self._payload()
        payload['kdf'] = {**payload['kdf'], 'memory_kib': 1024}
        response = self.client.put('/api/auth/e2ee/key/', payload, format='json')
        self.assertEqual(response.status_code, 400)

    def test_version_inferieure_refusee(self):
        self.client.put('/api/auth/e2ee/key/', self._payload(version=2),
                        format='json')
        response = self.client.put('/api/auth/e2ee/key/',
                                   self._payload(version=1), format='json')
        self.assertEqual(response.status_code, 409)

    def test_meme_version_payload_different_refuse(self):
        self.client.put('/api/auth/e2ee/key/', self._payload(), format='json')
        autre = self._payload(umk=bytes(range(1, 33)))
        response = self.client.put('/api/auth/e2ee/key/', autre, format='json')
        self.assertEqual(response.status_code, 409)

    def test_meme_version_idempotente(self):
        payload = self._payload()
        self.client.put('/api/auth/e2ee/key/', payload, format='json')
        second = self.client.put('/api/auth/e2ee/key/', payload, format='json')
        self.assertEqual(second.status_code, 200)
        self.assertEqual(UserKeyEnvelope.objects.filter(user=self.user).count(), 1)

    def test_rotation_vers_version_superieure_refusee(self):
        self.client.put('/api/auth/e2ee/key/', self._payload(), format='json')
        ancienne = UserKeyEnvelope.objects.get(user=self.user)
        rotation = self._payload(umk=bytes(range(32, 64)), version=2)
        response = self.client.put('/api/auth/e2ee/key/', rotation, format='json')
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.data.get('code'),
                         'e2ee_rotation_unavailable')
        ancienne.refresh_from_db()
        self.assertEqual(ancienne.key_version, 1)
        self.assertEqual(
            ouvrir_enveloppe_cle(SECRET, self._enveloppe()), UMK,
        )

    def test_isolation_entre_utilisateurs(self):
        self.client.put('/api/auth/e2ee/key/', self._payload(), format='json')
        autre = User.objects.create_user(username='e2ee2', password='x')
        UserProfile.objects.create(
            user=autre, groupe='ETUDIANT', phone='+243900000051',
        )
        client2 = APIClient()
        client2.force_authenticate(user=autre)
        lecture = client2.get('/api/auth/e2ee/key/')
        self.assertEqual(lecture.status_code, 200)
        self.assertFalse(lecture.data['exists'])
