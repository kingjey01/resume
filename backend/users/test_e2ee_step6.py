"""Étape 6 E2EE : migration assistée, sans purge des originaux."""
import base64
import json

from django.contrib.auth.models import User
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, Summary, Transcription
from e2ee.core import creer_blob
from users.models import E2EEMigrationRecord, UserProfile

UMK = bytes(range(32))
CEK = bytes(range(32, 64))
NONCE = bytes(range(0xA0, 0xAC))
WRAP_NONCE = bytes(range(0xB0, 0xBC))


class MigrationTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='mig1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000080',
        )
        self.personal = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.shared = Course.objects.create(
            nom='Partagé', filiere='', university='', scope='shared',
        )
        self.session = Session.objects.create(
            course=self.personal, date=timezone.now(), summary_title='T',
        )
        self.summary = Summary.objects.create(
            titre='Résumé perso', texte_resume='Texte personnel à migrer',
            course=self.personal, author_type='ai', author_user=self.user,
            scope='personal', is_validated=True,
        )
        self.transcription = Transcription.objects.create(
            session=self.session,
            texte_transcription='Transcription personnelle à migrer',
            status='completed',
        )
        Summary.objects.create(
            titre='Résumé partagé', texte_resume='Contenu public',
            course=self.shared, author_type='cp', is_validated=True,
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_rapport_ne_contient_que_le_personnel_et_aucun_texte(self):
        response = self.client.get('/api/auth/e2ee/migration/')
        self.assertEqual(response.status_code, 200)
        data = response.json()
        self.assertEqual(data['total'], 2)
        self.assertNotIn('Texte personnel', json.dumps(data))
        self.assertNotIn('Transcription personnelle', json.dumps(data))
        kinds = {i['kind'] for i in data['items']}
        self.assertEqual(kinds, {'summary', 'transcription'})

    def test_export_marque_et_retourne_le_contenu(self):
        rapport = self.client.get('/api/auth/e2ee/migration/').json()
        items = [{'kind': i['kind'], 'source_id': i['source_id']}
                 for i in rapport['items']]
        response = self.client.post('/api/auth/e2ee/migration/export/',
                                    {'items': items}, format='json')
        self.assertEqual(response.status_code, 200)
        exports = response.json()['items']
        self.assertEqual(len(exports), 2)
        textes = [
            e['payload'].get('texte_resume') or
            e['payload'].get('texte_transcription')
            for e in exports
        ]
        self.assertIn('Texte personnel à migrer', textes)
        self.assertTrue(all(
            r.status == 'exported'
            for r in E2EEMigrationRecord.objects.filter(user=self.user)
        ))

    def _push_blob(self, kind, contenu):
        blob = creer_blob(
            contenu.encode('utf-8'), UMK, 'XS0000', kind,
            cek=CEK, nonce=NONCE, wrap_nonce=WRAP_NONCE,
        )
        response = self.client.post('/api/auth/e2ee/content/push/', {
            'operations': [{
                'action': 'upsert',
                'content_id': blob['content_id'],
                'kind': kind,
                'format': blob['format'],
                'key_version': 1,
                'nonce': blob['nonce'],
                'ciphertext': blob['ciphertext'],
                'wrapped_cek': blob['wrapped_cek'],
                'wrap_nonce': blob['wrap_nonce'],
            }]
        }, format='json')
        self.assertEqual(response.status_code, 200)
        return blob['content_id']

    def test_confirmation_sans_purge_des_originaux(self):
        rapport = self.client.get('/api/auth/e2ee/migration/').json()
        items = [{'kind': i['kind'], 'source_id': i['source_id']}
                 for i in rapport['items']]
        self.client.post('/api/auth/e2ee/migration/export/',
                         {'items': items}, format='json')

        confirmations = []
        for item in items:
            content_id = self._push_blob(item['kind'], 'Blob migré')
            confirmations.append({**item, 'content_id': content_id})

        response = self.client.post('/api/auth/e2ee/migration/confirm/',
                                    {'items': confirmations}, format='json')
        self.assertEqual(response.status_code, 200)
        self.assertTrue(all(
            r['status'] == 'verified' for r in response.json()['results']))

        # Les originaux en clair sont toujours présents : aucune purge.
        self.summary.refresh_from_db()
        self.transcription.refresh_from_db()
        self.assertEqual(self.summary.texte_resume, 'Texte personnel à migrer')
        self.assertEqual(self.transcription.texte_transcription,
                         'Transcription personnelle à migrer')
        self.assertTrue(all(
            r.status == 'verified'
            for r in E2EEMigrationRecord.objects.filter(user=self.user)
        ))

    def test_confirmation_sans_blob_refusee(self):
        rapport = self.client.get('/api/auth/e2ee/migration/').json()
        item = rapport['items'][0]
        response = self.client.post('/api/auth/e2ee/migration/confirm/', {
            'items': [{
                'kind': item['kind'], 'source_id': item['source_id'],
                'content_id': '11111111-2222-3333-4444-555555555555',
            }]
        }, format='json')
        self.assertEqual(
            response.json()['results'][0]['status'], 'rejected')

    def test_annulation_remet_en_attente(self):
        rapport = self.client.get('/api/auth/e2ee/migration/').json()
        items = [{'kind': i['kind'], 'source_id': i['source_id']}
                 for i in rapport['items']]
        self.client.post('/api/auth/e2ee/migration/export/',
                         {'items': items}, format='json')
        response = self.client.post('/api/auth/e2ee/migration/cancel/',
                                    {'items': items}, format='json')
        self.assertEqual(response.json()['cancelled'], 2)
        self.assertTrue(all(
            r.status == 'pending'
            for r in E2EEMigrationRecord.objects.filter(user=self.user)
        ))

    def test_idempotence_du_rapport(self):
        self.client.get('/api/auth/e2ee/migration/')
        self.client.get('/api/auth/e2ee/migration/')
        self.assertEqual(
            E2EEMigrationRecord.objects.filter(user=self.user).count(), 2)

    def test_isolation(self):
        self.client.get('/api/auth/e2ee/migration/')
        autre = User.objects.create_user(username='mig2', password='x')
        UserProfile.objects.create(
            user=autre, groupe='ETUDIANT', phone='+243900000081',
        )
        client2 = APIClient()
        client2.force_authenticate(user=autre)
        self.assertEqual(client2.get('/api/auth/e2ee/migration/').json()['total'], 0)
