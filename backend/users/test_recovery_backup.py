"""Récupération de compte et sauvegarde chiffrée (Prompt 3)."""
import base64
import hashlib
import tempfile

from django.contrib.auth.models import User
from django.test import TestCase, override_settings
from rest_framework.test import APIClient

from users.models import AccountRecovery, EncryptedBackup, UserProfile


@override_settings(
    OTP_TEST_MODE=True,
    OTP_TEST_PHONE_NUMBERS=['+243900000099'],
)
class RecoveryFlowTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='rec1', password='x')
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000001',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_generation_et_statut_du_code(self):
        response = self.client.post('/api/auth/recovery-code/', {}, format='json')
        self.assertEqual(response.status_code, 200)
        code = response.data['recovery_code']
        self.assertRegex(
            code, r'^[A-Z2-7]{4}(-[A-Z2-7]{4}){7}$')

        self.profile.refresh_from_db()
        self.assertTrue(self.profile.recovery_code_hash)
        self.assertNotEqual(self.profile.recovery_code_hash, code)

        statut = self.client.get('/api/auth/recovery-code/status/')
        self.assertTrue(statut.data['exists'])


    def test_rotation_code_refusee_si_e2ee_actif(self):
        from users.models import UserKeyEnvelope
        UserKeyEnvelope.objects.create(
            user=self.user, owner_public_id=self.profile.public_id,
            key_version=1, kdf={'name': 'argon2id', 'memory_kib': 65536,
                                'iterations': 3, 'parallelism': 1,
                                'salt': 'AAAAAAAAAAAAAAAAAAAAAA=='},
            wrapped_umk='A' * 64, wrap_nonce='A' * 16,
            verifier_hash='0' * 64,
        )
        response = self.client.post('/api/auth/recovery-code/', {},
                                    format='json')
        self.assertEqual(response.status_code, 409)
        self.assertEqual(response.data.get('code'), 'e2ee_key_active')

    def test_code_invalide_refuse(self):
        self.client.post('/api/auth/recovery-code/', {}, format='json')
        response = self.client.post('/api/auth/recovery/verify/', {
            'public_id': self.profile.public_id,
            'recovery_code': 'AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-GGGG-HHHH',
        }, format='json')
        self.assertEqual(response.status_code, 400)

    def test_recuperation_sur_nouveau_telephone(self):
        code = self.client.post('/api/auth/recovery-code/', {},
                                format='json').data['recovery_code']
        verify = self.client.post('/api/auth/recovery/verify/', {
            'public_id': self.profile.public_id,
            'recovery_code': code,
        }, format='json')
        self.assertEqual(verify.status_code, 200)
        token = verify.data['recovery_token']

        otp = self.client.post('/api/auth/recovery/request-otp/', {
            'recovery_token': token,
            'phone': '+243900000099',
        }, format='json')
        self.assertEqual(otp.status_code, 200)
        self.assertTrue(otp.data.get('test_mode'))
        code_otp = otp.data['otp_code']

        relink = self.client.post('/api/auth/recovery/relink/', {
            'recovery_token': token,
            'phone': '+243900000099',
            'otp': code_otp,
        }, format='json')
        self.assertEqual(relink.status_code, 200, relink.data)
        self.assertIn('access', relink.data)
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.phone, '0900000099')
        self.assertFalse(
            AccountRecovery.objects.filter(profile=self.profile).exists()
        )

    def test_numero_deja_utilise_refuse(self):
        autre = User.objects.create_user(username='rec2', password='x')
        UserProfile.objects.create(
            user=autre, groupe='ETUDIANT', phone='+243900000099',
        )
        code = self.client.post('/api/auth/recovery-code/', {},
                                format='json').data['recovery_code']
        token = self.client.post('/api/auth/recovery/verify/', {
            'public_id': self.profile.public_id,
            'recovery_code': code,
        }, format='json').data['recovery_token']
        response = self.client.post('/api/auth/recovery/request-otp/', {
            'recovery_token': token,
            'phone': '+243900000099',
        }, format='json')
        self.assertEqual(response.status_code, 409)


class EncryptedBackupTests(TestCase):
    def setUp(self):
        self.media = tempfile.mkdtemp()
        self.override = override_settings(MEDIA_ROOT=self.media)
        self.override.enable()
        self.addCleanup(self.override.disable)

        self.user = User.objects.create_user(username='bak1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000030',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def _payload(self, contenu=b'contenu chiffre opaque'):
        return {
            'salt': base64.b64encode(b'sel-de-test-16b').decode(),
            'sha256': hashlib.sha256(contenu).hexdigest(),
            'version': 1,
            'ciphertext': base64.b64encode(contenu).decode(),
        }

    def test_upload_et_lecture(self):
        envoi = self.client.put('/api/auth/backup/', self._payload(),
                                format='json')
        self.assertEqual(envoi.status_code, 200, envoi.data)
        self.assertTrue(EncryptedBackup.objects.filter(user=self.user).exists())

        lecture = self.client.get('/api/auth/backup/')
        self.assertEqual(lecture.status_code, 200)
        self.assertTrue(lecture.data['exists'])
        contenu = base64.b64decode(lecture.data['ciphertext'])
        self.assertEqual(contenu, b'contenu chiffre opaque')

    def test_empreinte_invalide_refusee(self):
        payload = self._payload()
        payload['sha256'] = '0' * 64
        response = self.client.put('/api/auth/backup/', payload, format='json')
        self.assertEqual(response.status_code, 400)

    def test_isolation_entre_utilisateurs(self):
        self.client.put('/api/auth/backup/', self._payload(), format='json')

        autre = User.objects.create_user(username='bak2', password='x')
        UserProfile.objects.create(
            user=autre, groupe='ETUDIANT', phone='+243900000031',
        )
        client2 = APIClient()
        client2.force_authenticate(user=autre)
        lecture = client2.get('/api/auth/backup/')
        self.assertFalse(lecture.data['exists'])

    def test_suppression(self):
        self.client.put('/api/auth/backup/', self._payload(), format='json')
        self.client.delete('/api/auth/backup/')
        self.assertFalse(EncryptedBackup.objects.filter(user=self.user).exists())
