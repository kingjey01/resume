"""Transcription audio asynchrone via Soniox (fournisseur de transcription).

Flux officiel de l'API async Soniox (base ``https://api.soniox.com``) :

1. ``POST /v1/files`` (multipart, champ ``file``) → ``file_id`` ;
2. ``POST /v1/transcriptions`` ``{model, file_id}`` → ``transcription_id`` ;
3. ``GET /v1/transcriptions/{id}`` jusqu'à ``status = completed`` (ou ``error``) ;
4. ``GET /v1/transcriptions/{id}/transcript`` → ``text`` + ``tokens[]``.

Authentification : ``Authorization: Bearer <SONIOX_API_KEY>``.

La configuration vient uniquement de l'environnement (aucune clé en dur) :
``SONIOX_API_KEY``, ``SONIOX_API_BASE_URL``, ``SONIOX_MODEL``,
``SONIOX_TIMEOUT_SECONDS`` et, en option, ``SONIOX_MAX_WAIT_SECONDS``.
"""

import logging
import mimetypes
import os
import tempfile
import time

import requests
from django.conf import settings

logger = logging.getLogger(__name__)


class SonioxError(Exception):
    """Erreur métier ou technique retournée par Soniox."""


class SonioxService:
    """Service de transcription Soniox, interface compatible avec l'ancien
    service de transcription utilisé par ``AudioProcessor``."""

    # Un audio dont moins de 90 % est couvert est considéré comme incomplet.
    SEUIL_COUVERTURE = 90.0

    DEFAULT_BASE_URL = 'https://api.soniox.com'
    DEFAULT_MODEL = 'stt-async-v5'
    DEFAULT_TIMEOUT = 120
    DEFAULT_MAX_WAIT = 1800
    POLL_INTERVAL = 2.0

    # ── Configuration lue à chaque appel (compatible override_settings) ──

    def _api_key(self):
        return (getattr(settings, 'SONIOX_API_KEY', '') or '').strip()

    def _base_url(self):
        return (
            getattr(settings, 'SONIOX_API_BASE_URL', '') or
            self.DEFAULT_BASE_URL
        ).rstrip('/')

    def _model(self):
        return (
            getattr(settings, 'SONIOX_MODEL', '') or self.DEFAULT_MODEL
        ).strip()

    def _timeout(self):
        try:
            return int(
                getattr(settings, 'SONIOX_TIMEOUT_SECONDS',
                        self.DEFAULT_TIMEOUT)
            )
        except (TypeError, ValueError):
            return self.DEFAULT_TIMEOUT

    def _max_wait(self):
        try:
            return int(
                getattr(settings, 'SONIOX_MAX_WAIT_SECONDS',
                        self.DEFAULT_MAX_WAIT)
            )
        except (TypeError, ValueError):
            return self.DEFAULT_MAX_WAIT

    def is_configured(self):
        return bool(self._api_key())

    def _headers(self):
        return {
            'Authorization': f'Bearer {self._api_key()}',
            'Accept': 'application/json',
        }

    # ── Erreurs HTTP ─────────────────────────────────────────────────────

    def _message_erreur(self, response):
        """Message lisible à partir de l'enveloppe d'erreur Soniox."""
        try:
            data = response.json()
        except ValueError:
            data = {}
        if not isinstance(data, dict):
            data = {}
        morceaux = [
            data.get('error_type'),
            data.get('message') or data.get('error_message'),
        ]
        detail = ' — '.join(str(m) for m in morceaux if m)
        if not detail:
            detail = (response.text or '')[:300]
        return f"HTTP {response.status_code}: {detail}".strip()

    def _verifier(self, response):
        if response.status_code >= 400:
            raise SonioxError(self._message_erreur(response))
        return response

    # ── Appels HTTP ─────────────────────────────────────────────────────

    def _upload(self, file_path):
        mime_type = self._mime_type(file_path)
        nom = os.path.basename(file_path)
        with open(file_path, 'rb') as flux:
            response = requests.post(
                f'{self._base_url()}/v1/files',
                headers=self._headers(),
                files={'file': (nom, flux, mime_type)},
                timeout=self._timeout(),
            )
        self._verifier(response)
        data = response.json() or {}
        fichier_id = data.get('id')
        if not fichier_id:
            raise SonioxError('Soniox n\'a pas retourné de file_id après upload.')
        return fichier_id

    def _creer_transcription(self, file_id, language=None):
        payload = {
            'model': self._model(),
            'file_id': file_id,
        }
        # Sans langue imposée, Soniox détecte automatiquement (utile pour les
        # cours multilingues/bruités, comme l'ancien mode `multi`).
        if language:
            payload['language_hints'] = [language]

        response = requests.post(
            f'{self._base_url()}/v1/transcriptions',
            headers={**self._headers(), 'Content-Type': 'application/json'},
            json=payload,
            timeout=self._timeout(),
        )
        self._verifier(response)
        data = response.json() or {}
        transcription_id = data.get('id')
        if not transcription_id:
            raise SonioxError(
                'Soniox n\'a pas retourné d\'identifiant de transcription.'
            )
        return transcription_id

    def _statut(self, transcription_id):
        # Les limites de débit Soniox peuvent renvoyer 429, et une indisponibilité
        # passagère 5xx. On retente deux fois avant de faire échouer le suivi.
        derniere = None
        for tentative in range(3):
            response = requests.get(
                f'{self._base_url()}/v1/transcriptions/{transcription_id}',
                headers=self._headers(),
                timeout=min(self._timeout(), 30),
            )
            derniere = response
            if response.status_code in (429, 500, 502, 503, 504) and tentative < 2:
                time.sleep(1.5 * (tentative + 1))
                continue
            self._verifier(response)
            return response.json() or {}
        self._verifier(derniere)
        return derniere.json() or {}

    def _attendre(self, transcription_id):
        """Interroge Soniox jusqu'à un état final ou l'expiration du délai."""
        echeance = time.monotonic() + max(0, self._max_wait())
        while True:
            statut = self._statut(transcription_id)
            etat = str(statut.get('status') or '').lower()

            if etat == 'completed':
                return statut
            if etat == 'error':
                detail = ' — '.join(
                    str(v) for v in (
                        statut.get('error_type'),
                        statut.get('error_message'),
                    ) if v
                ) or 'erreur inconnue'
                raise SonioxError(f'Transcription Soniox en échec : {detail}')

            if time.monotonic() >= echeance:
                raise SonioxError(
                    'Délai d\'attente Soniox dépassé '
                    f'({self._max_wait()} s, statut={etat or "inconnu"}).'
                )
            time.sleep(self.POLL_INTERVAL)

    def _transcript(self, transcription_id):
        response = requests.get(
            f'{self._base_url()}/v1/transcriptions/{transcription_id}/transcript',
            headers=self._headers(),
            timeout=min(self._timeout(), 60),
        )
        self._verifier(response)
        return response.json() or {}

    def _supprimer(self, chemin):
        """Suppression best-effort d'une ressource distante (anti-quota)."""
        try:
            requests.delete(
                f'{self._base_url()}{chemin}',
                headers=self._headers(),
                timeout=10,
            )
        except requests.RequestException:
            pass

    # ── Conversion des tokens Soniox ────────────────────────────────────

    @staticmethod
    def _mots_depuis_tokens(tokens):
        mots = []
        for token in tokens or []:
            if not isinstance(token, dict):
                continue
            if token.get('is_audio_event'):
                continue
            texte = str(token.get('text') or '').strip()
            if not texte or texte.startswith('<'):
                continue
            try:
                debut = float(token.get('start_ms') or 0) / 1000.0
                fin = float(token.get('end_ms') or 0) / 1000.0
                confiance = float(token.get('confidence') or 0.0)
            except (TypeError, ValueError):
                continue
            mots.append({
                'word': texte,
                'punctuated_word': texte,
                'start': debut,
                'end': fin,
                'confidence': max(0.0, min(1.0, confiance)),
            })
        return mots

    @staticmethod
    def _couverture_mots(mots, duree):
        try:
            fin = float(mots[-1].get('end') or 0.0) if mots else 0.0
            if not duree:
                return fin, 0.0
            return fin, max(0.0, min(100.0, fin / duree * 100))
        except Exception:
            return 0.0, 0.0

    @staticmethod
    def _duree_locale(file_path):
        """Durée du fichier via mutagen, sans appel réseau."""
        try:
            from mutagen import File as MutagenFile
            info = MutagenFile(file_path)
            if info and info.info and info.info.length:
                return float(info.info.length)
        except Exception:
            pass
        return 0.0

    def _mime_type(self, file_path):
        ext = os.path.splitext(file_path)[1].lower()
        types = {
            '.mp3': 'audio/mpeg', '.wav': 'audio/wav', '.m4a': 'audio/mp4',
            '.mp4': 'audio/mp4', '.ogg': 'audio/ogg', '.oga': 'audio/ogg',
            '.opus': 'audio/opus', '.webm': 'audio/webm', '.flac': 'audio/flac',
            '.amr': 'audio/amr', '.3gp': 'audio/3gpp', '.3gpp': 'audio/3gpp',
            '.aac': 'audio/aac', '.aiff': 'audio/aiff', '.aif': 'audio/aiff',
            '.wma': 'audio/x-ms-wma', '.caf': 'audio/x-caf',
            '.m4b': 'audio/mp4', '.mpga': 'audio/mpeg',
            '.amr-wb': 'audio/amr-wb', '.awb': 'audio/amr-wb',
            '.gsm': 'audio/gsm',
        }
        if ext in types:
            return types[ext]
        devine, _ = mimetypes.guess_type(file_path)
        if devine and devine.startswith('audio/'):
            return devine
        return 'audio/wav'

    @staticmethod
    def _extension_depuis_mime(mime_type):
        return {
            'audio/mpeg': '.mp3', 'audio/wav': '.wav', 'audio/mp4': '.m4a',
            'audio/ogg': '.ogg', 'audio/opus': '.opus', 'audio/webm': '.webm',
            'audio/flac': '.flac', 'audio/amr': '.amr', 'audio/aac': '.aac',
            'audio/aiff': '.aiff', 'audio/x-caf': '.caf',
        }.get((mime_type or '').lower(), '.wav')

    # ── API publique ────────────────────────────────────────────────────

    def transcribe_file(self, file_path, language=None):
        """Transcrit un fichier audio et retourne le même format que l'ancien
        service : ``success``, ``transcript``, ``confidence``, ``words``,
        ``duration``, ``covered_until``, ``coverage`` ou ``error``.
        """
        if not self.is_configured():
            return {
                'success': False,
                'error': 'Service Soniox non configuré (SONIOX_API_KEY manquante)',
            }
        if not os.path.exists(file_path):
            return {'success': False, 'error': f'Fichier non trouvé: {file_path}'}

        file_id = None
        transcription_id = None
        try:
            logger.info(f'🎤 Transcription Soniox: {file_path}')
            duree_locale = self._duree_locale(file_path)
            file_id = self._upload(file_path)
            transcription_id = self._creer_transcription(file_id, language)
            statut = self._attendre(transcription_id)
            transcript_data = self._transcript(transcription_id)

            tokens = transcript_data.get('tokens') or []
            mots = self._mots_depuis_tokens(tokens)
            texte = str(transcript_data.get('text') or '').strip()
            if not texte:
                texte = ' '.join(m['punctuated_word'] for m in mots)

            duree = 0.0
            duree_ms = statut.get('audio_duration_ms')
            try:
                duree = float(duree_ms) / 1000.0 if duree_ms else 0.0
            except (TypeError, ValueError):
                duree = 0.0
            if duree <= 0:
                duree = duree_locale
            if duree <= 0 and mots:
                duree = float(mots[-1].get('end') or 0.0)

            confiances = [m['confidence'] for m in mots if m['confidence'] > 0]
            confidence = (
                sum(confiances) / len(confiances) if confiances else 0.0
            )
            covered_until, coverage = self._couverture_mots(mots, duree)

            logger.info(
                f'✅ Transcription Soniox réussie: {len(texte)} caractères, '
                f'{len(mots)} tokens, couverture {coverage:.1f}% '
                f'({covered_until:.1f}s / {duree:.1f}s)'
            )
            if coverage and coverage < self.SEUIL_COUVERTURE:
                logger.warning(
                    f'⚠️ TRANSCRIPTION INCOMPLÈTE (Soniox) pour {file_path} : '
                    f'{coverage:.1f}% de l\'audio couvert.'
                )

            return {
                'success': True,
                'transcript': texte,
                'confidence': confidence,
                'words': mots,
                'duration': duree,
                'covered_until': covered_until,
                'coverage': coverage,
                'raw_response': transcript_data,
            }
        except requests.Timeout:
            return {
                'success': False,
                'error': (
                    'Timeout Soniox : le fournisseur n\'a pas répondu dans '
                    f'{self._timeout()} s.'
                ),
            }
        except SonioxError as exc:
            logger.error(f'❌ Soniox: {exc}')
            return {'success': False, 'error': str(exc)}
        except Exception as exc:
            logger.error(f'❌ Erreur transcription Soniox: {exc}')
            return {'success': False, 'error': str(exc)}
        finally:
            # Après récupération du transcript, libère le stockage Soniox.
            # Best-effort : une suppression ratée ne doit pas invalider le
            # résultat déjà obtenu.
            if transcription_id:
                self._supprimer(f'/v1/transcriptions/{transcription_id}')
            if file_id:
                self._supprimer(f'/v1/files/{file_id}')

    def transcribe_bytes(self, audio_bytes, mime_type='audio/wav', language=None):
        """Variante pour les octets en mémoire : écrit un fichier temporaire."""
        suffixe = self._extension_depuis_mime(mime_type)
        fichier = tempfile.NamedTemporaryFile(suffix=suffixe, delete=False)
        try:
            fichier.write(audio_bytes or b'')
            fichier.close()
            return self.transcribe_file(fichier.name, language=language)
        finally:
            try:
                os.unlink(fichier.name)
            except OSError:
                pass


soniox_service = SonioxService()
