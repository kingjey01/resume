"""Étape 4 E2EE : résultat IA éphémère et purge des textes en clair."""
import base64
import json
from datetime import timedelta

from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, Summary, Transcription
from e2ee.core import (
    dechiffrer_job, generer_paire_x25519, service_public_key_b64,
    verifier_signature_job,
)
from users.e2ee_jobs import creer_job, finaliser_job
from users.models import EphemeralJob, UserProfile


TEST_CACHES = {
    'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'},
    'fallback': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'},
    'catalog': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache'},
}


@override_settings(E2EE_ENABLED=True, CACHES=TEST_CACHES)
class EphemeralJobTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='job1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000070',
        )
        self.course = Course.objects.create(
            nom='Cours perso', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(),
            summary_title='Cours 1', summary_price=0, audio_duration=1,
            audio_file=SimpleUploadedFile('a.mp3', b'audio'),
        )
        self.transcription = Transcription.objects.create(
            session=self.session, texte_transcription='Transcription secrète',
            status='completed',
        )
        self.summary = Summary.objects.create(
            titre='Résumé 1', texte_resume='Résumé très confidentiel',
            course=self.course, author_type='ai', author_user=self.user,
            scope='personal', is_validated=True,
        )
        self.priv, self.pub = generer_paire_x25519()
        self.pub_b64 = base64.b64encode(self.pub).decode()
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def _job(self):
        job, erreur = creer_job(self.user, self.session, self.pub_b64)
        self.assertIsNone(erreur)
        return job

    def test_cle_publique_invalide_refusee(self):
        job, erreur = creer_job(self.user, self.session, 'pas-une-cle')
        self.assertIsNone(job)
        self.assertIn('invalide', erreur)
        job, erreur = creer_job(
            self.user, self.session, base64.b64encode(b'trop court').decode())
        self.assertIsNone(job)

    def test_finalisation_chiffre_et_purge(self):
        job = self._job()
        finaliser_job(job, self.session, self.transcription, self.summary)
        job.refresh_from_db()
        self.assertEqual(job.status, 'completed')
        self.assertTrue(job.ciphertext)

        resultat = {
            'server_public_key': job.server_public_key,
            'nonce': job.nonce,
            'ciphertext': job.ciphertext,
        }
        clair = dechiffrer_job(resultat, self.priv, str(job.job_id))
        payload = json.loads(clair)
        self.assertEqual(payload['transcription'], 'Transcription secrète')
        self.assertEqual(payload['summary_text'], 'Résumé très confidentiel')

        self.transcription.refresh_from_db()
        self.assertEqual(self.transcription.texte_transcription, '')
        self.summary.refresh_from_db()
        self.assertEqual(self.summary.texte_resume, '')
        self.session.refresh_from_db()
        self.assertFalse(bool(self.session.audio_file))
        self.assertIsNotNone(self.session.audio_purged_at)

    def test_signature_du_service_verifiable(self):
        job = self._job()
        finaliser_job(job, self.session, self.transcription, self.summary)
        job.refresh_from_db()
        resultat = {
            'server_public_key': job.server_public_key,
            'nonce': job.nonce,
            'ciphertext': job.ciphertext,
            'signature': job.signature,
        }
        verifier_signature_job(
            str(job.job_id), resultat, service_public_key_b64())
        altere = dict(resultat, ciphertext=resultat['ciphertext'][:-4] + 'AAAA')
        with self.assertRaises(Exception):
            verifier_signature_job(
                str(job.job_id), altere, service_public_key_b64())

    def test_aucun_texte_clair_dans_le_job(self):
        job = self._job()
        finaliser_job(job, self.session, self.transcription, self.summary)
        job.refresh_from_db()
        self.assertNotIn('confidentiel', job.ciphertext.lower())
        self.assertNotIn('transcription secrète', job.ciphertext.lower())

    def test_recuperation_unique_et_dechiffrement(self):
        job = self._job()
        finaliser_job(job, self.session, self.transcription, self.summary)

        url = f'/api/auth/e2ee/jobs/{job.job_id}/'
        response = self.client.get(url)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['status'], 'completed')
        payload = json.loads(dechiffrer_job(
            response.data, self.priv, str(job.job_id)))
        self.assertEqual(payload['summary_title'], 'Résumé 1')

        second = self.client.get(url)
        self.assertEqual(second.status_code, 410)

    def test_job_en_attente(self):
        job = self._job()
        response = self.client.get(f'/api/auth/e2ee/jobs/{job.job_id}/')
        self.assertEqual(response.status_code, 202)

    def test_job_expire(self):
        job = self._job()
        job.expires_at = timezone.now() - timedelta(minutes=1)
        job.save(update_fields=['expires_at'])
        response = self.client.get(f'/api/auth/e2ee/jobs/{job.job_id}/')
        self.assertEqual(response.status_code, 410)

    def test_job_echoue(self):
        job = self._job()
        job.status = 'failed'
        job.error = 'Erreur DeepSeek'
        job.save(update_fields=['status', 'error'])
        response = self.client.get(f'/api/auth/e2ee/jobs/{job.job_id}/')
        self.assertEqual(response.status_code, 400)
        self.assertIn('DeepSeek', response.data['error'])

    def test_isolation_entre_utilisateurs(self):
        job = self._job()
        finaliser_job(job, self.session, self.transcription, self.summary)
        autre = User.objects.create_user(username='job2', password='x')
        UserProfile.objects.create(
            user=autre, groupe='ETUDIANT', phone='+243900000071',
        )
        client2 = APIClient()
        client2.force_authenticate(user=autre)
        response = client2.get(f'/api/auth/e2ee/jobs/{job.job_id}/')
        self.assertEqual(response.status_code, 404)

    def test_worker_traite_le_job_et_purge_les_textes(self):
        from unittest.mock import patch
        from courses.audio_processing import audio_processor
        from courses.tasks import process_audio_session_task

        job = self._job()
        with patch.object(
                audio_processor, '_step1_transcribe_audio',
                return_value=self.transcription), patch.object(
                audio_processor, '_step2_generate_summary',
                return_value={'summary': self.summary}):
            resultat = process_audio_session_task.apply(
                args=[self.session.id, self.user.id, str(job.job_id)]
            ).get()

        self.assertTrue(resultat['success'])
        job.refresh_from_db()
        self.assertEqual(job.status, 'completed')
        self.transcription.refresh_from_db()
        self.summary.refresh_from_db()
        self.assertEqual(self.transcription.texte_transcription, '')
        self.assertEqual(self.summary.texte_resume, '')


    def test_notification_personnelle_sans_titre(self):
        from unittest.mock import patch
        from notifications.models import AppNotification
        from notifications.tasks import (
            notify_summary_available, notify_summary_created,
        )
        with patch('notifications.tasks.send_fcm_notification.apply_async'):
            resultat = notify_summary_created.apply(
                args=[self.summary.id, self.user.id]).get()
        notif = AppNotification.objects.get(id=resultat['notification_id'])
        self.assertNotIn(self.summary.titre, notif.body)

        AppNotification.objects.all().delete()
        with patch('notifications.tasks.send_fcm_notification.apply_async'):
            resultat = notify_summary_available.apply(
                args=[self.summary.id, self.user.id]).get()
        notif = AppNotification.objects.get(id=resultat['notification_id'])
        self.assertNotIn(self.summary.titre, notif.body)
        self.assertIn('personnel', notif.body.lower())

    def test_mauvais_job_id_pour_dechiffrer(self):
        job = self._job()
        finaliser_job(job, self.session, self.transcription, self.summary)
        resultat = {
            'server_public_key': job.server_public_key,
            'nonce': job.nonce,
            'ciphertext': job.ciphertext,
        }
        with self.assertRaises(Exception):
            dechiffrer_job(resultat, self.priv, 'autre-job')


@override_settings(E2EE_ENABLED=True, CACHES=TEST_CACHES)
class ProcessEphemeralKeyTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='jobproc', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000072',
        )
        self.personal = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.shared = Course.objects.create(
            nom='Partagé', filiere='', university='', scope='shared',
        )
        from payments.trials import attribuer_essai
        attribuer_essai(self.user)
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)
        _, self.pub = generer_paire_x25519()
        self.pub_b64 = base64.b64encode(self.pub).decode()

    def _session(self, course):
        return Session.objects.create(
            course=course, date=timezone.now(), summary_title='T',
            audio_file=SimpleUploadedFile('a.mp3', b'audio'),
        )

    def test_cle_ephemere_cree_un_job_personnel(self):
        from unittest.mock import patch
        session = self._session(self.personal)
        with patch('courses.tasks.process_audio_session_task.delay') as delay:
            with self.captureOnCommitCallbacks(execute=True):
                response = self.client.post(
                    f'/api/courses/sessions/{session.id}/process-audio/',
                    {'ephemeral_public_key': self.pub_b64}, format='json')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertIn('e2ee_job_id', response.data)
        self.assertTrue(EphemeralJob.objects.filter(
            user=self.user, session_id=session.id).exists())
        delay.assert_called_once()
        args = delay.call_args.args
        self.assertEqual(args[0], session.id)
        self.assertEqual(args[1], self.user.id)
        self.assertEqual(str(args[2]), response.data['e2ee_job_id'])

    def test_cle_ephemere_obligatoire_sur_cours_personnel(self):
        session = self._session(self.personal)
        response = self.client.post(
            f'/api/courses/sessions/{session.id}/process-audio/',
            {}, format='json')
        self.assertEqual(response.status_code, 400)
        self.assertIn('éphémère', response.data['error'])

    def test_cle_ephemere_refusee_sur_cours_partage(self):
        session = self._session(self.shared)
        response = self.client.post(
            f'/api/courses/sessions/{session.id}/process-audio/',
            {'ephemeral_public_key': self.pub_b64}, format='json')
        self.assertEqual(response.status_code, 400)
