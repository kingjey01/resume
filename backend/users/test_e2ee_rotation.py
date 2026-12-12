"""Rotation complète de l'UMK : preuve, rewrap des CEK, déchiffrement."""
import base64
import hashlib

from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from e2ee.core import (
    aad_emballage, creer_blob, creer_enveloppe_cle, deriver_rotation_auth,
    emballer_cle, dechiffrer, ouvrir_blob, ouvrir_enveloppe_cle,
)
from users.models import EncryptedContent, UserProfile

SECRET = 'ABCD-EFGH-JKLM-NPQR-STUV-WXYZ-2345-67AB'
UMK1 = bytes(range(32))
UMK2 = bytes(range(32, 64))
SALT = bytes(range(16))
NONCE = bytes(range(12))
CEK1 = bytes(range(64, 96))
CEK2 = bytes(range(96, 128))
PLAIN = 'Contenu à faire tourner'


class RotationTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='rot1', password='x')
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000110',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)
        self._publier_enveloppe(UMK1, 1, rotation=True)
        self.blobs = []
        for i, cek in enumerate((CEK1, CEK2)):
            blob = creer_blob(
                f'{PLAIN} {i}'.encode(), UMK1, self.profile.public_id,
                'summary', content_id=f'00000000-0000-0000-0000-00000000000{i}',
                key_version=1, cek=cek, nonce=NONCE, wrap_nonce=NONCE)
            self.client.post('/api/auth/e2ee/content/push/', {'operations': [{
                'action': 'upsert', 'content_id': blob['content_id'],
                'kind': blob['kind'], 'format': blob['format'],
                'key_version': 1, 'nonce': blob['nonce'],
                'ciphertext': blob['ciphertext'],
                'wrapped_cek': blob['wrapped_cek'],
                'wrap_nonce': blob['wrap_nonce'],
            }]}, format='json')
            self.blobs.append(blob)

    def _publier_enveloppe(self, umk, version, rotation=True):
        enveloppe = creer_enveloppe_cle(
            SECRET, umk, self.profile.public_id, version,
            salt=SALT, wrap_nonce=NONCE)
        payload = {
            **enveloppe,
            'verifier_hash': hashlib.sha256(
                b'muhtasari-e2ee-verifier-v1|' + umk).hexdigest(),
        }
        if rotation:
            payload['rotation_verifier_hash'] = hashlib.sha256(
                deriver_rotation_auth(umk)).hexdigest()
        return self.client.put('/api/auth/e2ee/key/', payload, format='json')

    def _rotation_payload(self):
        rewraps = []
        for blob in self.blobs:
            cek = dechiffrer(
                base64.b64decode(blob['wrapped_cek']), UMK1,
                aad_emballage(blob['content_id'], blob['kind'], 1),
                base64.b64decode(blob['wrap_nonce']))
            nonce, emballee = emballer_cle(
                cek, UMK2,
                aad_emballage(blob['content_id'], blob['kind'], 1))
            rewraps.append({
                'content_id': blob['content_id'],
                'wrapped_cek': base64.b64encode(emballee).decode(),
                'wrap_nonce': base64.b64encode(nonce).decode(),
                'key_version': 1,
            })
        enveloppe = creer_enveloppe_cle(
            SECRET, UMK2, self.profile.public_id, 2,
            salt=SALT, wrap_nonce=NONCE)
        enveloppe['verifier_hash'] = hashlib.sha256(
            b'muhtasari-e2ee-verifier-v1|' + UMK2).hexdigest()
        enveloppe['rotation_verifier_hash'] = hashlib.sha256(
            deriver_rotation_auth(UMK2)).hexdigest()
        return {
            'rotation_proof': base64.b64encode(
                deriver_rotation_auth(UMK1)).decode(),
            'new_envelope': enveloppe,
            'rewrapped_contents': rewraps,
        }

    def test_rotation_complete(self):
        payload = self._rotation_payload()
        response = self.client.post('/api/auth/e2ee/key/rotate/',
                                    payload, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['key_version'], 2)

        enveloppe = self.client.get('/api/auth/e2ee/key/').json()
        self.assertEqual(ouvrir_enveloppe_cle(SECRET, enveloppe), UMK2)

        pull = self.client.get('/api/auth/e2ee/content/pull/').json()
        self.assertEqual(len(pull['contents']), 2)
        for contenu in pull['contents']:
            self.assertEqual(contenu['key_version'], 1)
            clair = ouvrir_blob(contenu, UMK2).decode()
            self.assertIn(PLAIN, clair)
            with self.assertRaises(Exception):
                ouvrir_blob(contenu, UMK1)

    def test_mauvaise_preuve_refusee(self):
        payload = self._rotation_payload()
        payload['rotation_proof'] = base64.b64encode(b'X' * 32).decode()
        response = self.client.post('/api/auth/e2ee/key/rotate/',
                                    payload, format='json')
        self.assertEqual(response.status_code, 403)
        self.assertEqual(
            EncryptedContent.objects.filter(user=self.user).first().key_version, 1)

    def test_rewrap_incomplet_refuse(self):
        payload = self._rotation_payload()
        payload['rewrapped_contents'] = payload['rewrapped_contents'][:1]
        response = self.client.post('/api/auth/e2ee/key/rotate/',
                                    payload, format='json')
        self.assertEqual(response.status_code, 400)
        self.assertIn('missing', response.data)
        self.assertEqual(
            EncryptedContent.objects.filter(user=self.user).first().key_version, 1)

    def test_enveloppe_sans_preuve_refusee(self):
        User.objects.create_user(username='rot2', password='x')
        autre = self.client
        # Nouvel utilisateur sans enveloppe provisionnée pour la rotation.
        from django.contrib.auth.models import User as U
        u2 = U.objects.create_user(username='rot3', password='x')
        UserProfile.objects.create(user=u2, groupe='ETUDIANT',
                                   phone='+243900000111')
        client2 = APIClient()
        client2.force_authenticate(user=u2)
        enveloppe = creer_enveloppe_cle(
            SECRET, UMK1, u2.profile.public_id, 1,
            salt=SALT, wrap_nonce=NONCE)
        client2.put('/api/auth/e2ee/key/', {
            **enveloppe,
            'verifier_hash': hashlib.sha256(
                b'muhtasari-e2ee-verifier-v1|' + UMK1).hexdigest(),
        }, format='json')
        response = client2.post('/api/auth/e2ee/key/rotate/', {
            'rotation_proof': base64.b64encode(b'X' * 32).decode(),
            'new_envelope': enveloppe,
            'rewrapped_contents': [],
        }, format='json')
        self.assertEqual(response.status_code, 409)
