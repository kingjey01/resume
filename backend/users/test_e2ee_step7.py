"""Étape 7 E2EE : audit, restauration et purge conditionnelle."""
import base64
import hashlib

from django.contrib.auth.models import User
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, Summary, Transcription
from e2ee.core import (
    creer_blob, creer_enveloppe_cle, ouvrir_blob, ouvrir_enveloppe_cle,
)
from users.e2ee_audit import inventaire, rechercher_valeur
from users.e2ee_purge import PurgeRefusee, purger_migres
from users.models import (
    E2EEMigrationRecord, EncryptedContent, UserKeyEnvelope, UserProfile,
)

SECRET = 'ABCD-EFGH-JKLM-NPQR-STUV-WXYZ-2345-67AB'
UMK = bytes(range(32))
CEK = bytes(range(32, 64))
NONCE = bytes(range(0xA0, 0xAC))
WRAP_NONCE = bytes(range(0xB0, 0xBC))
PLAINTEXT = 'Contenu personnel unique audit-7'


class AuditAndPurgeTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='audit1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000090',
        )
        self.course = Course.objects.create(
            nom='Perso audit', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(), summary_title='S',
        )
        self.summary = Summary.objects.create(
            titre='Résumé audit', texte_resume=PLAINTEXT,
            course=self.course, author_type='ai', author_user=self.user,
            scope='personal', is_validated=True,
        )
        self.transcription = Transcription.objects.create(
            session=self.session, texte_transcription=PLAINTEXT,
            status='completed',
        )

        self.blob_summary = creer_blob(
            PLAINTEXT.encode(), UMK, 'XS0000', 'summary',
            content_id='11111111-1111-1111-1111-111111111111',
            cek=CEK, nonce=NONCE, wrap_nonce=WRAP_NONCE)
        self.blob_transcription = creer_blob(
            PLAINTEXT.encode(), UMK, 'XS0000', 'transcription',
            content_id='22222222-2222-2222-2222-222222222222',
            cek=CEK, nonce=NONCE, wrap_nonce=WRAP_NONCE)

        self.success = E2EEMigrationRecord.objects.create(
            user=self.user, kind='summary', source_id=self.summary.id,
            status='verified', content_id=self.blob_summary['content_id'],
            verified_at=timezone.now(),
        )
        self.pending = E2EEMigrationRecord.objects.create(
            user=self.user, kind='transcription',
            source_id=self.transcription.id, status='pending',
        )
        EncryptedContent.objects.create(
            user=self.user, content_id=self.blob_summary['content_id'],
            kind='summary', nonce=self.blob_summary['nonce'],
            ciphertext=self.blob_summary['ciphertext'],
            wrapped_cek=self.blob_summary['wrapped_cek'],
            wrap_nonce=self.blob_summary['wrap_nonce'],
            sha256=hashlib.sha256(base64.b64decode(
                self.blob_summary['ciphertext'])).hexdigest(),
        )

    def test_inventaire_et_recherche(self):
        rapport = inventaire(self.user)
        self.assertEqual(rapport['resumes_personnels_en_clair'], 1)
        self.assertEqual(rapport['transcriptions_personnelles_en_clair'], 1)
        self.assertEqual(rapport['blobs_chiffres'], 1)

        occurrences = rechercher_valeur(PLAINTEXT, self.user)
        modeles = {o['model'] for o in occurrences}
        self.assertIn('Summary', modeles)
        self.assertIn('Transcription', modeles)

    def test_purge_refusee_sans_confirmation(self):
        with self.assertRaises(PurgeRefusee):
            purger_migres(user=self.user, confirmation=False, dry_run=False)

    def test_dry_run_ne_modifie_rien(self):
        rapport = purger_migres(user=self.user, confirmation=False, dry_run=True)
        self.assertEqual(rapport['eligibles'], 1)
        self.assertEqual(rapport['purges'], 0)
        self.summary.refresh_from_db()
        self.assertEqual(self.summary.texte_resume, PLAINTEXT)

    def test_purge_seulement_verifie_avec_blob(self):
        rapport = purger_migres(user=self.user, confirmation=True, dry_run=False)
        self.assertEqual(rapport['purges'], 1)
        self.summary.refresh_from_db()
        self.assertEqual(self.summary.texte_resume, '')
        self.assertEqual(self.summary.titre, 'Résumé migré (chiffré)')
        # La transcription n'est pas vérifiée : son texte reste.
        self.transcription.refresh_from_db()
        self.assertEqual(self.transcription.texte_transcription, PLAINTEXT)
        self.success.refresh_from_db()
        self.assertIsNotNone(self.success.purged_at)

    def test_purge_ignore_si_blob_absent(self):
        EncryptedContent.objects.all().delete()
        rapport = purger_migres(user=self.user, confirmation=True, dry_run=False)
        self.assertEqual(rapport['purges'], 0)
        self.assertTrue(rapport['ignores'])
        self.summary.refresh_from_db()
        self.assertEqual(self.summary.texte_resume, PLAINTEXT)

    def test_audit_apres_purge_ne_trouve_plus_le_resume(self):
        purger_migres(user=self.user, confirmation=True, dry_run=False)
        occurrences = rechercher_valeur(PLAINTEXT, self.user)
        modeles = {o['model'] for o in occurrences}
        self.assertNotIn('Summary', modeles)
        self.assertIn('Transcription', modeles)  # non migrée, donc intacte


class RestoreDrillTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='restore1', password='x')
        self.profile = UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000091',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_restauration_sur_nouvel_appareil(self):
        enveloppe = creer_enveloppe_cle(
            SECRET, UMK, self.profile.public_id, 1,
            salt=bytes(range(16)), wrap_nonce=bytes(range(12)),
        )
        verifier = hashlib.sha256(
            b'muhtasari-e2ee-verifier-v1|' + UMK).hexdigest()
        self.client.put('/api/auth/e2ee/key/', {
            **enveloppe, 'verifier_hash': verifier,
        }, format='json')

        blob = creer_blob(
            PLAINTEXT.encode(), UMK, self.profile.public_id, 'summary',
            content_id='33333333-3333-3333-3333-333333333333',
            cek=CEK, nonce=NONCE, wrap_nonce=WRAP_NONCE)
        self.client.post('/api/auth/e2ee/content/push/', {'operations': [{
            'action': 'upsert', 'content_id': blob['content_id'],
            'kind': blob['kind'], 'format': blob['format'],
            'key_version': 1, 'nonce': blob['nonce'],
            'ciphertext': blob['ciphertext'],
            'wrapped_cek': blob['wrapped_cek'],
            'wrap_nonce': blob['wrap_nonce'],
        }]}, format='json')

        # Nouvel appareil : récupère l'enveloppe et le blob, puis déchiffre.
        enveloppe_servie = self.client.get('/api/auth/e2ee/key/').json()
        umk = ouvrir_enveloppe_cle(SECRET, enveloppe_servie)
        self.assertEqual(umk, UMK)

        pull = self.client.get('/api/auth/e2ee/content/pull/').json()
        contenu = pull['contents'][0]
        self.assertEqual(
            ouvrir_blob(contenu, umk).decode('utf-8'), PLAINTEXT)
