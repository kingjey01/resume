"""Tests — Tâche 79 : transcription audio via Soniox.

Les appels réseau sont simulés : aucun test n'atteint l'API Soniox.

    python manage.py test courses.tests_soniox \
        --settings=resume_backend.settings_test
"""

import os
import tempfile
import sys
from unittest.mock import patch

from django.test import SimpleTestCase, override_settings

from .soniox_service import SonioxService

try:
    sys.stdout.reconfigure(encoding='utf-8')
    sys.stderr.reconfigure(encoding='utf-8')
except Exception:
    pass


class _FakeResponse:
    def __init__(self, status_code, payload=None, text=''):
        self.status_code = status_code
        self._payload = payload or {}
        self.text = text

    def json(self):
        return self._payload


def _fichier_audio():
    fichier = tempfile.NamedTemporaryFile(suffix='.wav', delete=False)
    fichier.write(b'RIFF....WAVEfmt ' + b'\x00' * 64)
    fichier.close()
    return fichier.name


@override_settings(
    SONIOX_API_KEY='jeton-de-test',
    SONIOX_API_BASE_URL='https://api.soniox.test',
    SONIOX_MODEL='stt-async-v5',
    SONIOX_TIMEOUT_SECONDS=5,
    SONIOX_MAX_WAIT_SECONDS=10,
)
class SonioxServiceTest(SimpleTestCase):
    def setUp(self):
        self.chemin = _fichier_audio()

    def tearDown(self):
        try:
            os.unlink(self.chemin)
        except OSError:
            pass

    def _reponses_succes(self):
        upload = _FakeResponse(201, {'id': 'file-1'})
        creation = _FakeResponse(201, {'id': 'tr-1', 'status': 'queued'})
        en_cours = _FakeResponse(200, {'status': 'processing'})
        termine = _FakeResponse(
            200, {'status': 'completed', 'audio_duration_ms': 2000}
        )
        transcript = _FakeResponse(200, {
            'id': 'tr-1',
            'text': 'Bonjour le monde.',
            'tokens': [
                {'text': 'Bonjour', 'start_ms': 0, 'end_ms': 500,
                 'confidence': 0.9},
                {'text': 'le', 'start_ms': 500, 'end_ms': 800,
                 'confidence': 0.8},
                {'text': 'monde.', 'start_ms': 800, 'end_ms': 2000,
                 'confidence': 0.95},
                {'text': '<end>', 'start_ms': 2000, 'end_ms': 2000,
                 'confidence': 0.0},
            ],
        })
        return upload, creation, en_cours, termine, transcript

    @patch('courses.soniox_service.time.sleep', return_value=None)
    @patch('courses.soniox_service.requests.delete')
    @patch('courses.soniox_service.requests.get')
    @patch('courses.soniox_service.requests.post')
    def test_transcription_reussie(self, post, get, delete, _sleep):
        upload, creation, en_cours, termine, transcript = self._reponses_succes()
        post.side_effect = [upload, creation]
        get.side_effect = [en_cours, termine, transcript]

        resultat = SonioxService().transcribe_file(self.chemin)

        self.assertTrue(resultat['success'])
        self.assertEqual(resultat['transcript'], 'Bonjour le monde.')
        self.assertEqual(resultat['duration'], 2.0)
        self.assertAlmostEqual(resultat['coverage'], 100.0)
        self.assertEqual(len(resultat['words']), 3)  # <end> filtré
        self.assertAlmostEqual(resultat['confidence'], (0.9 + 0.8 + 0.95) / 3, places=4)

        # Upload multipart + création JSON.
        self.assertEqual(post.call_count, 2)
        self.assertIn('files', post.call_args_list[0].kwargs)
        self.assertEqual(
            post.call_args_list[1].kwargs['json']['model'], 'stt-async-v5'
        )
        self.assertIn('file_id', post.call_args_list[1].kwargs['json'])
        # Nettoyage : transcription puis fichier.
        self.assertEqual(delete.call_count, 2)

    @patch('courses.soniox_service.time.sleep', return_value=None)
    @patch('courses.soniox_service.requests.delete')
    @patch('courses.soniox_service.requests.get')
    @patch('courses.soniox_service.requests.post')
    def test_statut_error_retourne_un_echec(self, post, get, delete, _sleep):
        post.side_effect = [
            _FakeResponse(201, {'id': 'file-1'}),
            _FakeResponse(201, {'id': 'tr-1'}),
        ]
        get.return_value = _FakeResponse(200, {
            'status': 'error',
            'error_type': 'transcription_failed',
            'error_message': 'audio illisible',
        })

        resultat = SonioxService().transcribe_file(self.chemin)

        self.assertFalse(resultat['success'])
        self.assertIn('transcription_failed', resultat['error'])
        self.assertEqual(delete.call_count, 2)

    @patch('courses.soniox_service.time.sleep', return_value=None)
    @patch('courses.soniox_service.requests.delete')
    @patch('courses.soniox_service.requests.get')
    @patch('courses.soniox_service.requests.post')
    def test_langue_fournie_devient_language_hint(self, post, get, delete, _sleep):
        post.side_effect = [
            _FakeResponse(201, {'id': 'file-1'}),
            _FakeResponse(201, {'id': 'tr-1'}),
        ]
        get.side_effect = [
            _FakeResponse(200, {'status': 'completed', 'audio_duration_ms': 1000}),
            _FakeResponse(200, {'text': 'Bonjour', 'tokens': []}),
        ]

        SonioxService().transcribe_file(self.chemin, language='fr')

        self.assertEqual(
            post.call_args_list[1].kwargs['json']['language_hints'], ['fr']
        )

    @patch('courses.soniox_service.requests.delete')
    @patch('courses.soniox_service.requests.post')
    def test_cle_absente_ne_fait_aucun_appel(self, post, delete):
        with override_settings(SONIOX_API_KEY=''):
            resultat = SonioxService().transcribe_file(self.chemin)

        self.assertFalse(resultat['success'])
        self.assertIn('non configuré', resultat['error'])
        post.assert_not_called()
        delete.assert_not_called()

    @patch('courses.soniox_service.time.sleep', return_value=None)
    @patch('courses.soniox_service.requests.delete')
    @patch('courses.soniox_service.requests.get')
    @patch('courses.soniox_service.requests.post')
    def test_timeout_du_traitement(self, post, get, delete, _sleep):
        post.side_effect = [
            _FakeResponse(201, {'id': 'file-1'}),
            _FakeResponse(201, {'id': 'tr-1'}),
        ]
        get.return_value = _FakeResponse(200, {'status': 'processing'})

        with override_settings(SONIOX_MAX_WAIT_SECONDS=0):
            resultat = SonioxService().transcribe_file(self.chemin)

        self.assertFalse(resultat['success'])
        self.assertIn('délai', resultat['error'].lower())
        self.assertEqual(delete.call_count, 2)

    @patch('courses.soniox_service.requests.post')
    def test_erreur_http_upload(self, post):
        post.return_value = _FakeResponse(
            401,
            {'error_type': 'unauthenticated', 'message': 'clé invalide'},
        )

        resultat = SonioxService().transcribe_file(self.chemin)

        self.assertFalse(resultat['success'])
        self.assertIn('unauthenticated', resultat['error'])
        self.assertIn('401', resultat['error'])
