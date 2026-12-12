"""Tests de conformité E2EE — étape 1 (vecteurs communs Dart/Python)."""
import base64
import json
import unittest
from pathlib import Path

from e2ee import core

VECTORS = Path(__file__).resolve().parents[2] / 'test' / 'fixtures' / 'e2ee_vectors.json'


class E2eeVectorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.v = json.loads(VECTORS.read_text(encoding='utf-8'))

    def test_secret_et_normalisation(self):
        self.assertEqual(core.normaliser_secret(self.v['recovery_secret']),
                         self.v['recovery_secret_normalized'])
        self.assertEqual(core.formater_secret(self.v['recovery_secret']),
                         self.v['recovery_secret_formatted'])
        self.assertEqual(len(self.v['recovery_secret_normalized']), 32)

    def test_derivation_kek(self):
        kdf = self.v['kdf']
        kek = core.deriver_kek(
            self.v['recovery_secret'], base64.b64decode(kdf['salt_b64']),
            memory_kib=kdf['memory_kib'], iterations=kdf['iterations'],
            parallelism=kdf['parallelism'],
        )
        self.assertEqual(kek.hex(), self.v['kek_hex'])

    def test_enveloppe_umk(self):
        umk = core.ouvrir_enveloppe_cle(
            self.v['recovery_secret'], self.v['key_envelope'])
        self.assertEqual(umk.hex(), self.v['umk_hex'])

    def test_verifier_de_possession(self):
        import hashlib
        attendu = hashlib.sha256(
            b'muhtasari-e2ee-verifier-v1|' + bytes.fromhex(self.v['umk_hex'])
        ).hexdigest()
        self.assertEqual(attendu, self.v['verifier_hash'])

    def test_preuve_de_rotation(self):
        import base64
        import hashlib
        auth = core.deriver_rotation_auth(bytes.fromhex(self.v['umk_hex']))
        self.assertEqual(base64.b64encode(auth).decode(),
                         self.v['rotation_auth_b64'])
        self.assertEqual(hashlib.sha256(auth).hexdigest(),
                         self.v['rotation_verifier_hash'])

    def test_job_ephemere(self):
        from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
        job = self.v['job']
        privee = X25519PrivateKey.from_private_bytes(
            bytes.fromhex(job['client_private_key_hex']))
        clair = core.dechiffrer_job({
            'server_public_key': job['server_public_key_b64'],
            'nonce': job['nonce_b64'],
            'ciphertext': job['ciphertext_b64'],
        }, privee, job['job_id'])
        self.assertEqual(clair.decode('utf-8'), job['plaintext_utf8'])
        with self.assertRaises(Exception):
            core.dechiffrer_job({
                'server_public_key': job['server_public_key_b64'],
                'nonce': job['nonce_b64'],
                'ciphertext': job['ciphertext_b64'],
            }, privee, 'autre-job')

    def test_blob_et_chiffrement(self):
        contenu = self.v['content']
        blob = contenu['blob']
        self.assertEqual(blob['ciphertext'],
                         base64.b64encode(
                             base64.b64decode(blob['ciphertext'])).decode())
        umk = bytes.fromhex(self.v['umk_hex'])
        clair = core.ouvrir_blob(blob, umk).decode('utf-8')
        self.assertEqual(clair, contenu['plaintext_utf8'])

        recree = core.creer_blob(
            contenu['plaintext_utf8'].encode('utf-8'), umk,
            self.v['owner_public_id'], contenu['kind'],
            content_id=contenu['content_id'], key_version=1,
            cek=bytes.fromhex(contenu['cek_hex']),
            nonce=base64.b64decode(contenu['nonce_b64']),
            wrap_nonce=base64.b64decode(contenu['wrap_nonce_b64']),
        )
        self.assertEqual(recree['ciphertext'], blob['ciphertext'])
        self.assertEqual(recree['wrapped_cek'], blob['wrapped_cek'])

    def test_contenu_altere_rejete(self):
        blob = dict(self.v['content']['blob'])
        chiffre = bytearray(base64.b64decode(blob['ciphertext']))
        chiffre[0] ^= 0x01
        blob['ciphertext'] = base64.b64encode(bytes(chiffre)).decode()
        with self.assertRaises(core.E2EEError):
            core.ouvrir_blob(blob, bytes.fromhex(self.v['umk_hex']))

    def test_mauvaise_cle_rejetee(self):
        blob = self.v['content']['blob']
        with self.assertRaises(core.E2EEError):
            core.ouvrir_blob(blob, bytes(32))

    def test_mauvais_secret_rejete(self):
        with self.assertRaises(core.E2EEError):
            core.ouvrir_enveloppe_cle(
                self.v['recovery_secret_formatted'].replace('A', 'B', 1),
                self.v['key_envelope'],
            )

    def test_aad_altere_rejete(self):
        blob = dict(self.v['content']['blob'])
        blob['kind'] = 'transcription'
        with self.assertRaises(core.E2EEError):
            core.ouvrir_blob(blob, bytes.fromhex(self.v['umk_hex']))


if __name__ == '__main__':
    unittest.main()
