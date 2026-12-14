from unittest.mock import patch

from django.test import TestCase, Client, override_settings
from django.contrib.auth.models import User
from django.core.cache import caches
from django.db import connection
from django.utils import timezone
from django.test.utils import CaptureQueriesContext
from django.urls import reverse
from rest_framework.test import APITestCase, APIClient
from rest_framework import status
from rest_framework.authtoken.models import Token
from rest_framework_simplejwt.tokens import RefreshToken
from users.models import UserProfile
from payments.models import Purchase
from .cache_catalogue import (
    cache_get_safe,
    cache_set_safe,
    cle_catalogue,
    invalider_catalogue,
    version_catalogue,
)
from .models import (
    Course, Session, Summary, Universite, Filiere, Promotion, Professeur,
    Dispense, Exercise, ExerciseQuestion, ExerciseAttempt,
    UserPersonalizedExercise, UserPersonalizedQuestion, UserPersonalizedAttempt,
    Transcription,
)
from notifications.models import AppNotification, UserNotification


LOCMEM_CACHES = {
    'default': {
        'BACKEND': 'django.core.cache.backends.locmem.LocMemCache',
        'LOCATION': 't60-default',
    },
    'catalog': {
        'BACKEND': 'django.core.cache.backends.locmem.LocMemCache',
        'LOCATION': 't60-catalog',
    },
    'fallback': {
        'BACKEND': 'django.core.cache.backends.locmem.LocMemCache',
        'LOCATION': 't60-fallback',
    },
}


def _requetes_app(captured):
    """Retire les requêtes d'instrumentation Silk et les commandes du TestCase."""
    result = []
    for q in captured:
        sql = q['sql'].strip().upper()
        if 'SILK_' in sql or sql.startswith('EXPLAIN'):
            continue
        if sql.startswith('SAVEPOINT') or sql.startswith('RELEASE SAVEPOINT'):
            continue
        result.append(q)
    return result


class CourseModelTest(TestCase):
    def test_course_creation(self):
        course = Course.objects.create(
            nom='Test Course',
            filiere='Informatique',
            description='Test description',
            university='Test University'
        )
        self.assertEqual(str(course), 'Test Course - Informatique')


class SummaryAPITest(TestCase):
    @classmethod
    def setUpTestData(cls):
        # Créer un utilisateur pour les tests
        cls.user = User.objects.create_user(
            username='testuser',
            password='testpass123',
            email='test@example.com'
        )
        
        # Créer un cours de test
        cls.course = Course.objects.create(
            nom='Test Course',
            filiere='Informatique',
            university='Test University'
        )
        
        # Créer un résumé de test
        cls.summary = Summary.objects.create(
            titre='Test Summary',
            texte_resume='Test content',
            course=cls.course,
            author_type='cp',
            author_user=cls.user
        )
    
    def test_summary_creation(self):
        # Vérifier que le résumé a été créé
        self.assertEqual(Summary.objects.count(), 1)
        summary = Summary.objects.first()
        self.assertEqual(summary.titre, 'Test Summary')
        self.assertEqual(summary.course, self.course)
        self.assertEqual(summary.author_user, self.user)


class FilierePromotionTest(TestCase):
    def setUp(self):
        self.filiere = Filiere.objects.create(
            nom='Informatique',
            description='Filière en informatique'
        )
        self.promotion = Promotion.objects.create(
            nom='L3',
            annee=2023
        )
    
    def test_relation_filiere_promotion_creation(self):
        self.filiere.promotions.add(self.promotion)
        
        # Vérifier la relation dans les deux sens
        self.assertIn(self.promotion, self.filiere.promotions.all())
        self.assertIn(self.filiere, self.promotion.filieres.all())


class CourseListNoNPlusOneTest(TestCase):
    """Tâche 60 — la liste des cours ne doit pas produire de N+1.

    Avant l'optimisation, 14 cours généraient 146 requêtes (~10 par cours).
    Après `_courses_optimises()`, le nombre de requêtes reste constant quel
    que soit le nombre de cours.
    """

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université Test')
        cls.filiere = Filiere.objects.create(nom='Informatique')
        cls.promotion = Promotion.objects.create(nom='L3', annee=2025)

        cls.user = User.objects.create_user(
            username='t60_admin', password='testpass123'
        )
        cls.user.is_staff = True
        cls.user.is_superuser = True
        cls.user.save()
        UserProfile.objects.create(
            user=cls.user,
            groupe='ADMIN',
            universite=cls.universite,
            filiere=cls.filiere,
            promotion=cls.promotion,
        )

        for i in range(20):
            course = Course.objects.create(
                nom=f'Cours {i}',
                filiere='Informatique',
                university='Université Test',
            )
            course.universites.add(cls.universite)
            course.filieres.add(cls.filiere)
            course.promotions.add(cls.promotion)

        # `bulk_create` évite le signal post_save de Summary (notifications).
        Summary.objects.bulk_create([Summary(
            titre='Résumé IA de test',
            texte_resume='Contenu',
            course=Course.objects.get(nom='Cours 0'),
            author_type='ai',
        )])

    def test_course_list_query_count_is_constant(self):
        client = APIClient()
        token = str(RefreshToken.for_user(self.user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')

        with CaptureQueriesContext(connection) as ctx:
            response = client.get('/api/course-list/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(len(data), 20)

        requetes_app = _requetes_app(ctx.captured_queries)
        # 20 cours ne doivent pas produire 20 × N requêtes.
        self.assertLessEqual(len(requetes_app), 20)

        cours_ia = next(c for c in data if c['nom'] == 'Cours 0')
        cours_sans = next(c for c in data if c['nom'] == 'Cours 1')
        self.assertTrue(cours_ia['has_generic_summary'])
        self.assertFalse(cours_sans['has_generic_summary'])
        self.assertEqual(cours_ia['universites_noms'], ['Université Test'])
        self.assertEqual(cours_ia['filiere_nom'], 'Informatique')


class SummaryListNoNPlusOneTest(TestCase):
    """Tâche 60 — la liste des résumés ne doit pas produire de N+1.

    Avant : 70 requêtes pour 10 résumés (~7 par résumé, dont un
    `Purchase.exists()` et les relations course/auteur/professeur).
    Après : select_related + prefetch + un seul set d'IDs achetés.
    """

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université Test')
        cls.filiere = Filiere.objects.create(nom='Informatique')
        cls.promotion = Promotion.objects.create(nom='L3', annee=2025)

        cls.user = User.objects.create_user(
            username='t60_sum_admin', password='testpass123'
        )
        cls.user.is_staff = True
        cls.user.is_superuser = True
        cls.user.save()
        UserProfile.objects.create(
            user=cls.user,
            groupe='ADMIN',
            universite=cls.universite,
            filiere=cls.filiere,
            promotion=cls.promotion,
        )

        cls.course = Course.objects.create(
            nom='Cours résumé',
            filiere='Informatique',
            university='Université Test',
        )
        cls.course.universites.add(cls.universite)
        cls.course.filieres.add(cls.filiere)
        cls.course.promotions.add(cls.promotion)

        # `bulk_create` évite les signaux de notification par résumé.
        Summary.objects.bulk_create([
            Summary(
                titre=f'Résumé {i}',
                texte_resume='Contenu du résumé. ' * 20,
                course=cls.course,
                author_type='cp',
                is_validated=True,
            )
            for i in range(20)
        ])
        cls.achete = Summary.objects.get(titre='Résumé 0')
        Purchase.objects.bulk_create([Purchase(
            user=cls.user,
            summary=cls.achete,
            amount=0,
            payment_method='mobile_money',
            status='completed',
            transaction_id=None,
        )])

    def test_summary_list_query_count_is_constant(self):
        client = APIClient()
        token = str(RefreshToken.for_user(self.user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')

        with CaptureQueriesContext(connection) as ctx:
            response = client.get('/api/summaries/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(len(data), 20)

        requetes_app = _requetes_app(ctx.captured_queries)
        self.assertLessEqual(len(requetes_app), 20)

        achete = next(s for s in data if s['titre'] == 'Résumé 0')
        autre = next(s for s in data if s['titre'] == 'Résumé 1')
        self.assertTrue(achete['is_purchased'])
        self.assertFalse(autre['is_purchased'])
        self.assertEqual(achete['filiere_name'], 'Informatique')


class ReferenceDataNoNPlusOneTest(TestCase):
    """Tâche 60 — universités/filières/promotions sans N+1."""

    @classmethod
    def setUpTestData(cls):
        cls.universites = [
            Universite.objects.create(nom=f'Université {i}') for i in range(5)
        ]
        cls.filieres = [
            Filiere.objects.create(nom=f'Filière {i}') for i in range(6)
        ]
        cls.promotions = [
            Promotion.objects.create(nom=f'Promotion {i}', annee=2025)
            for i in range(5)
        ]
        for universite in cls.universites:
            for filiere in cls.filieres:
                universite.filieres.add(filiere)
        for filiere in cls.filieres:
            for promotion in cls.promotions:
                filiere.promotions.add(promotion)

    def _get(self, url):
        with CaptureQueriesContext(connection) as ctx:
            response = APIClient().get(url)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return response, _requetes_app(ctx.captured_queries)

    def test_universites_list(self):
        response, queries = self._get('/api/courses/universites/')
        self.assertEqual(len(response.json()), 5)
        self.assertLessEqual(len(queries), 20)

    def test_filieres_list(self):
        response, queries = self._get('/api/courses/filieres/')
        self.assertEqual(len(response.json()), 6)
        self.assertLessEqual(len(queries), 20)

    def test_universite_filieres_action(self):
        response, queries = self._get(
            f'/api/courses/universites/{self.universites[0].id}/filieres/'
        )
        self.assertEqual(len(response.json()), 6)
        self.assertLessEqual(len(queries), 20)

    def test_filiere_promotions_action(self):
        response, queries = self._get(
            f'/api/courses/filieres/{self.filieres[0].id}/promotions/'
        )
        self.assertEqual(len(response.json()), 5)
        self.assertLessEqual(len(queries), 20)

    def test_promotion_filieres_action(self):
        response, queries = self._get(
            f'/api/courses/promotions/{self.promotions[0].id}/filieres/'
        )
        self.assertEqual(len(response.json()), 6)
        self.assertLessEqual(len(queries), 20)


@override_settings(CACHES=LOCMEM_CACHES, ENABLE_CATALOG_CACHE=True)
class CatalogCacheTest(TestCase):
    """Tâche 60, axe 3 — mécanique du cache catalogue (sans Redis)."""

    def setUp(self):
        caches['catalog'].clear()
        caches['default'].clear()

    def test_version_et_cle_versionnee(self):
        version = version_catalogue()
        cle = cle_catalogue('refs', 'universites')
        self.assertTrue(cle.startswith(f'catalog:{version}:'))

        invalider_catalogue()
        self.assertEqual(version_catalogue(), version + 1)
        self.assertFalse(
            cle_catalogue('refs', 'universites').startswith(f'catalog:{version}:')
        )

    def test_get_set(self):
        cle = cle_catalogue('test')
        self.assertIsNone(cache_get_safe(cle))
        cache_set_safe(cle, {'a': 1}, timeout=60)
        self.assertEqual(cache_get_safe(cle), {'a': 1})

    def test_redis_indisponible_ne_leve_pas(self):
        class CacheIndisponible:
            def get(self, *args, **kwargs):
                raise RuntimeError('down')

            def set(self, *args, **kwargs):
                raise RuntimeError('down')

            def incr(self, *args, **kwargs):
                raise RuntimeError('down')

        with patch(
            'courses.cache_catalogue._cache',
            return_value=CacheIndisponible(),
        ):
            self.assertIsNone(cache_get_safe('x'))
            cache_set_safe('x', 1)
            invalider_catalogue()  # ne doit pas lever

    def test_signal_save_invalide(self):
        version = version_catalogue()
        Universite.objects.create(nom='Université cache')
        self.assertGreater(version_catalogue(), version)

    def test_signal_m2m_invalide(self):
        universite = Universite.objects.create(nom='U m2m')
        filiere = Filiere.objects.create(nom='F m2m')
        version = version_catalogue()
        universite.filieres.add(filiere)
        self.assertGreater(version_catalogue(), version)


@override_settings(CACHES=LOCMEM_CACHES, ENABLE_CATALOG_CACHE=True)
class ReferenceEndpointsCacheTest(TestCase):
    """Tâche 60, axe 3 — HIT/MISS et invalidation sur les référentiels."""

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université cache')
        cls.filiere = Filiere.objects.create(nom='Filière cache')
        cls.promotion = Promotion.objects.create(nom='Promotion cache', annee=2025)
        cls.universite.filieres.add(cls.filiere)
        cls.filiere.promotions.add(cls.promotion)

    def setUp(self):
        caches['catalog'].clear()
        caches['default'].clear()

    def test_list_hit_miss_et_invalidation(self):
        client = APIClient()

        premiere = client.get('/api/courses/universites/')
        self.assertEqual(premiere.status_code, 200)
        self.assertEqual(premiere['X-Catalog-Cache'], 'MISS')
        donnees = premiere.json()

        with CaptureQueriesContext(connection) as ctx:
            deuxieme = client.get('/api/courses/universites/')
        self.assertEqual(deuxieme.status_code, 200)
        self.assertEqual(deuxieme['X-Catalog-Cache'], 'HIT')
        self.assertEqual(deuxieme.json(), donnees)
        self.assertEqual(len(_requetes_app(ctx.captured_queries)), 0)

        # Une écriture invalide la version : la clé change → MISS.
        Universite.objects.create(nom='Nouvelle université')
        troisieme = client.get('/api/courses/universites/')
        self.assertEqual(troisieme['X-Catalog-Cache'], 'MISS')

    def test_action_filieres_hit(self):
        client = APIClient()
        url = f'/api/courses/universites/{self.universite.id}/filieres/'

        premiere = client.get(url)
        self.assertEqual(premiere['X-Catalog-Cache'], 'MISS')
        deuxieme = client.get(url)
        self.assertEqual(deuxieme['X-Catalog-Cache'], 'HIT')
        self.assertEqual(deuxieme.json(), premiere.json())


@override_settings(CACHES=LOCMEM_CACHES, ENABLE_CATALOG_CACHE=True)
class CourseListCacheTest(TestCase):
    """Tâche 60, axe 3 — cache de la liste des cours par cohorte."""

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université A')
        cls.filiere = Filiere.objects.create(nom='Filière A')
        cls.promotion = Promotion.objects.create(nom='Promo A', annee=2025)

        cls.admin = User.objects.create_user(
            username='t60_cache_admin', password='testpass123'
        )
        cls.admin.is_staff = True
        cls.admin.is_superuser = True
        cls.admin.save()
        UserProfile.objects.create(
            user=cls.admin,
            groupe='ADMIN',
            universite=cls.universite,
            filiere=cls.filiere,
            promotion=cls.promotion,
        )

        for i in range(3):
            course = Course.objects.create(
                nom=f'Cours cache {i}',
                filiere='Filière A',
                university='Université A',
            )
            course.universites.add(cls.universite)
            course.filieres.add(cls.filiere)
            course.promotions.add(cls.promotion)

        # Deuxième cohorte, pour vérifier que les clés ne sont pas partagées.
        cls.universite_b = Universite.objects.create(nom='Université B')
        cls.filiere_b = Filiere.objects.create(nom='Filière B')
        cls.promotion_b = Promotion.objects.create(nom='Promo B', annee=2025)
        cls.etudiant_b = User.objects.create_user(
            username='t60_cache_etudiant_b', password='testpass123'
        )
        UserProfile.objects.create(
            user=cls.etudiant_b,
            groupe='ETUDIANT',
            universite=cls.universite_b,
            filiere=cls.filiere_b,
            promotion=cls.promotion_b,
        )
        cls.cours_b = Course.objects.create(
            nom='Cours exclusif B',
            filiere='Filière B',
            university='Université B',
        )
        cls.cours_b.universites.add(cls.universite_b)
        cls.cours_b.filieres.add(cls.filiere_b)
        cls.cours_b.promotions.add(cls.promotion_b)

    def setUp(self):
        caches['catalog'].clear()
        caches['default'].clear()

    def _client(self, user):
        client = APIClient()
        token = str(RefreshToken.for_user(user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    def test_hit_miss_et_invalidation(self):
        client = self._client(self.admin)

        premiere = client.get('/api/course-list/')
        self.assertEqual(premiere.status_code, 200)
        self.assertEqual(premiere['X-Catalog-Cache'], 'MISS')
        donnees = premiere.json()

        with CaptureQueriesContext(connection) as ctx:
            deuxieme = client.get('/api/course-list/')
        self.assertEqual(deuxieme['X-Catalog-Cache'], 'HIT')
        self.assertEqual(deuxieme.json(), donnees)

        # L'authentification et la permission relisent l'utilisateur/le profil
        # (5 requêtes, incompressibles ici). En revanche, la liste des cours
        # elle-même ne doit plus être interrogée.
        requetes_hit = _requetes_app(ctx.captured_queries)
        self.assertLessEqual(len(requetes_hit), 5)
        self.assertFalse(any(
            'courses_course' in q['sql'].lower() for q in requetes_hit
        ))

        # Un nouveau cours invalide la version globale.
        Course.objects.create(
            nom='Cours ajouté',
            filiere='Filière A',
            university='Université A',
        )
        troisieme = client.get('/api/course-list/')
        self.assertEqual(troisieme['X-Catalog-Cache'], 'MISS')

    def test_cohortes_differentes_ne_partagent_pas(self):
        client = self._client(self.etudiant_b)

        premiere = client.get('/api/course-list/')
        self.assertEqual(premiere.status_code, 200)
        self.assertEqual(premiere['X-Catalog-Cache'], 'MISS')
        donnees = premiere.json()
        self.assertEqual([c['nom'] for c in donnees], ['Cours exclusif B'])

        deuxieme = client.get('/api/course-list/')
        self.assertEqual(deuxieme['X-Catalog-Cache'], 'HIT')
        self.assertEqual(deuxieme.json(), donnees)


@override_settings(ENABLE_CATALOG_CACHE=False)
class CataloguePaginationTest(TestCase):
    """Tâche 60, axe 2 — pagination opt-in et filtres serveur."""

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université pagination')
        cls.filiere = Filiere.objects.create(nom='Filière pagination')
        cls.promotion = Promotion.objects.create(nom='Promo pagination', annee=2025)

        cls.admin = User.objects.create_user(
            username='t60_pagination_admin', password='testpass123'
        )
        cls.admin.is_staff = True
        cls.admin.is_superuser = True
        cls.admin.save()
        UserProfile.objects.create(
            user=cls.admin,
            groupe='ADMIN',
            universite=cls.universite,
            filiere=cls.filiere,
            promotion=cls.promotion,
        )

        prof_user = User.objects.create_user(
            username='t60_pagination_prof',
            first_name='Prof',
            last_name='Pagination',
        )
        cls.professeur = Professeur.objects.create(
            user=prof_user,
            universite=cls.universite,
            specialite='Informatique',
        )

        cls.courses = []
        for i in range(5):
            course = Course.objects.create(
                nom=f'Cours pagination {i}',
                filiere='Filière pagination',
                university='Université pagination',
            )
            course.universites.add(cls.universite)
            course.filieres.add(cls.filiere)
            course.promotions.add(cls.promotion)
            cls.courses.append(course)

        Summary.objects.bulk_create([
            Summary(
                titre=f'Résumé pagination {i}',
                texte_resume='Contenu pagination. ' * 10,
                course=cls.courses[0],
                professeur=cls.professeur,
                author_type='cp',
                is_validated=True,
                is_free=(i < 2),
            )
            for i in range(5)
        ])

    def _client(self):
        client = APIClient()
        token = str(RefreshToken.for_user(self.admin).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    def test_pages_successives(self):
        client = self._client()

        page1 = client.get('/api/summaries/', {'page': 1, 'page_size': 2})
        self.assertEqual(page1.status_code, 200)
        self.assertEqual(page1.json()['count'], 5)
        self.assertEqual(len(page1.json()['results']), 2)
        self.assertIsNotNone(page1.json()['next'])

        page3 = client.get('/api/summaries/', {'page': 3, 'page_size': 2})
        self.assertEqual(len(page3.json()['results']), 1)
        self.assertIsNone(page3.json()['next'])

    def test_sans_parametre_liste_complete(self):
        response = self._client().get('/api/summaries/')
        self.assertIsInstance(response.json(), list)
        self.assertEqual(len(response.json()), 5)

    def test_filtres_serveur(self):
        client = self._client()

        gratuits = client.get('/api/summaries/', {'is_free': 'true'})
        self.assertEqual(len(gratuits.json()), 2)

        recherche = client.get('/api/summaries/', {'search': 'Résumé pagination 3'})
        self.assertEqual(len(recherche.json()), 1)

        par_filiere = client.get(
            '/api/summaries/', {'filiere': self.filiere.id}
        )
        self.assertEqual(len(par_filiere.json()), 5)

        par_filiere_nom = client.get(
            '/api/summaries/', {'filiere_nom': 'pagination'}
        )
        self.assertEqual(len(par_filiere_nom.json()), 5)

        par_prof = client.get(
            '/api/summaries/', {'professeur_nom': 'Pagination'}
        )
        self.assertEqual(len(par_prof.json()), 5)

        hors_plage = client.get(
            '/api/summaries/', {'date_debut': '2999-01-01'}
        )
        self.assertEqual(len(hors_plage.json()), 0)

    def test_pagination_cours(self):
        response = self._client().get(
            '/api/course-list/', {'page': 1, 'page_size': 2}
        )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['count'], 5)
        self.assertEqual(len(response.json()['results']), 2)


@override_settings(ENABLE_CATALOG_CACHE=False)
class AudioSessionsNoNPlusOneTest(TestCase):
    """Tâche 59 — file audio sans N+1 et isolée par cohorte."""

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université audio A')
        cls.filiere = Filiere.objects.create(nom='Filière audio A')
        cls.promotion = Promotion.objects.create(nom='Promo audio A', annee=2025)

        cls.admin = User.objects.create_user(
            username='t59_audio_admin', password='testpass123'
        )
        cls.admin.is_staff = True
        cls.admin.is_superuser = True
        cls.admin.save()
        UserProfile.objects.create(
            user=cls.admin,
            groupe='ADMIN',
            universite=cls.universite,
            filiere=cls.filiere,
            promotion=cls.promotion,
        )

        prof_user = User.objects.create_user(
            username='t59_audio_prof', first_name='Prof', last_name='Audio'
        )
        cls.professeur = Professeur.objects.create(
            user=prof_user,
            universite=cls.universite,
            specialite='Informatique',
        )

        cls.course_a = Course.objects.create(
            nom='Cours audio A', filiere='Filière audio A',
            university='Université audio A',
        )
        cls.course_a.universites.add(cls.universite)
        cls.course_a.filieres.add(cls.filiere)
        cls.course_a.promotions.add(cls.promotion)

        for i in range(10):
            Session.objects.create(
                course=cls.course_a,
                professeur_fk=cls.professeur,
                date=timezone.now(),
                professeur='Professeur audio',
                audio_file='audio_sessions/audit_a.m4a',
                audio_duration=120 + i,
                processing_status='pending' if i % 2 == 0 else 'processing',
            )

        # Cohorte B : ne doit jamais voir les sessions de A.
        cls.universite_b = Universite.objects.create(nom='Université audio B')
        cls.filiere_b = Filiere.objects.create(nom='Filière audio B')
        cls.promotion_b = Promotion.objects.create(nom='Promo audio B', annee=2025)
        cls.etudiant_b = User.objects.create_user(
            username='t59_audio_etudiant_b', password='testpass123'
        )
        UserProfile.objects.create(
            user=cls.etudiant_b,
            groupe='ETUDIANT',
            universite=cls.universite_b,
            filiere=cls.filiere_b,
            promotion=cls.promotion_b,
        )
        cls.course_b = Course.objects.create(
            nom='Cours audio B', filiere='Filière audio B',
            university='Université audio B',
        )
        cls.course_b.universites.add(cls.universite_b)
        cls.course_b.filieres.add(cls.filiere_b)
        cls.course_b.promotions.add(cls.promotion_b)
        Session.objects.create(
            course=cls.course_b,
            professeur_fk=cls.professeur,
            date=timezone.now(),
            professeur='Professeur audio B',
            audio_file='audio_sessions/audit_b.m4a',
            audio_duration=90,
            processing_status='pending',
        )

    def _client(self, user):
        client = APIClient()
        token = str(RefreshToken.for_user(user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    def test_queue_query_count(self):
        client = self._client(self.admin)
        with CaptureQueriesContext(connection) as ctx:
            response = client.get('/api/courses/sessions/audio/queue/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(len(data['sessions']), 11)  # 10 A + 1 B
        self.assertEqual(data['stats']['total'], 11)
        self.assertLessEqual(len(_requetes_app(ctx.captured_queries)), 15)

    def test_audio_detail_query_count(self):
        client = self._client(self.admin)
        with CaptureQueriesContext(connection) as ctx:
            response = client.get('/api/courses/sessions/audio/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(data['count'], 11)
        self.assertLessEqual(len(_requetes_app(ctx.captured_queries)), 15)

    def test_queue_tracking_fields(self):
        """Tâche 76 — la file expose les champs de suivi du traitement."""
        session = Session.objects.filter(course=self.course_a).first()
        session.processing_status = 'summarized'
        session.idempotence_key = 't76-tracking-key'
        session.save(update_fields=['processing_status', 'idempotence_key'])

        transcription = Transcription.objects.create(
            session=session,
            texte_transcription='Transcription de test',
            status='completed',
        )
        Summary.objects.create(
            titre='Résumé de suivi',
            texte_resume='Contenu de test',
            course=self.course_a,
            session=session,
            transcription=transcription,
            author_type='ai',
            is_validated=True,
        )

        client = self._client(self.admin)
        response = client.get('/api/courses/sessions/audio/queue/')
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = next(
            item for item in response.json()['sessions']
            if item['id'] == session.id
        )
        self.assertEqual(data['idempotence_key'], 't76-tracking-key')
        self.assertEqual(data['transcription_status'], 'completed')
        self.assertTrue(data['ai_summary_is_validated'])
        self.assertIsNotNone(data['ai_summary_created_at'])

    def test_isolation_par_cohorte(self):
        client = self._client(self.etudiant_b)

        # Un étudiant ne voit désormais que ses propres envois personnels ;
        # aucune session de la cohorte ne lui est exposée.
        detail = client.get('/api/courses/sessions/audio/')
        self.assertEqual(detail.status_code, status.HTTP_200_OK)
        self.assertEqual(detail.json()['count'], 0)
        self.assertEqual(detail.json()['sessions'], [])

        queue = client.get('/api/courses/sessions/audio/queue/')
        self.assertEqual(queue.status_code, status.HTTP_200_OK)
        self.assertEqual(len(queue.json()['sessions']), 0)
        self.assertEqual(queue.json()['stats']['total'], 0)


@override_settings(ENABLE_CATALOG_CACHE=False)
class AttemptsAndValidationPaginationTest(TestCase):
    """Tâche 59 — P1/P2 : tentatives sans N+1, pagination, filtres, notifs."""

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université t59 P1')
        cls.filiere = Filiere.objects.create(nom='Filière t59 P1')
        cls.promotion = Promotion.objects.create(nom='Promo t59 P1', annee=2025)

        cls.admin = User.objects.create_user(
            username='t59_p1_admin', password='testpass123'
        )
        UserProfile.objects.create(
            user=cls.admin, groupe='ADMIN',
            universite=cls.universite, filiere=cls.filiere,
            promotion=cls.promotion,
        )

        cls.student = User.objects.create_user(
            username='t59_p1_student', password='testpass123'
        )
        UserProfile.objects.create(
            user=cls.student, groupe='ETUDIANT',
            universite=cls.universite, filiere=cls.filiere,
            promotion=cls.promotion,
        )

        prof_user = User.objects.create_user(
            username='t59_p1_prof', first_name='Prof', last_name='P1'
        )
        cls.professeur = Professeur.objects.create(
            user=prof_user, universite=cls.universite, specialite='Informatique'
        )

        cls.course = Course.objects.create(
            nom='Cours t59 P1', filiere='Filière t59 P1',
            university='Université t59 P1',
        )
        cls.course.universites.add(cls.universite)
        cls.course.filieres.add(cls.filiere)
        cls.course.promotions.add(cls.promotion)

        # 5 résumés : 2 validés, 3 en attente. `bulk_create` évite le signal
        # post_save (notifications Celery/Redis) et le save() auto-validant
        # les résumés 'cp'.
        Summary.objects.bulk_create([
            Summary(
                titre=f'Résumé t59 P1 {i}',
                texte_resume=f'Contenu t59 P1 {i}',
                course=cls.course,
                professeur=cls.professeur,
                author_type='ai',
                is_validated=(i < 2),
            )
            for i in range(5)
        ])
        cls.summaries = list(Summary.objects.order_by('id'))

        # Exercice standard : 3 questions, 5 tentatives.
        cls.exercise = Exercise.objects.create(
            summary=cls.summaries[0], titre='Exercice t59 P1',
            status='completed', generated_by_ai=False,
        )
        for i in range(3):
            ExerciseQuestion.objects.create(
                exercise=cls.exercise,
                question_text=f'Question standard {i}',
                option_a='A', option_b='B', option_c='C', option_d='D',
                correct_answer='A', order=i,
            )
        for i in range(5):
            ExerciseAttempt.objects.create(
                exercise=cls.exercise, student=cls.student,
                answers={}, score=60 + i,
            )

        # Exercice personnalisé : 3 questions, 5 tentatives.
        cls.perso_exercise = UserPersonalizedExercise.objects.create(
            user=cls.student, summary=cls.summaries[0],
            difficulty='medium', seed=42, status='completed',
        )
        for i in range(3):
            UserPersonalizedQuestion.objects.create(
                personalized_exercise=cls.perso_exercise,
                question_text=f'Question perso {i}',
                options={'A': 'a', 'B': 'b', 'C': 'c', 'D': 'd'},
                correct_answer='A', order=i,
            )
        for i in range(5):
            UserPersonalizedAttempt.objects.create(
                personalized_exercise=cls.perso_exercise,
                user=cls.student, answers={}, score=70 + i,
            )

    def _client(self, user):
        client = APIClient()
        token = str(RefreshToken.for_user(user).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    def test_tentatives_personnalisees_sans_n_plus_un(self):
        client = self._client(self.student)
        with CaptureQueriesContext(connection) as ctx:
            response = client.get('/api/personalized-exercises/attempts/')

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(len(data['attempts']), 5)
        self.assertEqual(data['total'], 5)
        # Le nombre de questions vient de l'annotation, pas d'un COUNT par ligne.
        self.assertTrue(all(a['total_questions'] == 3 for a in data['attempts']))
        self.assertLessEqual(len(_requetes_app(ctx.captured_queries)), 4)

    def test_tentatives_personnalisees_pagination(self):
        client = self._client(self.student)
        response = client.get(
            '/api/personalized-exercises/attempts/',
            {'page': 1, 'page_size': 2},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(data['total'], 5)
        self.assertEqual(len(data['attempts']), 2)
        self.assertEqual(data['total_pages'], 3)
        self.assertTrue(data['has_more'])
        # Statistiques calculées sur tout l'historique, pas sur la page.
        self.assertEqual(data['stats']['total'], 5)
        self.assertEqual(data['stats']['passed'], 5)
        self.assertEqual(data['stats']['score_sum'], 360.0)

        page3 = client.get(
            '/api/personalized-exercises/attempts/',
            {'page': 3, 'page_size': 2},
        )
        self.assertEqual(len(page3.json()['attempts']), 1)
        self.assertFalse(page3.json()['has_more'])

    def test_tentatives_classiques_pagination(self):
        client = self._client(self.student)
        with CaptureQueriesContext(connection) as ctx:
            response = client.get(
                '/api/exercises/attempts/', {'page': 1, 'page_size': 2}
            )
        self.assertLessEqual(len(_requetes_app(ctx.captured_queries)), 4)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(data['total_attempts'], 5)
        self.assertEqual(len(data['attempts']), 2)
        self.assertEqual(data['total_pages'], 3)
        self.assertEqual(data['stats']['total'], 5)
        self.assertEqual(data['stats']['passed'], 5)
        self.assertEqual(data['stats']['score_sum'], 310.0)

        sans_pagination = client.get('/api/exercises/attempts/')
        self.assertEqual(len(sans_pagination.json()['attempts']), 5)

    def test_validation_pagination_compteurs_et_filtre(self):
        client = self._client(self.admin)

        with CaptureQueriesContext(connection) as ctx:
            response = client.get(
                '/api/summaries/validation/', {'page': 1, 'page_size': 2}
            )
        self.assertLessEqual(len(_requetes_app(ctx.captured_queries)), 6)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(len(data['summaries']), 2)
        # Les compteurs portent sur l'ensemble filtré, pas sur la page.
        self.assertEqual(data['total_count'], 5)
        self.assertEqual(data['validated_count'], 2)
        self.assertEqual(data['pending_count'], 3)
        self.assertEqual(data['total_pages'], 3)

        en_attente = client.get(
            '/api/summaries/validation/',
            {'is_validated': 'false', 'page': 1, 'page_size': 10},
        ).json()
        # Filtre d'onglet : la liste est filtrée mais les compteurs restent globaux.
        self.assertEqual(en_attente['total_count'], 5)
        self.assertEqual(en_attente['validated_count'], 2)
        self.assertEqual(en_attente['pending_count'], 3)
        self.assertEqual(len(en_attente['summaries']), 3)
        self.assertTrue(all(not s['is_validated'] for s in en_attente['summaries']))

        # Sans pagination : comportement historique conservé.
        complete = client.get('/api/summaries/validation/').json()
        self.assertEqual(len(complete['summaries']), 5)
        self.assertEqual(complete['total_count'], 5)

    def test_notifications_compteurs_en_un_aggregate(self):
        for i in range(4):
            notif = AppNotification.objects.create(
                title=f'Notif t59 {i}', body='Corps',
                notification_type='general',
            )
            UserNotification.objects.create(
                user=self.student, notification=notif,
                is_read=(i == 0),
            )

        client = self._client(self.student)
        with CaptureQueriesContext(connection) as ctx:
            response = client.get('/api/notifications/')
        self.assertLessEqual(len(_requetes_app(ctx.captured_queries)), 4)
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        data = response.json()
        self.assertEqual(data['total'], 4)
        self.assertEqual(data['unread_count'], 3)
        self.assertEqual(data['total_pages'], 1)


@override_settings(ENABLE_CATALOG_CACHE=False)
class DispensesPaginationTest(TestCase):
    """Tâche 59 — P3 : pagination opt-in des dispenses."""

    @classmethod
    def setUpTestData(cls):
        cls.universite = Universite.objects.create(nom='Université dispenses')
        cls.filiere = Filiere.objects.create(nom='Filière dispenses')
        cls.promotion = Promotion.objects.create(nom='Promo dispenses', annee=2025)

        cls.admin = User.objects.create_user(
            username='t59_disp_admin', password='testpass123'
        )
        UserProfile.objects.create(
            user=cls.admin, groupe='ADMIN',
            universite=cls.universite, filiere=cls.filiere,
            promotion=cls.promotion,
        )

        prof_user = User.objects.create_user(
            username='t59_disp_prof', first_name='Prof', last_name='Dispense'
        )
        cls.professeur = Professeur.objects.create(
            user=prof_user, universite=cls.universite, specialite='Informatique'
        )

        for i in range(5):
            course = Course.objects.create(
                nom=f'Cours dispense {i}', filiere='Filière dispenses',
                university='Université dispenses',
            )
            Dispense.objects.create(
                professeur=cls.professeur,
                cours=course,
                universite=cls.universite,
                filiere=cls.filiere,
                promotion=cls.promotion,
            )

    def _client(self):
        client = APIClient()
        token = str(RefreshToken.for_user(self.admin).access_token)
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {token}')
        return client

    def test_pagination_opt_in(self):
        client = self._client()

        page1 = client.get(
            '/api/courses/dispenses/', {'page': 1, 'page_size': 2}
        )
        self.assertEqual(page1.status_code, 200)
        data = page1.json()
        self.assertEqual(data['total'], 5)
        self.assertEqual(len(data['results']), 2)
        self.assertEqual(data['total_pages'], 3)
        self.assertTrue(data['has_more'])

        page3 = client.get(
            '/api/courses/dispenses/', {'page': 3, 'page_size': 2}
        )
        self.assertEqual(len(page3.json()['results']), 1)
        self.assertFalse(page3.json()['has_more'])

    def test_sans_parametre_liste_complete(self):
        response = self._client().get('/api/courses/dispenses/')
        self.assertEqual(response.status_code, 200)
        self.assertIsInstance(response.json(), list)
        self.assertEqual(len(response.json()), 5)

    def test_parametres_invalides(self):
        response = self._client().get(
            '/api/courses/dispenses/', {'page': 'abc'}
        )
        self.assertEqual(response.status_code, 400)


class UniversiteFiliereM2MTest(TestCase):
    @classmethod
    def setUpTestData(cls):
        # Créer des données de test
        cls.universite = Universite.objects.create(nom='Université de Test')
        cls.filiere = Filiere.objects.create(nom='Informatique')

    def test_relation_universite_filiere(self):
        # Vérifier que la relation peut être créée via le M2M auto
        self.universite.filieres.add(self.filiere)

        # Vérifier que la relation a été créée
        self.assertIn(self.filiere, self.universite.filieres.all())
        self.assertIn(self.universite, self.filiere.universites.all())
