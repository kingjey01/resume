"""Espace personnel et synchronisation hors-ligne (Prompt 3)."""
import uuid
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from courses.models import Course, Summary
from users.models import UserProfile


def ids_reponse(response):
    data = response.json()
    if isinstance(data, dict):
        data = data.get('results', [])
    return [item['id'] for item in data]


class PersonalSpaceTests(TestCase):
    def setUp(self):
        self.u1 = User.objects.create_user(username='p1', password='x')
        self.p1 = UserProfile.objects.create(
            user=self.u1, groupe='ETUDIANT', phone='+243900000010',
        )
        self.u2 = User.objects.create_user(username='p2', password='x')
        self.p2 = UserProfile.objects.create(
            user=self.u2, groupe='ETUDIANT', phone='+243900000011',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.u1)

    def test_etudiant_cree_un_cours_personnel_sans_cohorte(self):
        response = self.client.post('/api/courses/course-list/', {
            'nom': 'Droit civil',
            'description': 'Semestre 1',
        }, format='json')
        self.assertEqual(response.status_code, 201, response.data)
        course = Course.objects.get(id=response.data['id'])
        self.assertEqual(course.scope, 'personal')
        self.assertEqual(course.owner, self.u1)

    def test_doublon_normalise_refuse(self):
        self.client.post('/api/courses/course-list/',
                         {'nom': 'Droit civil'}, format='json')
        response = self.client.post('/api/courses/course-list/', {
            'nom': '  DROIT   CIVIL  ',
        }, format='json')
        self.assertEqual(response.status_code, 400)
        self.assertIn('nom', response.data)

    def test_doublon_avec_accents_refuse(self):
        self.client.post('/api/courses/course-list/',
                         {'nom': 'Économie générale'}, format='json')
        response = self.client.post('/api/courses/course-list/', {
            'nom': 'economie generale',
        }, format='json')
        self.assertEqual(response.status_code, 400)

    def test_check_duplicate(self):
        self.client.post('/api/courses/course-list/',
                         {'nom': 'Mathématiques'}, format='json')
        response = self.client.get(
            '/api/courses/courses/check-duplicate/',
            {'nom': 'mathematiques'},
        )
        self.assertEqual(response.status_code, 200)
        self.assertIsNotNone(response.json()['duplicate'])

    def test_isolation_entre_utilisateurs(self):
        cree = self.client.post('/api/courses/course-list/',
                                {'nom': 'Physique'}, format='json')
        course_id = cree.data['id']

        self.client.force_authenticate(user=self.u2)
        listing = self.client.get('/api/courses/course-list/')
        ids = ids_reponse(listing)
        self.assertNotIn(course_id, ids)

        detail = self.client.get(f'/api/courses/courses/{course_id}/')
        self.assertIn(detail.status_code, (403, 404))

    def test_resume_personnel_visible_par_son_proprietaire(self):
        course = Course.objects.create(
            nom='Biologie', filiere='', university='',
            owner=self.u1, scope='personal',
        )
        summary = Summary.objects.create(
            titre='Cours 1', texte_resume='Contenu personnel',
            course=course, author_type='ai', author_user=self.u1,
            scope='personal', is_validated=True, prix=Decimal('0'),
        )
        response = self.client.get('/api/courses/summaries/')
        ids = ids_reponse(response)
        self.assertIn(summary.id, ids)

        self.client.force_authenticate(user=self.u2)
        response = self.client.get('/api/courses/summaries/')
        ids = ids_reponse(response)
        self.assertNotIn(summary.id, ids)
        detail = self.client.get(f'/api/courses/summaries/{summary.id}/')
        self.assertIn(detail.status_code, (403, 404))


    def test_recherche_serveur_ne_voit_pas_le_personnel(self):
        course = Course.objects.create(
            nom='Perso recherche', filiere='', university='',
            owner=self.u1, scope='personal',
        )
        summary = Summary.objects.create(
            titre='Secret personnel', texte_resume='mot-cle-unique',
            course=course, author_type='ai', author_user=self.u1,
            scope='personal', is_validated=True, prix=Decimal('0'),
        )
        sans_filtre = self.client.get('/api/courses/summaries/')
        self.assertIn(summary.id, ids_reponse(sans_filtre))
        avec_recherche = self.client.get(
            '/api/courses/summaries/', {'search': 'mot-cle-unique'})
        self.assertNotIn(summary.id, ids_reponse(avec_recherche))


class SyncTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='s1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000020',
        )
        self.client = APIClient()
        self.client.force_authenticate(user=self.user)

    def _op(self, key, action, payload, client_id=None, updated=None):
        op = {
            'idempotence_key': key,
            'entity': 'course',
            'action': action,
            'client_id': client_id or str(uuid.uuid4()),
            'payload': payload,
        }
        if updated:
            op['client_updated_at'] = updated
        return op

    def test_push_create_idempotent(self):
        key = str(uuid.uuid4())
        client_id = str(uuid.uuid4())
        op = self._op(key, 'create', {'nom': 'Algèbre'}, client_id)

        first = self.client.post('/api/courses/sync/push/',
                                 {'operations': [op]}, format='json')
        self.assertEqual(first.status_code, 200)
        self.assertEqual(first.json()['results'][0]['status'], 'applied')
        self.assertEqual(Course.objects.filter(owner=self.user).count(), 1)

        second = self.client.post('/api/courses/sync/push/',
                                  {'operations': [op]}, format='json')
        self.assertEqual(second.json()['results'][0]['status'], 'applied')
        self.assertEqual(Course.objects.filter(owner=self.user).count(), 1)

    def test_pull_et_suppression(self):
        client_id = str(uuid.uuid4())
        self.client.post('/api/courses/sync/push/', {'operations': [
            self._op(str(uuid.uuid4()), 'create', {'nom': 'Chimie'}, client_id)
        ]}, format='json')

        pull = self.client.get('/api/courses/sync/pull/')
        self.assertEqual(pull.status_code, 200)
        self.assertEqual(len(pull.json()['courses']), 1)
        server_id = pull.json()['courses'][0]['id']

        delete = self.client.post('/api/courses/sync/push/', {'operations': [
            {
                'idempotence_key': str(uuid.uuid4()),
                'entity': 'course',
                'action': 'delete',
                'client_id': client_id,
                'payload': {},
            }
        ]}, format='json')
        self.assertEqual(delete.json()['results'][0]['status'], 'applied')
        self.assertFalse(Course.objects.filter(id=server_id).exists())

        pull2 = self.client.get('/api/courses/sync/pull/')
        self.assertIn(server_id, pull2.json()['deleted_course_ids'])

    def test_conflit_si_serveur_plus_recent(self):
        client_id = str(uuid.uuid4())
        create = self.client.post('/api/courses/sync/push/', {'operations': [
            self._op(str(uuid.uuid4()), 'create', {'nom': 'Histoire'}, client_id)
        ]}, format='json')
        self.assertEqual(create.json()['results'][0]['status'], 'applied')

        update = self.client.post('/api/courses/sync/push/', {'operations': [
            self._op(
                str(uuid.uuid4()), 'update', {'nom': 'Histoire ancienne'},
                client_id, updated='2000-01-01T00:00:00Z',
            )
        ]}, format='json')
        self.assertEqual(update.json()['results'][0]['status'], 'conflict')
        self.assertIn('course', update.json()['results'][0])


class PersonalAudioPurgeTests(TestCase):
    def setUp(self):
        import tempfile
        from django.test import override_settings
        self.media = tempfile.mkdtemp()
        self.override = override_settings(MEDIA_ROOT=self.media)
        self.override.enable()
        self.addCleanup(self.override.disable)

        self.user = User.objects.create_user(username='purge1', password='x')
        UserProfile.objects.create(
            user=self.user, groupe='ETUDIANT', phone='+243900000040',
        )
        self.personal = Course.objects.create(
            nom='Perso', filiere='', university='',
            owner=self.user, scope='personal',
        )
        self.shared = Course.objects.create(
            nom='Partagé', filiere='', university='', scope='shared',
        )

    def _session(self, course):
        from django.core.files.uploadedfile import SimpleUploadedFile
        from django.utils import timezone
        from courses.models import Session
        return Session.objects.create(
            course=course, date=timezone.now(),
            audio_file=SimpleUploadedFile('cours.mp3', b'audio', content_type='audio/mpeg'),
        )

    def test_audio_personnel_supprime_apres_traitement(self):
        from courses.personal import purger_audio_personnel
        session = self._session(self.personal)
        self.assertTrue(bool(session.audio_file))
        self.assertTrue(purger_audio_personnel(session))
        session.refresh_from_db()
        self.assertFalse(bool(session.audio_file))
        self.assertIsNotNone(session.audio_purged_at)

    def test_audio_partage_conserve(self):
        from courses.personal import purger_audio_personnel
        session = self._session(self.shared)
        self.assertFalse(purger_audio_personnel(session))
        session.refresh_from_db()
        self.assertTrue(bool(session.audio_file))
