"""Tests — Tâche 79 : watchdog de transcription adapté à la durée audio.

Exécution :

    python manage.py test courses.tests_audio_expiration \
        --settings=resume_backend.settings_test

Un cours de 90 minutes peut légitimement rester en `processing` plus de dix
minutes : il ne doit plus être marqué « échoué » par le watchdog de la file.
"""

from datetime import timedelta

from django.test import TestCase
from django.utils import timezone

from .models import Course, Session
from .views import _expirer_transcriptions_bloquees


class AudioExpirationTest(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.course = Course.objects.create(
            nom='Cours watchdog', filiere='Filière', university='Université',
        )

    def _creer_session(
        self, *, duree, statut='processing', inactif_minutes=15,
    ):
        session = Session.objects.create(
            course=self.course,
            date=timezone.now(),
            audio_duration=duree,
            processing_status=statut,
        )
        Session.objects.filter(pk=session.pk).update(
            updated_at=timezone.now() - timedelta(minutes=inactif_minutes),
        )
        session.refresh_from_db()
        return session

    def _expirer(self):
        return _expirer_transcriptions_bloquees(Session.objects.all())

    def test_audio_court_inactif_depuis_15_min_est_expire(self):
        session = self._creer_session(duree=60, inactif_minutes=15)

        self.assertEqual(self._expirer(), 1)
        session.refresh_from_db()
        self.assertEqual(session.processing_status, 'failed')
        self.assertIn('aucune progression', session.error_message)

    def test_audio_long_toujours_dans_le_delai_adapte(self):
        # 90 min d'audio : marge = 10 + 90 = 100 min. 15 min d'inactivité
        # n'est donc PAS un blocage.
        session = self._creer_session(duree=5400, inactif_minutes=15)

        self.assertEqual(self._expirer(), 0)
        session.refresh_from_db()
        self.assertEqual(session.processing_status, 'processing')

    def test_audio_long_au_dela_du_delai_adapte_est_expire(self):
        # 90 min d'audio, inactif 110 min > 100 min accordées.
        session = self._creer_session(duree=5400, inactif_minutes=110)

        self.assertEqual(self._expirer(), 1)
        session.refresh_from_db()
        self.assertEqual(session.processing_status, 'failed')

    def test_audio_recent_non_expire(self):
        session = self._creer_session(duree=60, inactif_minutes=5)

        self.assertEqual(self._expirer(), 0)
        session.refresh_from_db()
        self.assertEqual(session.processing_status, 'processing')

    def test_statut_final_ignore(self):
        self._creer_session(
            duree=60, statut='summarized', inactif_minutes=120,
        )

        self.assertEqual(self._expirer(), 0)
