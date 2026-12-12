"""Étape 4 E2EE : résultat IA éphémère et purge des textes en clair."""
import base64
import json
from datetime import timedelta

from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.models import Course, Session, Summary, Transcription
from e2ee.core import dechiffrer_job, generer_paire_x25519
from users.e2ee_jobs import creer_job, finaliser_job
from users.models import EphemeralJob, UserProfile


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
            summary_title='Cours 1', summary_price=0,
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

    def test_cle_ephemere_refusee_sur_cours_partage(self):
        session = self._session(self.shared)
        response = self.client.post(
            f'/api/courses/sessions/{session.id}/process-audio/',
            {'ephemeral_public_key': self.pub_b64}, format='json')
        self.assertEqual(response.status_code, 400)
