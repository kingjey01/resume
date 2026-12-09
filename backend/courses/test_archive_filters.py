"""Non-régression : un cours archivé (année clôturée) ne fuit par aucun
endpoint secondaire — catalogue, détail direct, achats, QCM, historique,
notifications — tant que la purge n'a pas été autorisée."""
from datetime import date, timedelta
from decimal import Decimal

from django.contrib.auth.models import User
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from courses.academic_years import close_academic_year
from courses.models import (
    AcademicYear, Course, Exercise, ExerciseAttempt, Filiere,
    Promotion, Session, Summary, Universite, UserPersonalizedAttempt,
    UserPersonalizedExercise,
)
from notifications.models import AppNotification, UserNotification
from payments.models import Abonnement, Purchase, Service
from users.models import UserProfile


class ArchivedContentVisibilityTests(TestCase):
    def setUp(self):
        self.universite = Universite.objects.create(nom='Uni Test')
        self.promotion = Promotion.objects.create(nom='L1')
        self.filiere = Filiere.objects.create(nom='Informatique')
        self.filiere.promotions.add(self.promotion)
        self.universite.filieres.add(self.filiere)

        self.year = AcademicYear.objects.create(
            universite=self.universite, label='2025-2026',
            start_date=date(2025, 9, 1), end_date=date(2026, 7, 31),
        )

        self.old_course = Course.objects.create(
            nom='Ancien cours', filiere='Informatique', university='Uni Test',
            academic_year=self.year,
        )
        self.new_course = Course.objects.create(
            nom='Nouveau cours', filiere='Informatique', university='Uni Test',
        )
        for course in (self.old_course, self.new_course):
            course.universites.add(self.universite)
            course.promotions.add(self.promotion)
            course.filieres.add(self.filiere)

        self.old_summary = Summary.objects.create(
            titre='Résumé ancien', texte_resume='x', course=self.old_course,
            author_type='cp', prix=Decimal('500.00'), is_validated=True,
        )
        self.new_summary = Summary.objects.create(
            titre='Résumé nouveau', texte_resume='x', course=self.new_course,
            author_type='cp', prix=Decimal('500.00'), is_validated=True,
        )

        self.student = User.objects.create_user(username='etudiant', password='x')
        UserProfile.objects.create(
            user=self.student, groupe='ETUDIANT', universite=self.universite,
            promotion=self.promotion, filiere=self.filiere, academic_year=self.year,
        )

        # Achat du résumé ancien AVANT la clôture (trace financière conservée).
        self.purchase = Purchase.objects.create(
            user=self.student, summary=self.old_summary, amount=Decimal('500.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='arch-1', completed_at=timezone.now(),
        )
        # Achat d'un résumé actif : reste visible.
        self.purchase_new = Purchase.objects.create(
            user=self.student, summary=self.new_summary, amount=Decimal('500.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='arch-2', completed_at=timezone.now(),
        )
        # Abonnement (achat sans résumé) : ne doit jamais disparaître de l'historique.
        self.service = Service.objects.create(
            nom='QCM', description='QCM', type='premium',
            price=Decimal('5000.00'), duree_mois=1,
        )
        self.abonnement = Abonnement.objects.create(
            user=self.student, service=self.service,
            date_fin=timezone.now() + timedelta(days=30), status='active',
        )
        self.abonnement_purchase = Purchase.objects.create(
            user=self.student, service=self.service, amount=Decimal('5000.00'),
            payment_method='mobile_money', status='completed',
            transaction_id='arch-sub', completed_at=timezone.now(),
        )

        self.exercise = Exercise.objects.create(
            summary=self.old_summary, created_by=self.student,
            titre='QCM ancien', status='completed',
        )
        self.session = Session.objects.create(
            course=self.old_course, date=timezone.now(),
            audio_file='audio_sessions/ancien.mp3',
            idempotence_key='archive-session-key',
        )
        self.attempt = ExerciseAttempt.objects.create(
            exercise=self.exercise, student=self.student, answers={}, score=0,
        )
        self.perso = UserPersonalizedExercise.objects.create(
            user=self.student, summary=self.old_summary,
            difficulty='medium', status='completed', seed=1234,
        )
        self.perso_attempt = UserPersonalizedAttempt.objects.create(
            personalized_exercise=self.perso, user=self.student, answers={},
        )

        self.notif_old = AppNotification.objects.create(
            title='Ancien résumé', body='x', notification_type='new_summary',
            summary_id=self.old_summary.id,
        )
        self.notif_new = AppNotification.objects.create(
            title='Nouveau résumé', body='x', notification_type='new_summary',
            summary_id=self.new_summary.id,
        )
        UserNotification.objects.create(user=self.student, notification=self.notif_old)
        UserNotification.objects.create(user=self.student, notification=self.notif_new)

        self.client = APIClient()
        self.client.force_authenticate(user=self.student)

        # Clôture : archive old_course, marque le profil à actualiser.
        close_academic_year(self.year.id)

    def _ids(self, response):
        data = response.json()
        if isinstance(data, dict):
            data = data.get('results', [])
        return [item['id'] for item in data]

    def test_catalogue_et_detail_excluent_l_archive(self):
        listing = self.client.get('/api/courses/summaries/')
        self.assertEqual(listing.status_code, 200)
        ids = self._ids(listing)
        self.assertNotIn(self.old_summary.id, ids)
        self.assertIn(self.new_summary.id, ids)

        detail = self.client.get(f'/api/courses/summaries/{self.old_summary.id}/')
        self.assertEqual(detail.status_code, 404)

        actif = self.client.get(f'/api/courses/summaries/{self.new_summary.id}/')
        self.assertEqual(actif.status_code, 200)

    def test_resumes_achetes_et_gratuits_excluent_l_archive(self):
        achetes = self.client.get('/api/courses/summaries/achetes/')
        self.assertEqual(achetes.status_code, 200)
        self.assertNotIn(self.old_summary.id, self._ids(achetes))

        self.new_summary.is_free = True
        self.new_summary.save(update_fields=['is_free'])
        gratuits = self.client.get('/api/courses/summaries/gratuits/')
        self.assertEqual(gratuits.status_code, 200)
        ids = self._ids(gratuits)
        self.assertNotIn(self.old_summary.id, ids)
        self.assertIn(self.new_summary.id, ids)

    def test_achats_excluent_l_archive_mais_gardent_les_abonnements(self):
        listing = self.client.get('/api/purchases/')
        self.assertEqual(listing.status_code, 200)
        ids = self._ids(listing)
        self.assertNotIn(self.purchase.id, ids)
        self.assertIn(self.purchase_new.id, ids)
        # L'achat d'abonnement (sans résumé) reste visible.
        self.assertIn(self.abonnement_purchase.id, ids)

        detail = self.client.get(f'/api/purchases/{self.purchase.id}/')
        self.assertEqual(detail.status_code, 404)

    def test_qcm_standard_inaccessible_sur_cours_archive(self):
        generate = self.client.post(
            f'/api/courses/summaries/{self.old_summary.id}/generate-exercise/',
            {'difficulty': 'medium'}, format='json',
        )
        self.assertEqual(generate.status_code, 404)

        get = self.client.get(f'/api/courses/exercises/{self.exercise.id}/')
        self.assertEqual(get.status_code, 404)

        submit = self.client.post(
            f'/api/courses/exercises/{self.exercise.id}/submit/',
            {'answers': {}}, format='json',
        )
        self.assertEqual(submit.status_code, 404)

        result = self.client.get(
            f'/api/courses/exercises/attempts/{self.attempt.id}/result/'
        )
        self.assertEqual(result.status_code, 404)

        historique = self.client.get('/api/courses/exercises/attempts/')
        self.assertEqual(historique.status_code, 200)
        self.assertNotIn(
            self.attempt.id,
            [a['id'] for a in historique.json().get('attempts', [])],
        )

    def test_qcm_personnalise_inaccessible_sur_cours_archive(self):
        generate = self.client.post(
            f'/api/courses/summaries/{self.old_summary.id}/'
            'personalized-exercise/generate/',
            {'difficulty': 'medium'}, format='json',
        )
        self.assertEqual(generate.status_code, 404)

        check = self.client.get(
            f'/api/courses/summaries/{self.old_summary.id}/'
            'personalized-exercise/check/'
        )
        self.assertEqual(check.status_code, 404)

        get = self.client.get(
            f'/api/courses/personalized-exercises/{self.perso.id}/'
        )
        self.assertEqual(get.status_code, 404)

        detail = self.client.get(
            f'/api/courses/personalized-exercises/attempts/'
            f'{self.perso_attempt.id}/'
        )
        self.assertEqual(detail.status_code, 404)

        historique = self.client.get('/api/courses/personalized-exercises/attempts/')
        self.assertEqual(historique.status_code, 200)
        self.assertNotIn(
            self.perso_attempt.id,
            [a['id'] for a in historique.json().get('attempts', [])],
        )

    def test_notifications_liees_a_l_archive_sont_masquees(self):
        listing = self.client.get('/api/notifications/')
        self.assertEqual(listing.status_code, 200)
        results = listing.json().get('results', [])
        ids = [item['notification']['id'] for item in results]
        self.assertNotIn(self.notif_old.id, ids)
        self.assertIn(self.notif_new.id, ids)

        count = self.client.get('/api/notifications/unread-count/')
        self.assertEqual(count.status_code, 200)
        # Le compteur ne compte que les notifications visibles (non archivées),
        # y compris celles créées par les signaux métier pendant le test.
        self.assertEqual(
            count.json()['unread_count'],
            sum(1 for item in results if not item['is_read']),
        )

        detail = self.client.get(
            f'/api/notifications/'
            f'{self.notif_old.user_notifications.first().id}/'
        )
        self.assertEqual(detail.status_code, 404)

    def test_audio_et_sessions_archivees_inaccessibles(self):
        # Liste des sessions audio : l'ancienne session n'apparaît plus.
        listing = self.client.get('/api/courses/sessions/audio/')
        self.assertEqual(listing.status_code, 200)
        self.assertNotIn(
            self.session.id,
            [s['id'] for s in listing.json().get('sessions', [])],
        )

        # Fichier audio via endpoint authentifié.
        info = self.client.get(
            f'/api/courses/sessions/{self.session.id}/audio-file/'
        )
        self.assertEqual(info.status_code, 404)

        # URL de fichier directe (lecteur audio) : plus servie.
        direct = self.client.get(
            f'/api/courses/sessions/{self.session.id}/serve-audio/'
        )
        self.assertEqual(direct.status_code, 404)

        # Reprise d'envoi par clé d'idempotence : plus retrouvée.
        idem = self.client.get(
            '/api/courses/sessions/by-idempotence-key/archive-session-key/'
        )
        self.assertEqual(idem.status_code, 404)

    def test_les_donnees_archivees_restent_en_base(self):
        """Tant que la purge n'est pas autorisée, rien n'est supprimé en base."""
        self.assertTrue(Course.objects.filter(id=self.old_course.id).exists())
        self.assertTrue(Summary.objects.filter(id=self.old_summary.id).exists())
        self.assertTrue(Purchase.objects.filter(id=self.purchase.id).exists())

    def test_profil_actualise_efface_le_drapeau(self):
        self.student.profile.refresh_from_db()
        self.assertTrue(self.student.profile.profile_update_required)

        # L'université a une nouvelle année active.
        AcademicYear.objects.create(
            universite=self.universite, label='2026-2027',
            start_date=date(2026, 9, 1), end_date=date(2027, 7, 31),
        )
        response = self.client.post('/api/auth/profile/complete/', {
            'first_name': 'Jean', 'last_name': 'Test',
            'universite_id': self.universite.id,
            'promotion_id': self.promotion.id,
            'filiere_id': self.filiere.id,
        }, format='json')
        self.assertEqual(response.status_code, 200)
        self.student.profile.refresh_from_db()
        self.assertFalse(self.student.profile.profile_update_required)
        self.assertEqual(
            self.student.profile.academic_year.label, '2026-2027',
        )
