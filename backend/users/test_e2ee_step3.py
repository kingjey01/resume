"""Étape 3 E2EE : blobs chiffrés et synchronisation push/pull."""
import base64
import hashlib

from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from e2ee.core import creer_blob, ouvrir_blob
from users.models import EncryptedContent, UserProfile

UMK = bytes(range(32))
CEK = bytes(range(32, 64))
NONCE = bytes(range(0xA0, 0xAC))
WRAP_NONCE = bytes(range(0xB0, 0xBC))
CONTENT_ID = '11111111-2222-3333-4444-555555555555'
PLAINTEXT = 'Résumé confidentiel — E2EE étape 3'


class EncryptedContentTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='blob1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000060',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def _blob(self, plaintext=PLAINTEXT, version=1, content_id=CONTENT_ID):
        return creer_blob(
            plaintext.encode('utf-8'), UMK, 'XS0000', 'summary',
            content_id=content_id, key_version=version, cek=CEK,
            nonce=NONCE, wrap_nonce=WRAP_NONCE,
        )

    def _push(self, blob, action='upsert'):
        return self.client.post('/api/auth/e2ee/content/push/', {
            'operations': [{
                'action': action,
                'content_id': blob['content_id'],
                'kind': blob['kind'],
                'format': blob['format'],
                'key_version': blob['key_version'],
                'nonce': blob['nonce'],
                'ciphertext': blob['ciphertext'],
                'wrapped_cek': blob['wrapped_cek'],
                'wrap_nonce': blob['wrap_nonce'],
            }],
        }, format='json')

    def test_push_pull_et_dechiffrement_client(self):
        blob = self._blob()
        envoi = self._push(blob)
        self.assertEqual(envoi.status_code, 200, envoi.data)
        self.assertEqual(envoi.json()['results'][0]['status'], 'applied')

        pull = self.client.get('/api/auth/e2ee/content/pull/')
        self.assertEqual(pull.status_code, 200)
        contenus = pull.json()['contents']
        self.assertEqual(len(contenus), 1)
        recu = contenus[0]
        self.assertEqual(recu['ciphertext'], blob['ciphertext'])
        self.assertFalse(recu['deleted'])
        self.assertEqual(ouvrir_blob(recu, UMK).decode('utf-8'), PLAINTEXT)

    def test_aucun_texte_clair_en_base(self):
        self._push(self._blob())
        blob = EncryptedContent.objects.get(user=self.user)
        champs = [
            blob.ciphertext, blob.wrapped_cek, blob.nonce,
            blob.wrap_nonce, blob.sha256,
        ]
        for valeur in champs:
            self.assertNotIn('confidentiel', valeur.lower())
            self.assertNotIn('résumé', valeur.lower())
        self.assertNotEqual(blob.wrapped_cek, base64.b64encode(CEK).decode())

    def test_serveur_ne_peut_pas_dechiffrer(self):
        self._push(self._blob())
        blob = EncryptedContent.objects.get(user=self.user)
        recu = {
            'format': blob.format,
            'content_id': str(blob.content_id),
            'kind': blob.kind,
            'owner_public_id': 'XS0000',
            'key_version': blob.key_version,
            'nonce': blob.nonce,
            'ciphertext': blob.ciphertext,
            'wrapped_cek': blob.wrapped_cek,
            'wrap_nonce': blob.wrap_nonce,
        }
        with self.assertRaises(Exception):
            ouvrir_blob(recu, bytes(32))

    def test_empreinte_calculee_par_le_serveur(self):
        blob = self._blob()
        self._push(blob)
        serveur = EncryptedContent.objects.get(user=self.user)
        attendu = hashlib.sha256(
            base64.b64decode(blob['ciphertext'])).hexdigest()
        self.assertEqual(serveur.sha256, attendu)

    def test_push_idempotent_meme_version(self):
        blob = self._blob()
        self._push(blob)
        second = self._push(blob)
        self.assertEqual(second.json()['results'][0]['status'], 'applied')
        self.assertEqual(
            EncryptedContent.objects.filter(user=self.user).count(), 1)

    def test_meme_version_contenu_different_refuse(self):
        self._push(self._blob())
        autre = self._blob(plaintext='Autre contenu sensible')
        response = self._push(autre)
        self.assertEqual(response.json()['results'][0]['status'], 'conflict')

    def test_version_inferieure_refusee(self):
        self._push(self._blob(version=2))
        response = self._push(self._blob(version=1))
        self.assertEqual(response.json()['results'][0]['status'], 'conflict')

    def test_version_superieure_remplace(self):
        self._push(self._blob(version=1))
        nouveau = self._blob(plaintext='Version deux', version=2)
        response = self._push(nouveau)
        self.assertEqual(response.json()['results'][0]['status'], 'applied')
        pull = self.client.get('/api/auth/e2ee/content/pull/').json()
        recu = pull['contents'][0]
        self.assertEqual(ouvrir_blob(recu, UMK).decode('utf-8'), 'Version deux')

    def test_suppression_tombstone(self):
        self._push(self._blob())
        suppression = self._push(self._blob(), action='delete')
        self.assertEqual(
            suppression.json()['results'][0]['status'], 'applied')
        pull = self.client.get('/api/auth/e2ee/content/pull/').json()
        self.assertTrue(pull['contents'][0]['deleted'])
        self.assertEqual(pull['contents'][0]['ciphertext'], '')
        detail = self.client.get(
            f'/api/auth/e2ee/content/{CONTENT_ID}/')
        self.assertEqual(detail.status_code, 404)

    def test_filtre_since(self):
        self._push(self._blob())
        pull = self.client.get(
            '/api/auth/e2ee/content/pull/', {'since': '2999-01-01T00:00:00Z'})
        self.assertEqual(pull.json()['contents'], [])

    def test_isolation_entre_utilisateurs(self):
        self._push(self._blob())
        autre = User.objects.create_user(username='blob2', password='x')
        UserProfile.objects.create(
            user=autre, groupe='ETUDIANT', phone='+243900000061',
        )
        client2 = APIClient()
        client2.force_authenticate(user=autre)
        self.assertEqual(
            client2.get('/api/auth/e2ee/content/pull/').json()['contents'], [])
        detail = client2.get(f'/api/auth/e2ee/content/{CONTENT_ID}/')
        self.assertEqual(detail.status_code, 404)

    def test_taille_excessive_refusee(self):
        import os
        blob = creer_blob(
            os.urandom(2 * 1024 * 1024 + 1), UMK, 'XS0000', 'summary',
            content_id=CONTENT_ID, key_version=1, cek=CEK,
            nonce=NONCE, wrap_nonce=WRAP_NONCE,
        )
        response = self._push(blob)
        self.assertEqual(response.json()['results'][0]['status'], 'rejected')

    def test_kind_invalide_refuse(self):
        blob = self._blob()
        payload = {
            'operations': [{
                'action': 'upsert', 'content_id': blob['content_id'],
                'kind': 'inconnu', 'format': blob['format'],
                'key_version': 1, 'nonce': blob['nonce'],
                'ciphertext': blob['ciphertext'],
                'wrapped_cek': blob['wrapped_cek'],
                'wrap_nonce': blob['wrap_nonce'],
            }]
        }
        response = self.client.post('/api/auth/e2ee/content/push/',
                                    payload, format='json')
        self.assertEqual(response.json()['results'][0]['status'], 'rejected')

    def test_auth_obligatoire(self):
        client = APIClient()
        self.assertEqual(
            client.get('/api/auth/e2ee/content/pull/').status_code, 401)
