"""Archivage local : purge des contenus personnels après confirmation."""
from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from django.utils import timezone
from payments.trials import attribuer_essai
from rest_framework.test import APIClient

from courses.models import (
    Course, Exercise, Session, Summary, SummaryGenerationUsage, Transcription,
    UserPersonalizedExercise, UserPersonalizedQuestion,
)
from users.models import UserProfile


class ConfirmLocalArchiveTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='arch1', password='x')
        UserProfile.objects.create(user=self.user, groupe='ETUDIANT')
        self.course = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal')
        self.session = Session.objects.create(
            course=self.course, date=timezone.now(), uploaded_by=self.user,
            processing_status='summarized',
            audio_file=SimpleUploadedFile('a.mp3', b'x', content_type='audio/mpeg'))
        Transcription.objects.create(
            session=self.session, texte_transcription='secret',
            langue='fr', duree_audio=10, confidence=0.9, status='completed')
        self.summary = Summary.objects.create(
            course=self.course, session=self.session, titre='Résumé',
            texte_resume='contenu', author_type='ai', scope='personal',
            author_user=self.user)
        Exercise.objects.create(
            summary=self.summary, created_by=self.user, titre='QCM',
            status='completed')
        self.usage = SummaryGenerationUsage.objects.create(
            user=self.user, session=self.session, source='admin',
            status='completed')
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def test_archive_local_purge_contenus_et_garde_usage(self):
        response = self.client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(Session.objects.filter(id=self.session.id).exists())
        self.assertFalse(Course.objects.filter(id=self.course.id).exists())
        self.assertFalse(Summary.objects.filter(id=self.summary.id).exists())
        self.assertFalse(Transcription.objects.filter(session_id=self.session.id).exists())
        self.assertFalse(Exercise.objects.filter(summary_id=self.summary.id).exists())
        self.assertTrue(SummaryGenerationUsage.objects.filter(
            id=self.usage.id, session__isnull=True).exists())
        # Idempotent : deuxième confirmation = succès, rien de recréé/supprimé.
        again = self.client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(again.status_code, 200)
        self.assertTrue(again.data['success'])

    def test_autre_utilisateur_refuse(self):
        other = User.objects.create_user(username='arch2', password='x')
        UserProfile.objects.create(user=other, groupe='ETUDIANT')
        client = APIClient()
        client.force_authenticate(user=other)
        response = client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(response.status_code, 404)
        # Confirmation par le propriétaire, puis tentative de l'autre compte :
        # la trace d'archivage reste privée au propriétaire.
        self.client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        response2 = client.post(
            f'/api/courses/sessions/{self.session.id}/confirm-local/')
        self.assertEqual(response2.status_code, 404)


    def test_export_qcm_local_contient_les_reponses(self):
        exercice = UserPersonalizedExercise.objects.create(
            user=self.user, summary=self.summary, difficulty='medium',
            seed=1, status='completed', generated_by_ai=True)
        UserPersonalizedQuestion.objects.create(
            personalized_exercise=exercice, question_text='Q1',
            options={'A': 'a', 'B': 'b'}, correct_answer='B',
            explanation='explication', order=0)
        response = self.client.get(
            f'/api/courses/personalized-exercises/{exercice.id}/local-export/')
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data['questions'][0]['correct_answer'], 'B')
        self.assertIn('explanation', response.data['questions'][0])


    def test_upload_cours_local_cree_un_cours_temporaire(self):
        attribuer_essai(self.user)
        import uuid
        cid = str(uuid.uuid4())
        response = self.client.post(
            '/api/courses/sessions/upload-audio/',
            {
                'local_course_client_id': cid,
                'local_course_nom': 'Mon cours local',
                'course_id': '999999',
                'summary_title': 'Résumé local',
                'summary_price': '0',
                'audio_file': SimpleUploadedFile(
                    'local.mp3', b'audio', content_type='audio/mpeg'),
            }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        cours_test = Course.objects.get(client_id=cid)
        self.assertEqual(response.data['session']['course_id'], cours_test.id)
        self.assertEqual(
            str(response.data['session']['course_client_id']), str(cid))
        cours = Course.objects.get(client_id=cid)
        self.assertEqual(cours.scope, 'personal')
        self.assertEqual(cours.owner, self.user)
        self.assertEqual(Session.objects.filter(course=cours, uploaded_by=self.user).count(), 1)


    def test_upload_cours_local_dont_client_id_appartient_a_un_autre(self):
        import uuid
        cid = uuid.uuid4()
        autre = User.objects.create_user(username='autre_local', password='x')
        UserProfile.objects.create(user=autre, groupe='ETUDIANT')
        Course.objects.create(
            nom='Cours autre', filiere='', university='',
            owner=autre, scope='personal', client_id=cid)
        attribuer_essai(self.user)
        response = self.client.post(
            '/api/courses/sessions/upload-audio/',
            {
                'local_course_client_id': str(cid),
                'local_course_nom': 'Mon cours local',
                'summary_title': 'Résumé local',
                'summary_price': '0',
                'audio_file': SimpleUploadedFile(
                    'local.mp3', b'audio', content_type='audio/mpeg'),
            }, format='multipart')
        self.assertEqual(response.status_code, 201, response.data)
        session = Session.objects.filter(uploaded_by=self.user).order_by('-id').first()
        self.assertEqual(session.course.owner, self.user)
        self.assertNotEqual(session.course.client_id, cid)


    def test_proprietaire_sans_cohorte_accede_a_son_resume_et_session(self):
        r1 = self.client.get(f'/api/summaries/{self.summary.id}/')
        self.assertEqual(r1.status_code, 200, r1.data)
        r2 = self.client.get(f'/api/courses/sessions/{self.session.id}/')
        self.assertEqual(r2.status_code, 200, r2.data)
        autres = self.client.get('/api/courses/courses/personal/ownership/')
        self.assertEqual(autres.status_code, 200, autres.data)
        self.assertIn(self.course.id, autres.data['ids'])

    def test_autre_compte_ne_voit_ni_resume_ni_session_personnels(self):
        autre = User.objects.create_user(username='intrus', password='x')
        UserProfile.objects.create(user=autre, groupe='ETUDIANT')
        c = APIClient(); c.force_authenticate(user=autre)
        self.assertIn(c.get(f'/api/summaries/{self.summary.id}/').status_code,
                      (403, 404))
        self.assertIn(c.get(f'/api/courses/sessions/{self.session.id}/').status_code,
                      (403, 404))
        self.assertNotIn(self.course.id,
                         c.get('/api/courses/courses/personal/ownership/').data['ids'])


    def test_liste_des_cours_inclut_le_cours_personnel_sans_cohorte(self):
        r = self.client.get('/api/course-list/')
        self.assertEqual(r.status_code, 200, r.data)
        data = r.data['results'] if isinstance(r.data, dict) and 'results' in r.data else r.data
        ids = [c['id'] for c in data]
        self.assertIn(self.course.id, ids)


    def test_paquet_local_complet_et_isole(self):
        r = self.client.get(
            f'/api/courses/sessions/{self.session.id}/local-package/')
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data['session']['id'], self.session.id)
        self.assertEqual(r.data['session']['course_id'], self.course.id)
        self.assertEqual(r.data['session']['course_client_id'], self.course.client_id)
        self.assertIn('audio_url', r.data)
        self.assertTrue(r.data['audio_url'])
        self.assertEqual(
            r.data['transcription']['texte_transcription'], 'secret')
        self.assertEqual(r.data['summary']['id'], self.summary.id)
        self.assertIn('contenu', r.data['summary']['texte_resume'])
        autre = User.objects.create_user(username='intrus_pkg', password='x')
        UserProfile.objects.create(user=autre, groupe='ETUDIANT')
        c = APIClient(); c.force_authenticate(user=autre)
        self.assertIn(c.get(
            f'/api/courses/sessions/{self.session.id}/local-package/').status_code,
            (403, 404))

    def test_echec_celery_marque_session_en_echec(self):
        from types import SimpleNamespace
        from courses.signals import on_celery_task_failure
        self.session.processing_status = 'transcribed'
        self.session.save(update_fields=['processing_status'])
        on_celery_task_failure(
            sender=SimpleNamespace(name='courses.tasks.process_audio_session_task'),
            exception=TypeError('mauvais arguments'),
            args=(self.session.id,), kwargs={})
        self.session.refresh_from_db()
        self.assertEqual(self.session.processing_status, 'failed')
        self.assertIn('Erreur interne', self.session.error_message)

    def test_filtre_cours_inexistant_renvoie_liste_vide(self):
        r = self.client.get('/api/summaries/?course=99999999')
        self.assertEqual(r.status_code, 200, r.data)

    def test_filtre_cours_non_numerique_refuse(self):
        r = self.client.get('/api/summaries/?course=local-abc')
        self.assertEqual(r.status_code, 400)

    def test_resumes_achetes_incluent_personnels_du_compte_uniquement(self):
        self.summary.is_validated = False
        self.summary.save(update_fields=['is_validated'])
        r = self.client.get('/api/summaries/achetes/')
        self.assertEqual(r.status_code, 200)
        data = r.json()
        items = data if isinstance(data, list) else data.get('results', [])
        ids = [x['id'] for x in items]
        self.assertIn(self.summary.id, ids)
        # Un autre compte ne voit pas le résumé personnel.
        autre = User.objects.create_user(username='autre_ach', password='x')
        UserProfile.objects.create(user=autre, groupe='ETUDIANT')
        c = APIClient(); c.force_authenticate(user=autre)
        r2 = c.get('/api/summaries/achetes/')
        self.assertEqual(r2.status_code, 200)
        data2 = r2.json()
        items2 = data2 if isinstance(data2, list) else data2.get('results', [])
        self.assertNotIn(self.summary.id, [x['id'] for x in items2])
