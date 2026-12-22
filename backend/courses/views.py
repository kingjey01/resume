import django_filters
from rest_framework import exceptions, generics, permissions, status, viewsets
from rest_framework.decorators import (
    api_view, authentication_classes, permission_classes, action
)
from rest_framework.response import Response
from rest_framework_simplejwt.authentication import JWTAuthentication
from django_filters.rest_framework import DjangoFilterBackend
from rest_framework.filters import SearchFilter, OrderingFilter
from django.http import HttpResponse, Http404, FileResponse
from django.shortcuts import get_object_or_404
from django.conf import settings
from django.db import IntegrityError, transaction
from django.db.models import Count, Exists, OuterRef, Q, Q
from django.utils.encoding import smart_str
import os
import logging
import mimetypes

logger = logging.getLogger(__name__)
from django.contrib.auth.models import User
from .models import (
    Course, Session, Summary, Universite, Promotion, Filiere,
    Service, Abonnement, Professeur, Dispense
)
from payments.models import Purchase
from .serializers import (
    CourseSerializer, SessionSerializer, SessionCreateSerializer, SummarySerializer, 
    SummaryCreateSerializer, UniversiteSerializer, PromotionSerializer, 
    FiliereSerializer, ServiceSerializer, AbonnementSerializer, 
    AbonnementCreateSerializer, FiliereWithUniversiteSerializer,
    ProfesseurSerializer
)
from .permissions import (IsOwnerOrReadOnly, CanCreateSummary, CanAccessSummary,
                         IsAdminOrReadOnly, HasUniversityAccess, CanModifyObject)
from .cache_catalogue import cache_get_safe, cache_set_safe, cle_catalogue
from .pagination import CataloguePagination
from .upload_token import (
    UploadTokenAuthentication,
    generer_jeton_upload,
    verifier_jeton_pour_transfert,
    marquer_jeton_utilise,
)


# ─── Helper : queryset des cours sans N+1 (tâche 60) ─────────────────
#
# `CourseSerializer` lit 3 M2M (universités, filières, promotions) et un
# booléen « résumé générique existant ». Sans prefetch/annotation, chaque
# cours déclenche ~10 requêtes SQL (146 pour 14 cours). Ce helper charge les
# 3 relations en 3 requêtes au total et calcule le booléen DANS la requête
# principale, via une sous-requête EXISTS.
def _courses_optimises():
    return Course.objects.prefetch_related(
        'universites', 'filieres', 'promotions',
    ).annotate(
        a_un_resume_generique=Exists(
            Summary.objects.filter(course=OuterRef('pk'), author_type='ai')
        ),
    )


# ─── Helper : querysets de résumés sans N+1 (tâche 60) ────────────────
#
# `SummarySerializer` lit le cours, l'auteur, le professeur (et son user),
# la session, la transcription et la filière du cours. Sans select_related /
# prefetch, chaque résumé déclenche ~7 requêtes SQL (70 pour 10 résumés).
def _summaries_optimises(queryset=None):
    queryset = queryset if queryset is not None else Summary.objects.all()
    return queryset.select_related(
        'course',
        'author_user',
        'professeur',
        'professeur__user',
        'professeur__universite',
        'session',
        'session__professeur_fk',
        'session__professeur_fk__user',
        'transcription',
    ).prefetch_related('course__filieres')


def _sessions_optimisees(queryset):
    """Session + relations lues par SessionSerializer, sans N+1."""
    return queryset.select_related(
        'course',
        'professeur_fk__user',
        'professeur_fk__universite',
    ).prefetch_related('summaries', 'transcriptions')


def _sessions_audio_visibles(user):
    """Sessions audio accessibles à l'utilisateur (même règle que la queue).

    Avant, `get_audio_sessions` renvoyait TOUTES les sessions à tout utilisateur
    authentifié : les audios et leurs URLs n'étaient pas isolés par cohorte.
    """
    # Inclure aussi les sessions dont l'audio a été purgé après traitement :
    # sinon elles disparaissent de la file dès que le résumé est généré.
    queryset = Session.objects.filter(
        Q(audio_file__isnull=False) & ~Q(audio_file='')
        | Q(processing_status__in=[
            'summarized', 'transcribed', 'failed', 'cancelled'])
        | Q(summaries__isnull=False)
    ).distinct()

    if not user.is_authenticated or not hasattr(user, 'profile'):
        return Session.objects.none()

    profile = user.profile
    if profile.is_admin:
        return _sessions_optimisees(queryset)

    personnel = Q(course__scope='personal', course__owner=user)
    if profile.groupe == 'ETUDIANT':
        # Suivi audio personnel : un étudiant ne voit que ses propres envois,
        # même sans cohorte renseignée.
        return _sessions_optimisees(queryset.filter(personnel).distinct())

    if not profile.universite or not profile.promotion or not profile.filiere:
        return Session.objects.none()

    partage = Q(
        course__universites=profile.universite,
        course__promotions=profile.promotion,
        course__filieres=profile.filiere,
        course__is_archived=False,
    )
    return _sessions_optimisees(
        queryset.filter(partage | personnel).distinct()
    )


class SummaryPurchasedIdsMixin:
    """Calcule UNE fois les résumés achetés par l'utilisateur.

    Le serializer utilisait `Purchase.exists()` pour CHAQUE résumé. Ici, une
    seule requête fournit l'ensemble des IDs achetés, transmis au serializer
    via `context['purchased_ids']`.
    """

    def get_serializer_context(self):
        context = super().get_serializer_context()
        request = getattr(self, 'request', None)
        if request is not None and request.user.is_authenticated:
            context['purchased_ids'] = set(
                Purchase.objects.filter(
                    user=request.user,
                    status='completed',
                    summary__isnull=False,
                ).values_list('summary_id', flat=True)
            )
        else:
            context['purchased_ids'] = set()
        return context


class CacheCatalogueMixin:
    """Cache des réponses de référentiel (tâche 60, axe 3).

    Les référentiels sont identiques pour tous les utilisateurs. On cache la
    réponse sérialisée complète, avec la query string dans la clé (filtres,
    recherche, ordre). L'en-tête `X-Catalog-Cache` permet de voir HIT/MISS
    avec curl et dans Silk.

    `cache_get_safe` / `cache_set_safe` ne font rien quand le cache est
    désactivé ou Redis indisponible : le comportement normal reprend.
    """

    cache_namespace = 'refs'
    cache_prefix = 'refs'
    cache_timeout = 3600  # 1 heure

    def cache_scope(self, request):
        """Segment qui distingue les réponses partagées.

        `None` pour les référentiels (une seule version pour tous).
        Les listes de cours renvoient `admin` ou la cohorte.
        """
        return None

    def _cle_reponse(self, suffixe):
        parties = [self.cache_namespace, self.cache_prefix]
        scope = self.cache_scope(self.request)
        if scope:
            parties.append(scope)
        parties.append(suffixe)
        return cle_catalogue(*parties)

    def _depuis_cache(self, cle):
        data = cache_get_safe(cle)
        if data is None:
            return None
        response = Response(data)
        response['X-Catalog-Cache'] = 'HIT'
        return response

    def _mettre_en_cache(self, response, cle):
        if response.status_code == 200:
            cache_set_safe(cle, response.data, timeout=self.cache_timeout)
            response['X-Catalog-Cache'] = 'MISS'
        return response

    def list(self, request, *args, **kwargs):
        cle = self._cle_reponse(f'list:{request.get_full_path()}')
        en_cache = self._depuis_cache(cle)
        if en_cache is not None:
            return en_cache
        return self._mettre_en_cache(
            super().list(request, *args, **kwargs), cle
        )

    def retrieve(self, request, *args, **kwargs):
        cle = self._cle_reponse(f'detail:{request.get_full_path()}')
        en_cache = self._depuis_cache(cle)
        if en_cache is not None:
            return en_cache
        return self._mettre_en_cache(
            super().retrieve(request, *args, **kwargs), cle
        )

    def _action_cachee(self, suffixe, callback):
        cle = self._cle_reponse(suffixe)
        en_cache = self._depuis_cache(cle)
        if en_cache is not None:
            return en_cache
        return self._mettre_en_cache(callback(), cle)


# ─── Helper : prix minimum dynamique depuis la base ──────────────────

def get_minimum_resume_price():
    """
    Retourne le prix minimum configuré dans ResumePricingConfig.
    Si aucune config active → valeur par défaut 500.
    Cette fonction est la source unique de vérité pour le seuil de prix.
    """
    try:
        from security.models import ResumePricingConfig
        config = ResumePricingConfig.objects.get(is_active=True)
        return float(config.minimum_resume_price)
    except Exception:
        return 500.00


class CourseListCreateView(CacheCatalogueMixin, generics.ListCreateAPIView):
    # Liste des cours partagée par cohorte (ou par admin).
    cache_namespace = 'courses'
    cache_prefix = 'courses'
    cache_timeout = 600  # 10 minutes

    def cache_scope(self, request):
        """Une clé par admin, sinon une clé par cohorte.

        Si le profil est incomplet, on isole par utilisateur : on ne partage
        jamais une réponse qui pourrait dépendre de lui.
        """
        profile = getattr(request.user, 'profile', None)
        if profile is None:
            return f'user:{request.user.id}'
        if profile.is_admin:
            return 'admin'
        # La liste peut contenir les cours personnels de l'utilisateur : une
        # clé par utilisateur est obligatoire pour ne jamais les partager.
        if not profile.universite or not profile.promotion or not profile.filiere:
            return f'user:{request.user.id}'
        return f'user:{request.user.id}'

    serializer_class = CourseSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_fields = ['filieres', 'universites', 'promotions']
    search_fields = ['nom', 'description']
    ordering_fields = ['nom', 'created_at']
    ordering = ['-created_at']
    pagination_class = CataloguePagination
    permission_classes = [permissions.IsAuthenticated, HasUniversityAccess]
    
    def get_queryset(self):
        """Filtrer les cours selon l'université, promotion et filière de l'utilisateur"""
        if not self.request.user.is_authenticated:
            return Course.objects.none()
        
        if not hasattr(self.request.user, 'profile'):
            return Course.objects.none()
        
        profile = self.request.user.profile
        
        # Admin voit tous les cours
        if profile.is_admin:
            return _courses_optimises()

        personnel = Q(scope='personal', owner=self.request.user)
        if not profile.universite or not profile.promotion or not profile.filiere:
            return _courses_optimises().filter(personnel).distinct()

        partage = Q(
            scope='shared',
            universites=profile.universite,
            promotions=profile.promotion,
            filieres=profile.filiere,
            is_archived=False,
        )
        return _courses_optimises().filter(personnel | partage).distinct()

    @transaction.atomic
    def perform_create(self, serializer):
        """Assigner automatiquement l'université, promotion et filière lors de la création"""
        from django.contrib.auth.models import User

        profile = self.request.user.profile

        # PAS DE DOUBLON DE COURS (règle métier, 2026-10-17).
        #
        # Un cours ne doit pas être créé deux fois. La comparaison ignore la
        # casse et les espaces de bord, et porte sur le PÉRIMÈTRE où un cours a
        # un sens : la même université, la même filière et la même promotion.
        #
        # Ce périmètre n'est pas un détail : sans lui, « Droit civil » ne
        # pourrait plus être créé dans deux filières différentes — ce qui serait
        # faux, et bloquerait des cours légitimes. On refuse donc le doublon
        # réel, pas deux homonymes.
        nom = (serializer.validated_data.get('nom') or '').strip()

        # Sérialiser les créations d'un même utilisateur pour empêcher deux
        # appareils de créer le même cours simultanément.
        User.objects.select_for_update().get(pk=self.request.user.pk)

        # Prompt 3 : un étudiant crée des cours dans son espace personnel ;
        # un CP/ADMIN conserve la création partagée par cohorte.
        est_personnel = profile.groupe not in ('CP', 'ADMIN')
        if nom:
            if est_personnel:
                from .personal import doublon_personnel
                existant = doublon_personnel(self.request.user, nom)
                if existant:
                    raise exceptions.ValidationError({
                        'nom': f'Le cours « {existant.nom} » existe déjà dans '
                               'votre espace personnel.'
                    })
            else:
                doubles = Course.objects.filter(nom__iexact=nom)
                if profile.universite:
                    doubles = doubles.filter(universites=profile.universite)
                if profile.filiere:
                    doubles = doubles.filter(filieres=profile.filiere)
                if profile.promotion:
                    doubles = doubles.filter(promotions=profile.promotion)
                existant = doubles.first()
                if existant:
                    raise exceptions.ValidationError({
                        'nom': f'Le cours « {existant.nom} » existe déjà dans votre '
                               'établissement, pour cette filière et cette promotion.'
                    })

        course = serializer.save(
            # L'AUTEUR, ENREGISTRÉ À LA CRÉATION (2026-10-14) : c'est ce champ
            # que `CanModifyObject` lit désormais pour autoriser la
            # modification/suppression par le créateur. Sans lui, seul un
            # administrateur pouvait supprimer un cours.
            created_by=self.request.user,
            owner=self.request.user if est_personnel else None,
            scope='personal' if est_personnel else 'shared',
            university=profile.universite.nom if profile.universite else '',
            filiere=profile.filiere.nom if profile.filiere else ''
        )
        if not est_personnel:
            if profile.universite:
                course.universites.add(profile.universite)
            if profile.promotion:
                course.promotions.add(profile.promotion)
            if profile.filiere:
                course.filieres.add(profile.filiere)

        # === Mode ONBOARDING uniquement : auto-créer une Dispense si un professeur existe ===
        # Le flag is_onboarding est envoyé par le frontend pendant le parcours de première connexion.
        # Depuis le menu "+" → Créer, is_onboarding est absent/false → aucune Dispense créée.
        is_onboarding = self.request.data.get('is_onboarding', False) in (True, 'true', 'True', 1, '1')
        if is_onboarding and profile.universite and profile.filiere and profile.promotion:
            professeur = Professeur.objects.filter(
                universite=profile.universite,
                filieres=profile.filiere
            ).first()
            if professeur:
                Dispense.objects.get_or_create(
                    professeur=professeur,
                    cours=course,
                    promotion=profile.promotion,
                    defaults={
                        'universite': profile.universite,
                        'filiere': profile.filiere,
                    }
                )
                logger.info(f"🔗 [Onboarding] Dispense auto-créée: Professeur={professeur.id}, Cours={course.id}")



                
class CourseDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = CourseSerializer
    permission_classes = [permissions.IsAuthenticated, HasUniversityAccess, CanModifyObject]

    def destroy(self, request, *args, **kwargs):
        """Tâche 58 — interdire la suppression d'un cours déjà résumé.

        Le contrôle est ici, côté serveur : l'interface Flutter ne peut pas le
        contourner, même par un appel direct à l'API. La réponse 409 porte le
        message exact attendu et un code machine stable.
        """
        instance = self.get_object()
        if instance.summaries.filter(author_type='ai').exists():
            return Response({
                'error': (
                    'Impossible de supprimer ce cours, car un résumé générique '
                    'a déjà été créé pour celui-ci.'
                ),
                'code': 'generic_summary_exists',
            }, status=status.HTTP_409_CONFLICT)

        self.perform_destroy(instance)
        return Response(status=status.HTTP_204_NO_CONTENT)

    def get_queryset(self):
        """Filtrer les cours selon l'université, promotion et filière de l'utilisateur"""
        if not self.request.user.is_authenticated:
            return Course.objects.none()
        
        if not hasattr(self.request.user, 'profile'):
            return Course.objects.none()
        
        profile = self.request.user.profile
        
        # Admin voit tous les cours
        if profile.is_admin:
            return _courses_optimises()

        personnel = Q(scope='personal', owner=self.request.user)
        if not profile.universite or not profile.promotion or not profile.filiere:
            return _courses_optimises().filter(personnel).distinct()

        partage = Q(
            scope='shared',
            universites=profile.universite,
            promotions=profile.promotion,
            filieres=profile.filiere,
            is_archived=False,
        )
        return _courses_optimises().filter(personnel | partage).distinct()


class SessionListCreateView(generics.ListCreateAPIView):
    serializer_class = SessionSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_fields = ['course']
    search_fields = ['professeur']
    ordering_fields = ['date', 'created_at']
    ordering = ['-date']
    permission_classes = [permissions.IsAuthenticated, HasUniversityAccess]
    
    def get_queryset(self):
        """Filtrer les sessions selon l'université, promotion et filière via le cours"""
        if not self.request.user.is_authenticated:
            return Session.objects.none()
        
        if not hasattr(self.request.user, 'profile'):
            return Session.objects.none()
        
        profile = self.request.user.profile
        
        if profile.is_admin:
            return _sessions_optimisees(Session.objects.all())
        
        if not profile.universite or not profile.promotion or not profile.filiere:
            return Session.objects.none()
        
        return _sessions_optimisees(Session.objects.filter(
            course__universites=profile.universite,
            course__promotions=profile.promotion,
            course__filieres=profile.filiere,
            course__is_archived=False,
        )).distinct()


class SessionDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = SessionSerializer
    permission_classes = [permissions.IsAuthenticated, HasUniversityAccess, CanModifyObject]
    
    def get_queryset(self):
        if not self.request.user.is_authenticated:
            return Session.objects.none()
        
        if not hasattr(self.request.user, 'profile'):
            return Session.objects.none()
        
        profile = self.request.user.profile
        
        if profile.is_admin:
            return _sessions_optimisees(Session.objects.all())
        
        personnel = Q(course__scope='personal', course__owner=self.request.user)
        if not profile.universite or not profile.promotion or not profile.filiere:
            return _sessions_optimisees(
                Session.objects.filter(personnel)).distinct()
        partage = Q(
            course__scope='shared',
            course__universites=profile.universite,
            course__promotions=profile.promotion,
            course__filieres=profile.filiere,
            course__is_archived=False,
        )
        return _sessions_optimisees(
            Session.objects.filter(personnel | partage)).distinct()


class SummaryFilter(django_filters.FilterSet):
    """Filtres serveur de la liste des résumés (tâche 60).

    Les filtres de l'écran Flutter étaient appliqués APRÈS avoir téléchargé
    toute la liste. Avec la pagination, ils doivent être exécutés en SQL,
    sinon on ne filtrerait que la page courante.
    """

    professeur_nom = django_filters.CharFilter(method='filter_professeur_nom')
    date_debut = django_filters.DateFilter(
        field_name='created_at', lookup_expr='date__gte'
    )
    date_fin = django_filters.DateFilter(
        field_name='created_at', lookup_expr='date__lte'
    )
    filiere = django_filters.NumberFilter(method='filter_filiere')
    filiere_nom = django_filters.CharFilter(method='filter_filiere_nom')
    # Filtre sur un identifiant numérique : un cours local non présent sur le
    # serveur renvoie une liste vide (200) au lieu d'une erreur de choix.
    course = django_filters.NumberFilter(method='filter_course')

    class Meta:
        model = Summary
        fields = ['course', 'author_type', 'is_free']

    def filter_course(self, queryset, name, value):
        if value is None:
            return queryset
        return queryset.filter(course_id=value)

    def filter_professeur_nom(self, queryset, name, value):
        return queryset.filter(
            Q(professeur__user__first_name__icontains=value) |
            Q(professeur__user__last_name__icontains=value) |
            Q(session__professeur_fk__user__first_name__icontains=value) |
            Q(session__professeur_fk__user__last_name__icontains=value)
        ).distinct()

    def filter_filiere(self, queryset, name, value):
        return queryset.filter(course__filieres__id=value).distinct()

    def filter_filiere_nom(self, queryset, name, value):
        if not value:
            return queryset
        return queryset.filter(
            Q(course__filieres__nom__icontains=value) |
            Q(course__filiere__icontains=value)
        ).distinct()


class SummaryListCreateView(SummaryPurchasedIdsMixin, generics.ListCreateAPIView):
    queryset = Summary.objects.all()
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_class = SummaryFilter
    search_fields = [
        'titre', 'texte_resume', 'course__nom', 'course__filiere',
    ]
    ordering_fields = ['titre', 'prix', 'created_at']
    ordering = ['-created_at']
    pagination_class = CataloguePagination
    permission_classes = [permissions.IsAuthenticated]
    
    def get_serializer_class(self):
        if self.request.method == 'POST':
            return SummaryCreateSerializer
        return SummarySerializer
    
    def get_queryset(self):
        """Filtrer les résumés selon l'université, promotion et filière via le cours"""
        if not self.request.user.is_authenticated:
            return _summaries_optimises(
                Summary.objects.filter(is_free=True)
            )

        if not hasattr(self.request.user, 'profile'):
            return Summary.objects.none()

        profile = self.request.user.profile

        # Admin voit tous les résumés
        if profile.is_admin:
            return _summaries_optimises().distinct()

        # CP voit les résumés de son université/promotion/filière
        # if profile.is_cp:
        #     if not profile.universite or not profile.promotion or not profile.filiere:
        #         return Summary.objects.none()

        #     return Summary.objects.filter(
        #         course__universites=profile.universite,
        #         course__promotions=profile.promotion,
        #         course__filieres=profile.filiere,
        #         is_validated=True
        #     ).distinct()

        # Résumés partagés validés de la cohorte + résumés personnels du user.
        # Une recherche serveur ne doit jamais porter sur un contenu personnel
        # (chiffré ou non) : la recherche personnelle est locale.
        personnel = Q(course__scope='personal', course__owner=self.request.user)
        if self.request.query_params.get('search'):
            personnel = Q(pk__in=[])
        if not profile.universite or not profile.promotion or not profile.filiere:
            return _summaries_optimises(
                Summary.objects.filter(personnel)
            ).distinct()

        partage = Q(
            course__scope='shared',
            course__universites=profile.universite,
            course__promotions=profile.promotion,
            course__filieres=profile.filiere,
            course__is_archived=False,
            is_validated=True,
        )
        return _summaries_optimises(
            Summary.objects.filter(personnel | partage)
        ).distinct()


class SummaryDetailView(SummaryPurchasedIdsMixin, generics.RetrieveUpdateDestroyAPIView):
    serializer_class = SummarySerializer
    permission_classes = [permissions.IsAuthenticated, HasUniversityAccess, CanAccessSummary]
    
    def get_queryset(self):
        """Filtrer les résumés selon l'université, promotion et filière via le cours"""
        if not self.request.user.is_authenticated:
            return Summary.objects.none()
        
        if not hasattr(self.request.user, 'profile'):
            return Summary.objects.none()
        
        profile = self.request.user.profile
        
        if profile.is_admin:
            return _summaries_optimises()

        personnel = Q(course__scope='personal', course__owner=self.request.user)
        if not profile.universite or not profile.promotion or not profile.filiere:
            return _summaries_optimises(
                Summary.objects.filter(personnel)
            ).distinct()

        partage = Q(
            course__scope='shared',
            course__universites=profile.universite,
            course__promotions=profile.promotion,
            course__filieres=profile.filiere,
            course__is_archived=False,
        )
        return _summaries_optimises(
            Summary.objects.filter(personnel | partage)
        ).distinct()

    # ── Règle métier : un résumé DÉJÀ ACHETÉ est intouchable ────────────────
    #
    # Cette vue générique accepte aussi PUT / PATCH / DELETE. Sans les deux
    # gardes ci-dessous, elle offrait un contournement direct aux règles des
    # endpoints dédiés (`validate_summary_view`, `delete_summary_view`) :
    # un simple PATCH {"is_validated": false} invalidait un résumé vendu, et un
    # DELETE le supprimait en cascade AVEC ses lignes d'achat (la trace
    # financière disparaissait).
    #
    # Les règles appliquées sont EXACTEMENT celles des endpoints dédiés :
    # mêmes refus, mêmes messages. Aucun comportement existant n'est retiré —
    # seules ces deux opérations interdites sont désormais bloquées, ici comme
    # là-bas. (L'application n'utilise ni PUT ni PATCH ni DELETE sur cette
    # route : elle passe par `/edit/` et `/delete/`.)
    def _refuser_si_resume_achete(self, summary, action):
        """Lève une 400 si le résumé a une trace d'achat (même critère que
        `delete_summary_view` : tout achat, quel que soit son statut)."""
        if Purchase.objects.filter(summary=summary).exists():
            raise exceptions.ValidationError({
                'error': f'Ce résumé a déjà été acheté : il ne peut plus être {action}.'
            })

    def perform_update(self, serializer):
        summary = serializer.instance
        # `validated_data` ne contient que les champs réellement transmis.
        nouvelle_validation = serializer.validated_data.get(
            'is_validated', summary.is_validated
        )
        # Contrôle sur la TRANSITION validé → invalidé uniquement.
        if summary.is_validated and not nouvelle_validation:
            self._refuser_si_resume_achete(summary, 'invalidé')
        serializer.save()

    def perform_destroy(self, instance):
        # Mêmes règles que `delete_summary_view`.
        if instance.is_validated:
            raise exceptions.ValidationError({
                'error': 'Ce résumé est validé. Invalidez-le d\'abord pour '
                         'pouvoir le supprimer.'
            })
        self._refuser_si_resume_achete(instance, 'supprimé')
        instance.delete()


class SummaryAchetesView(SummaryPurchasedIdsMixin, generics.ListAPIView):
    """Endpoint pour voir les résumés achetés par l'étudiant (statut completed uniquement)"""
    serializer_class = SummarySerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_fields = ['course', 'author_type']
    search_fields = ['titre', 'texte_resume']
    ordering_fields = ['titre', 'prix', 'created_at']
    ordering = ['-created_at']
    permission_classes = [permissions.IsAuthenticated]
    
    def get_queryset(self):
        """Retourner uniquement les résumés avec achats completed pour l'utilisateur"""
        user = self.request.user
        
        # Récupérer les IDs des résumés achetés avec statut 'completed' (exclure abonnements)
        purchased_summary_ids = Purchase.objects.filter(
            user=user,
            status='completed',
            summary__isnull=False
        ).values_list('summary_id', flat=True)
        
        # Résumés du catalogue achetés individuellement (ancien système,
        # conservé) + résumés personnels générés par ce compte : un résumé
        # personnel généré avec un forfait/des heures valides reste acquis à
        # vie, sans achat individuel ni condition de solde.
        achats_partages = Q(
            id__in=purchased_summary_ids,
            course__scope='shared',
            course__is_archived=False,
        )
        personnels = Q(
            course__scope='personal',
            course__owner=user,
        ) & (Q(author_user=user) | Q(author_user__isnull=True))
        return _summaries_optimises(
            Summary.objects.filter(achats_partages | personnels)
        )


class SummaryGratuitsView(SummaryPurchasedIdsMixin, generics.ListAPIView):
    """Endpoint pour voir tous les résumés gratuits"""
    serializer_class = SummarySerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_fields = ['course', 'author_type']
    search_fields = ['titre', 'texte_resume']
    ordering_fields = ['titre', 'created_at']
    ordering = ['-created_at']
    permission_classes = [permissions.IsAuthenticated]

    def get_queryset(self):
        return _summaries_optimises(Summary.objects.filter(is_free=True, course__scope='shared', course__is_archived=False))


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def generate_summary_from_audio(request):
    """
    Endpoint pour générer un résumé à partir d'un fichier audio
    """
    if 'audio_file' not in request.FILES:
        return Response({'error': 'Fichier audio requis'}, status=status.HTTP_400_BAD_REQUEST)
    
    audio_file = request.FILES['audio_file']
    from .audio_validation import valider_upload_audio
    ok_audio, raison_audio, message_audio = valider_upload_audio(audio_file)
    if not ok_audio:
        return Response({'error': message_audio, 'code': 'video_not_allowed'
                         if raison_audio == 'video' else 'audio_format_not_supported'},
                        status=status.HTTP_400_BAD_REQUEST)
    course_id = request.data.get('course_id')
    
    if not course_id:
        return Response({'error': 'ID du cours requis'}, status=status.HTTP_400_BAD_REQUEST)
    
    try:
        course = Course.objects.get(id=course_id)
    except Course.DoesNotExist:
        return Response({'error': 'Cours non trouvé'}, status=status.HTTP_404_NOT_FOUND)
    
    # TODO: Intégrer ici l'API d'IA pour la transcription et génération de résumé
    # Pour l'instant, on retourne un résumé fictif
    
    # Créer une session avec le fichier audio
    session = Session.objects.create(
        course=course,
        date=request.data.get('date', '2024-01-01'),
        professeur=request.data.get('professeur', 'Professeur IA'),
        audio_file=audio_file
    )
    
    # Générer un résumé IA fictif
    summary_text = f"Résumé généré automatiquement pour le cours {course.nom}. " \
                   f"Ce résumé a été créé à partir de l'enregistrement audio de la séance."
    
    summary = Summary.objects.create(
        titre=f"Résumé IA - {course.nom}",
        texte_resume=summary_text,
        course=course,
        session=session,
        author_type='ai',
        is_free=True
    )
    
    # ⚠️ Le context avec la requête est OBLIGATOIRE : sans lui, to_representation()
    # considère l'utilisateur comme non authentifié et tronque texte_resume à
    # 50 caractères (voir SummarySerializer.to_representation).
    return Response(
        SummarySerializer(summary, context={'request': request}).data,
        status=status.HTTP_201_CREATED
    )


# CRUD Views pour Universites
class UniversiteViewSet(CacheCatalogueMixin, viewsets.ModelViewSet):
    cache_prefix = 'universites'
    # Le serializer imbrique filières → promotions : sans prefetch, la liste
    # des universités déclenche un N+1 (36 requêtes pour 5 universités).
    queryset = Universite.objects.prefetch_related('filieres__promotions')
    serializer_class = UniversiteSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    search_fields = ['nom', 'adresse']
    ordering_fields = ['nom', 'created_at']
    ordering = ['nom']
    permission_classes = [permissions.AllowAny]
    
    @action(detail=True, methods=['get'])
    def filieres(self, request, pk=None):
        """Récupère toutes les filières d'une université"""
        return self._action_cachee(
            f'filieres:{request.get_full_path()}',
            lambda: self._filieres_non_cachees(pk),
        )

    def _filieres_non_cachees(self, pk):
        universite = self.get_object()
        filieres = universite.filieres.all()
        serializer = FiliereSerializer(filieres, many=True)
        return Response(serializer.data)
    
    @action(detail=True, methods=['post'])
    def add_filiere(self, request, pk=None):
        """Ajoute une filière à une université"""
        universite = self.get_object()
        filiere_id = request.data.get('filiere_id')
        if not filiere_id:
            return Response(
                {"error": "Le paramètre 'filiere_id' est requis"},
                status=status.HTTP_400_BAD_REQUEST
            )

        try:
            filiere = Filiere.objects.get(id=filiere_id)
            universite.filieres.add(filiere)
            return Response({"status": "Filière ajoutée avec succès"}, status=status.HTTP_201_CREATED)
        except Filiere.DoesNotExist:
            return Response(
                {"error": "Filière non trouvée"},
                status=status.HTTP_404_NOT_FOUND
            )


# CRUD Views pour Filieres
class FiliereViewSet(CacheCatalogueMixin, viewsets.ModelViewSet):
    cache_prefix = 'filieres'
    # `FiliereWithUniversiteSerializer` lit `obj.universites.all()` par filière.
    queryset = Filiere.objects.prefetch_related('universites')
    serializer_class = FiliereWithUniversiteSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    search_fields = ['nom', 'description']
    ordering_fields = ['nom', 'created_at']
    ordering = ['nom']
    permission_classes = [permissions.AllowAny]
    
    @action(detail=True, methods=['get'])
    def promotions(self, request, pk=None):
        """Récupère toutes les promotions d'une filière"""
        return self._action_cachee(
            f'promotions:{request.get_full_path()}',
            lambda: self._promotions_non_cachees(pk),
        )

    def _promotions_non_cachees(self, pk):
        filiere = self.get_object()
        promotions = filiere.promotions.all()
        serializer = PromotionSerializer(promotions, many=True)
        return Response(serializer.data)
    
    @action(detail=True, methods=['post'])
    def add_promotion(self, request, pk=None):
        """Ajoute une promotion à une filière"""
        filiere = self.get_object()
        promotion_id = request.data.get('promotion_id')
        if not promotion_id:
            return Response(
                {"error": "Le paramètre 'promotion_id' est requis"},
                status=status.HTTP_400_BAD_REQUEST
            )

        try:
            promotion = Promotion.objects.get(id=promotion_id)
            filiere.promotions.add(promotion)
            return Response({"status": "Promotion ajoutée avec succès"}, status=status.HTTP_201_CREATED)
        except Promotion.DoesNotExist:
            return Response(
                {"error": "Promotion non trouvée"},
                status=status.HTTP_404_NOT_FOUND
            )


# CRUD Views pour Promotions
class PromotionViewSet(CacheCatalogueMixin, viewsets.ModelViewSet):
    cache_prefix = 'promotions'
    queryset = Promotion.objects.all()
    serializer_class = PromotionSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    search_fields = ['nom']
    filterset_fields = ['annee']
    ordering_fields = ['nom', 'annee', 'created_at']
    ordering = ['nom']
    permission_classes = [permissions.AllowAny]
    
    @action(detail=True, methods=['get'])
    def filieres(self, request, pk=None):
        """Récupère toutes les filières associées à une promotion"""
        return self._action_cachee(
            f'filieres:{request.get_full_path()}',
            lambda: self._filieres_non_cachees(pk),
        )

    def _filieres_non_cachees(self, pk):
        promotion = self.get_object()
        # `FiliereSerializer` imbrique les promotions : on les précharge pour
        # éviter une requête par filière.
        filieres = promotion.filieres.prefetch_related('promotions').all()
        serializer = FiliereSerializer(filieres, many=True)
        return Response(serializer.data)


# CRUD Views pour Services
class ServiceListCreateView(generics.ListCreateAPIView):
    queryset = Service.objects.all()
    serializer_class = ServiceSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    search_fields = ['nom', 'description']
    ordering_fields = ['nom', 'prix', 'created_at']
    ordering = ['nom']
    permission_classes = [permissions.IsAuthenticated]
    
    def get_permissions(self):
        """Seuls les admins peuvent créer/modifier/supprimer des services"""
        if self.request.method in ['POST', 'PUT', 'PATCH', 'DELETE']:
            return [permissions.IsAuthenticated(), permissions.IsAdminUser()]
        return [permissions.IsAuthenticated()]


class ServiceDetailView(generics.RetrieveUpdateDestroyAPIView):
    queryset = Service.objects.all()
    serializer_class = ServiceSerializer
    permission_classes = [permissions.IsAuthenticated]
    
    def get_permissions(self):
        """Seuls les admins peuvent modifier/supprimer des services"""
        if self.request.method in ['PUT', 'PATCH', 'DELETE']:
            return [permissions.IsAuthenticated(), permissions.IsAdminUser()]
        return [permissions.IsAuthenticated()]


# CRUD Views pour Abonnements
class AbonnementListCreateView(generics.ListCreateAPIView):
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_fields = ['service', 'devise']
    search_fields = ['description', 'service__nom']
    ordering_fields = ['date_debut', 'date_fin', 'created_at']
    ordering = ['-created_at']
    permission_classes = [permissions.IsAuthenticated]
    
    def get_queryset(self):
        """Retourner seulement les abonnements de l'utilisateur connecté"""
        return Abonnement.objects.filter(etudiant=self.request.user)
    
    def get_serializer_class(self):
        if self.request.method == 'POST':
            return AbonnementCreateSerializer
        return AbonnementSerializer


class AbonnementDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = AbonnementSerializer
    permission_classes = [permissions.IsAuthenticated]
    
    def get_queryset(self):
        """Retourner seulement les abonnements de l'utilisateur connecté"""
        return Abonnement.objects.filter(etudiant=self.request.user)



@api_view(['POST'])
@authentication_classes([JWTAuthentication])
@permission_classes([permissions.IsAuthenticated])
def create_upload_token(request):
    """Délivre un jeton court, lié au compte et à une clé d'idempotence.

    Utilisé par le moteur de transfert natif (WorkManager/URLSession) et par
    Background Fetch, pour ne jamais persister le jeton d'accès principal.
    """
    idempotence_key = str(request.data.get('idempotence_key') or '').strip()
    if not idempotence_key:
        return Response(
            {'error': 'idempotence_key est requis'},
            status=status.HTTP_400_BAD_REQUEST,
        )
    if len(idempotence_key) > 64:
        return Response(
            {'error': 'idempotence_key est trop long (64 caractères max).'},
            status=status.HTTP_400_BAD_REQUEST,
        )

    token, expires_at = generer_jeton_upload(request.user, idempotence_key)
    return Response(
        {
            'upload_token': token,
            'expires_at': expires_at.isoformat(),
            'idempotence_key': idempotence_key,
        },
        status=status.HTTP_201_CREATED,
    )


@api_view(['POST'])
@authentication_classes([JWTAuthentication, UploadTokenAuthentication])
@permission_classes([permissions.IsAuthenticated])
def upload_audio_session(request):
    """
    Upload d'un enregistrement audio - Stockage uniquement (pas de transcription)
    Sauvegarde le fichier audio et crée une session avec statut EN_ATTENTE.
    La transcription et le résumé seront déclenchés manuellement via process_audio_session.
    """
    # Tâche 78 — jeton d'upload natif : il doit désigner CETTE transaction.
    cle_idempotence_requete = (
        request.data.get('idempotence_key') or ''
    ).strip()
    jeton_upload = verifier_jeton_pour_transfert(
        request, cle_idempotence_requete
    )

    try:
        # Récupérer les données
        course_id = request.data.get('course_id')
        professeur_id = request.data.get('professeur_id')
        summary_title = request.data.get('summary_title', '')
        summary_price = request.data.get('summary_price', '0')
        client_audio_duration = request.data.get('audio_duration', '0')
        audio_file = request.FILES.get('audio_file')
        
        local_course_client_id = (
            request.data.get('local_course_client_id') or ''
        ).strip()
        local_course_nom = (
            request.data.get('local_course_nom') or 'Cours personnel'
        ).strip()
        if not course_id and not local_course_client_id:
            return Response(
                {'error': 'course_id ou local_course_client_id est requis'},
                status=status.HTTP_400_BAD_REQUEST
            )
        
        if not summary_title:
            return Response(
                {'error': 'summary_title (titre du résumé) est requis'}, 
                status=status.HTTP_400_BAD_REQUEST
            )
        
        if not audio_file:
            return Response(
                {'error': 'Fichier audio requis'}, 
                status=status.HTTP_400_BAD_REQUEST
            )

        # Refus strict de toute vidéo (y compris renommée en extension audio).
        from .audio_validation import valider_upload_audio
        ok_audio, raison_audio, message_audio = valider_upload_audio(audio_file)
        if not ok_audio:
            logger.warning(
                "Upload refusé (%s) user=%s fichier=%s content_type=%s",
                raison_audio, request.user.id,
                getattr(audio_file, 'name', '?'),
                getattr(audio_file, 'content_type', '?'))
            return Response({
                'error': message_audio,
                'code': 'video_not_allowed' if raison_audio == 'video'
                        else 'audio_format_not_supported',
            }, status=status.HTTP_400_BAD_REQUEST)
        
        # Vérifier que le cours existe et que l'utilisateur peut y déposer
        # un audio : CP/ADMIN, ou propriétaire d'un cours personnel.
        if local_course_client_id:
            # Cours personnel local : le serveur ne crée qu'un cours
            # temporaire, identifié par le client_id SQLite, supprimé après
            # confirmation de l'archivage local. Prioritaire sur un éventuel
            # course_id (id SQLite d'un brouillon) qui ne désigne pas un cours
            # Django du compte.
            import uuid as _uuid
            try:
                cid = _uuid.UUID(local_course_client_id)
            except ValueError:
                return Response(
                    {'error': 'local_course_client_id invalide'},
                    status=status.HTTP_400_BAD_REQUEST
                )
            # Le client_id peut déjà exister côté serveur pour un AUTRE
            # compte (ancienne donnée locale partagée avant cloisonnement).
            # On ne réutilise jamais le cours d'autrui et on ne provoque pas
            # d'IntegrityError : on crée/réutilise un cours temporaire propre
            # au compte, sans client_id (supprimé après confirm-local).
            existant = Course.objects.filter(client_id=cid).first()
            if existant is not None and existant.owner_id == request.user.id:
                course = existant
            elif existant is not None:
                nom_local = local_course_nom[:200] or 'Cours personnel'
                course = Course.objects.filter(
                    owner=request.user, scope='personal', nom=nom_local,
                    client_id__isnull=True,
                ).first()
                if course is None:
                    course = Course.objects.create(
                        nom=nom_local, filiere='', university='',
                        owner=request.user, scope='personal',
                    )
            else:
                try:
                    course = Course.objects.create(
                        nom=local_course_nom[:200] or 'Cours personnel',
                        filiere='', university='',
                        owner=request.user, scope='personal',
                        client_id=cid,
                    )
                except IntegrityError:
                    # Course créé concurremment : relire uniquement s'il
                    # appartient au compte, sinon cours temporaire sans id.
                    course = Course.objects.filter(
                        client_id=cid, owner=request.user,
                        scope='personal').first()
                    if course is None:
                        course = Course.objects.create(
                            nom=local_course_nom[:200] or 'Cours personnel',
                            filiere='', university='',
                            owner=request.user, scope='personal',
                        )
        elif course_id:
            try:
                course = Course.objects.get(id=course_id)
            except Course.DoesNotExist:
                return Response(
                    {'error': 'Cours introuvable'},
                    status=status.HTTP_404_NOT_FOUND
                )
        else:
            return Response(
                {'error': 'course_id ou local_course_client_id est requis'},
                status=status.HTTP_400_BAD_REQUEST
            )

        profil = request.user.profile
        est_proprietaire_personnel = (
            course.scope == 'personal' and course.owner_id == request.user.id
        )
        if not profil.can_create_summary() and not est_proprietaire_personnel:
            logger.warning(
                "Upload 403 user=%s course_id=%s scope=%s owner=%s "
                "local_client_id=%s",
                request.user.id, course.id, course.scope,
                course.owner_id, local_course_client_id,
            )
            return Response({
                'error': "Vous n'avez pas accès à ce cours."
            }, status=status.HTTP_403_FORBIDDEN)

        # Valider le prix. Un cours personnel n'est pas vendu : le prix 0
        # est autorisé. Le seuil minimal ne s'applique qu'au catalogue partagé.
        try:
            price = float(summary_price)
            if price < 0:
                raise ValueError("Le prix ne peut pas être négatif")
            if course.scope != 'personal':
                min_price = get_minimum_resume_price()
                if price < min_price:
                    return Response({
                        'error': f'Le prix minimum autorisé pour un résumé est de {int(min_price)} FC.'
                    }, status=status.HTTP_400_BAD_REQUEST)
        except (ValueError, TypeError):
            return Response(
                {'error': 'summary_price doit être un nombre valide >= 0'},
                status=status.HTTP_400_BAD_REQUEST
            )

        # Créer la session avec l'enregistrement (statut = pending / EN_ATTENTE)
        from django.utils import timezone
        
        # Auto-résoudre le professeur via Dispense si non fourni (Objectif 7)
        professeur_nom = request.data.get('professeur_nom', '')
        resolved_professeur_fk = professeur_id
        resolved_professeur_text = professeur_nom

        # Université de référence : celle de l'utilisateur connecté (source de
        # vérité). Si le profil n'en a pas (ex. brouillon chargé sans université,
        # cours restauré sans son université), on retombe sur l'universite_id
        # envoyé par le frontend (récupéré depuis le brouillon si disponible).
        universite_id = request.data.get('universite_id')

        if not professeur_id:
            profile = request.user.profile
            reference_universite = profile.universite
            if not reference_universite and universite_id:
                from courses.models import Universite
                try:
                    reference_universite = Universite.objects.get(id=universite_id)
                except Universite.DoesNotExist:
                    reference_universite = None
            if reference_universite and profile.filiere and profile.promotion:
                dispense = Dispense.objects.filter(
                    cours=course,
                    universite=reference_universite,
                    filiere=profile.filiere,
                    promotion=profile.promotion
                ).select_related('professeur__user').first()
                if dispense:
                    resolved_professeur_fk = dispense.professeur.id
                    resolved_professeur_text = (
                        dispense.professeur.user.get_full_name()
                        or dispense.professeur.user.username
                    )
                    logger.info(f"🎓 Professeur auto-résolu via Dispense: {resolved_professeur_text}")
        
        # IDEMPOTENCE (tâche 40, étape C) — AVANT TOUTE CRÉATION.
        #
        # Un envoi de plusieurs mégaoctets peut être coupé par un verrouillage
        # d'écran ou une coupure réseau APRÈS que le serveur a créé la session
        # mais AVANT que l'application n'ait reçu la réponse. L'application
        # rejoue alors la même tentative, avec la MÊME clé : on retrouve ici la
        # session déjà créée et on la renvoie, plutôt que d'en fabriquer une
        # seconde — un doublon que la tâche interdit explicitement.
        cle_idempotence = (request.data.get('idempotence_key') or '').strip()
        if cle_idempotence:
            deja = Session.objects.filter(idempotence_key=cle_idempotence).first()
            if deja:
                logger.info(
                    f"♻️ [Upload] Reprise détectée (clé {cle_idempotence}) : "
                    f"session {deja.id} déjà enregistrée, aucune création."
                )
                if (
                    jeton_upload is not None
                    and jeton_upload.session_id
                    and jeton_upload.session_id != deja.id
                ):
                    raise exceptions.PermissionDenied(
                        "Cette clé d'idempotence appartient à une autre session."
                    )
                marquer_jeton_utilise(jeton_upload, deja)
                return Response({
                    'success': True,
                    'deja_recu': True,
                    'message': 'Cet enregistrement avait déjà été enregistré. '
                               'Aucun doublon n\'a été créé.',
                    'session': {
                        'id': deja.id,
                        'course_name': deja.course.nom,
                        'date': deja.date,
                        'professeur': deja.professeur,
                        'processing_status': deja.processing_status,
                        'audio_duration': deja.audio_duration,
                        'audio_file': deja.audio_file.url if deja.audio_file else None,
                    }
                }, status=status.HTTP_201_CREATED)

        session_data = {
            'course': course.id,
            'date': timezone.now(),
            'professeur': resolved_professeur_text if resolved_professeur_text else '',
            'audio_file': audio_file
        }
        if cle_idempotence:
            session_data['idempotence_key'] = cle_idempotence
        if resolved_professeur_fk:
            session_data['professeur_fk'] = resolved_professeur_fk
        
        serializer = SessionCreateSerializer(data=session_data, context={'request': request})
        if serializer.is_valid():
            session = serializer.save(uploaded_by=request.user)
            # Le serveur a effectivement reçu et enregistré le fichier :
            # le jeton d'upload a rempli son rôle.
            marquer_jeton_utilise(jeton_upload, session)

            # ========================================
            # Calculer la durée réelle de l'audio
            # ========================================
            MAX_AUDIO_DURATION_SECONDS = 10800  # 3 heures
            
            # 1) Durée envoyée par le client (enregistrement ou file picker)
            client_duration_value = 0.0
            try:
                client_duration_value = float(client_audio_duration)
            except (ValueError, TypeError):
                pass

            logger.info(
                f"🎵 [Upload] Durée client: brute='{client_audio_duration}', "
                f"convertie={client_duration_value:.2f}s ({client_duration_value/60:.2f}min)"
            )

            # 2) Lire la durée via mutagen (source la plus fiable)
            server_duration_value = 0.0
            try:
                if session.audio_file and hasattr(session.audio_file, 'path'):
                    import os
                    file_path = session.audio_file.path
                    if os.path.exists(file_path):
                        from mutagen import File as MutagenFile
                        audio_info = MutagenFile(file_path)
                        if audio_info and audio_info.info:
                            server_duration_value = float(audio_info.info.length)
                            logger.info(
                                f"🎵 [Upload] Durée serveur (mutagen): "
                                f"{server_duration_value:.2f}s ({server_duration_value/60:.2f}min)"
                            )
            except Exception as e:
                logger.warning(f"⚠️ Impossible de lire la durée audio via mutagen: {e}")

            # 3) Priorité: mutagen > client
            if server_duration_value > 0:
                audio_duration = server_duration_value
                duration_source = 'mutagen'
            elif client_duration_value > 0:
                audio_duration = client_duration_value
                duration_source = 'client'
            else:
                audio_duration = 0.0
                duration_source = 'inconnu'
            
            logger.info(
                f"🎵 [Upload] Session {session.id} - Durée finale: {audio_duration:.2f}s "
                f"({audio_duration/60:.2f}min) [source: {duration_source}] "
                f"| Limite: {MAX_AUDIO_DURATION_SECONDS}s ({MAX_AUDIO_DURATION_SECONDS//60}min)"
            )
            
            # 4) Validation immédiate de la durée (rejet avant Celery si > limite)
            if audio_duration > MAX_AUDIO_DURATION_SECONDS:
                logger.warning(
                    f"⚠️ [Upload] Session {session.id} rejetée: "
                    f"{audio_duration:.2f}s > {MAX_AUDIO_DURATION_SECONDS}s"
                )
                session.audio_duration = audio_duration
                session.processing_status = 'failed'
                session.error_message = (
                    f'Durée audio trop longue: {int(audio_duration//3600)}h{int((audio_duration%3600)//60):02d}m '
                    f'({int(audio_duration//60)} minutes / {int(audio_duration)}s). '
                    f'Maximum autorisé: 3 heures (180 minutes). [source: {duration_source}]'
                )
                session.save()
                return Response({
                    'success': False,
                    'error': session.error_message
                }, status=status.HTTP_400_BAD_REQUEST)
            
            # Sauvegarder le titre, le prix et la durée sur la session
            session.summary_title = summary_title
            session.summary_price = price
            session.audio_duration = audio_duration
            session.processing_status = 'pending'
            session.save()
            
            logger.info(
                f"✅ Session {session.id} créée avec statut EN_ATTENTE | "
                f"audio_duration={session.audio_duration}s ({session.audio_duration/60:.2f}min) "
                f"[source: {duration_source}]"
            )
            
            # Quota : l'upload personnel déclenche automatiquement le
            # traitement, donc la réservation doit se faire ici aussi.
            summary_usage_id = None
            quota_data = None
            if course.scope == 'personal':
                from .summary_quota import reserver_generation
                quota_ok, quota_data, summary_usage_id = (
                    reserver_generation(request.user, session))
                if not quota_ok:
                    logger.warning(
                        "Upload refusé (quota/crédits) user=%s raison=%s %s",
                        request.user.id, quota_data.get('raison_blocage'),
                        quota_data.get('message_blocage'))
                    try:
                        session.audio_file.delete(save=False)
                    except Exception:
                        pass
                    session.delete()
                    return Response({
                        'error': quota_data.get('message_blocage')
                                 or 'Quota de résumés épuisé.',
                        'quota': quota_data,
                    }, status=status.HTTP_403_FORBIDDEN)

            # 🚀 Lancer la transcription via Celery APRÈS commit de la transaction
            # Ceci évite la race condition où Celery lit audio_duration=0 (valeur par défaut)
            # avant que la durée réelle ne soit sauvegardée en base
            from django.db import transaction
            session_id_for_celery = session.id
            user_id_for_celery = request.user.id
            
            def trigger_celery_task():
                try:
                    from .tasks import process_audio_session_task
                    process_audio_session_task.delay(
                        session_id_for_celery, user_id_for_celery, None,
                        summary_usage_id)
                    logger.info(f"🚀 Tâche Celery lancée pour session {session_id_for_celery} (après commit)")
                except Exception as celery_err:
                    logger.warning(f"⚠️ Celery indisponible, traitement manuel requis: {celery_err}")
                    if summary_usage_id:
                        from .summary_quota import rembourser_generation
                        rembourser_generation(
                            summary_usage_id, 'Celery indisponible')
            
            transaction.on_commit(trigger_celery_task)
            
            return Response({
                'success': True,
                'message': 'Session audio enregistrée avec succès. La transcription et le résumé sont en cours de génération automatiquement.',
                'session': {
                    'id': session.id,
                    'course_id': session.course_id,
                    'course_client_id': session.course.client_id,
                    'course_name': session.course.nom,
                    'date': session.date,
                    'professeur': session.professeur,
                    'processing_status': session.processing_status,
                    'audio_duration': session.audio_duration,
                    'audio_duration_formatted': session.audio_duration_formatted,
                    'audio_file': session.audio_file.url if session.audio_file else None
                }
            }, status=status.HTTP_201_CREATED)
        else:
            return Response(serializer.errors, status=status.HTTP_400_BAD_REQUEST)
            
    except exceptions.APIException:
        # 401/403 du jeton d'upload : laisser DRF répondre correctement,
        # au lieu de les transformer en erreur 500.
        raise
    except Exception as e:
        logger.exception("❌ [Upload] Exception inattendue: %s", e)
        return Response(
            {'error': f'Erreur lors de l\'upload: {str(e)}'},
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def session_by_idempotence_key(request, key):
    """Retrouve une session déjà reçue à partir de sa clé d'idempotence.

    Tâche 58 : après une coupure, un verrouillage ou un redémarrage, le client
    demande d'abord si le serveur a déjà reçu l'audio. Si oui, il supprime le
    brouillon local SANS renvoyer le fichier — donc sans doublon et sans
    retransférer plusieurs mégaoctets.

    La clé est générée aléatoirement côté application et n'est pas devinable ;
    l'authentification reste exigée.
    """
    cle = (key or '').strip()
    if not cle:
        return Response(
            {'found': False, 'error': 'Clé d\'idempotence vide'},
            status=status.HTTP_400_BAD_REQUEST,
        )

    session = Session.objects.filter(
        idempotence_key=cle, course__is_archived=False,
    ).select_related('course').first()

    if session is None:
        return Response(
            {'found': False},
            status=status.HTTP_404_NOT_FOUND,
        )

    return Response({
        'found': True,
        'session': {
            'id': session.id,
            'course_name': session.course.nom,
            'date': session.date,
            'professeur': session.professeur,
            'processing_status': session.processing_status,
            'audio_duration': session.audio_duration,
            'audio_file': session.audio_file.url if session.audio_file else None,
        },
    }, status=status.HTTP_200_OK)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_audio_sessions(request):
    """
    🔥 AMÉLIORÉ: Récupère les sessions audio avec informations détaillées
    """
    try:
        # Sessions accessibles à l'utilisateur, avec les relations préchargées.
        sessions = _sessions_audio_visibles(request.user).order_by('-created_at')
        
        # Enrichir les données avec les informations audio
        from .audio_processing import audio_processor
        
        sessions_data = []
        for session in sessions:
            # Sérialiser la session de base
            session_serializer = SessionSerializer(session, context={'request': request})
            session_data = session_serializer.data
            
            # Ajouter les informations audio détaillées
            audio_info = audio_processor.get_audio_info_for_session(session)
            session_data['audio_info'] = audio_info
            
            # Ajouter les résumés liés à cette session
            related_summaries = session.summaries.all()
            session_data['related_summaries'] = [
                {
                    'id': summary.id,
                    'titre': summary.titre,
                    'author_type': summary.author_type,
                    'is_ai_generated': summary.author_type == 'ai',
                    'created_at': summary.created_at
                }
                for summary in related_summaries
            ]
            
            sessions_data.append(session_data)
        
        return Response({
            'success': True,
            'count': len(sessions_data),
            'sessions': sessions_data
        })
        
    except Exception as e:
        return Response(
            {'error': f'Erreur lors de la récupération: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def process_audio_session(request, session_id):
    """
    🔥 NOUVEAU: Traite manuellement une session audio pour générer un résumé
    Gère les statuts de traitement et permet de relancer les sessions en échec
    Filtré par université/promotion/filière de l'utilisateur
    """
    from django.utils import timezone
    
    try:
        profile = request.user.profile
        
        # Filtrage strict par université/promotion/filière via le cours
        if profile.is_admin:
            session = Session.objects.get(id=session_id)
        else:
            acces = Q(course__scope='personal', course__owner=request.user)
            if profile.groupe != 'ETUDIANT':
                acces |= Q(
                    course__universites=profile.universite,
                    course__promotions=profile.promotion,
                    course__filieres=profile.filiere,
                    course__is_archived=False,
                )
            session = Session.objects.filter(
                Q(id=session_id) & acces
            ).distinct().get()
        # Vérifier la durée de l'audio (max 3 heures = 10800 secondes)
        MAX_AUDIO_DURATION_SECONDS = 10800
        raw_duration = session.audio_duration or 0
        duration_seconds = float(raw_duration)
        duration_minutes = duration_seconds / 60.0
        logger.info(
            f"🎵 [Process] Session {session_id} - durée brute: {raw_duration}, "
            f"secondes: {duration_seconds:.2f}s, minutes: {duration_minutes:.2f}min, "
            f"limite: {MAX_AUDIO_DURATION_SECONDS}s ({MAX_AUDIO_DURATION_SECONDS // 60}min)"
        )

        if duration_seconds > MAX_AUDIO_DURATION_SECONDS:
            session.processing_status = 'failed'
            session.error_message = (
                f'Durée audio trop longue: {int(duration_seconds//3600)}h{int((duration_seconds%3600)//60):02d}m '
                f'({duration_minutes:.1f} minutes / {duration_seconds:.0f}s). '
                f'Maximum autorisé: 3 heures (180 minutes).'
            )
            session.save()
            logger.warning(
                f"⚠️ [Process] Session {session_id} rejetée: "
                f"{duration_seconds:.2f}s > {MAX_AUDIO_DURATION_SECONDS}s"
            )
            return Response({
                'success': False,
                'error': session.error_message
            }, status=status.HTTP_400_BAD_REQUEST)
        
        # Quota de génération pour un cours personnel (gratuit puis abonnement).
        summary_usage_id = None
        quota_snapshot_data = None
        if session.course.scope == 'personal':
            from .summary_quota import reserver_generation
            quota_ok, quota_snapshot_data, summary_usage_id = (
                reserver_generation(request.user, session))
            if not quota_ok:
                return Response({
                    'error': quota_snapshot_data.get('message_blocage')
                             or 'Quota de résumés épuisé.',
                    'quota': quota_snapshot_data,
                }, status=status.HTTP_403_FORBIDDEN)

        # Étape 4 E2EE : un cours personnel exige une clé publique éphémère.
        # Le résultat IA sera chiffré pour le client et jamais stocké en clair.
        e2ee_job = None
        e2ee_job_id = None
        cle_ephemere = (request.data.get('ephemeral_public_key') or '').strip()
        from django.conf import settings as django_settings
        if (getattr(django_settings, 'E2EE_ENABLED', False)
                and session.course.scope == 'personal'
                and not cle_ephemere):
            return Response({
                'error': 'Une clé publique éphémère est obligatoire pour un cours personnel.'
            }, status=status.HTTP_400_BAD_REQUEST)
        if cle_ephemere:
            from django.conf import settings as django_settings
            if not getattr(django_settings, 'E2EE_ENABLED', False):
                return Response({
                    'error': "Le chiffrement de bout en bout n'est pas activé."
                }, status=status.HTTP_503_SERVICE_UNAVAILABLE)
            if session.course.scope != 'personal':
                return Response({
                    'error': 'La clé éphémère est réservée aux cours personnels'
                }, status=status.HTTP_400_BAD_REQUEST)
            from users.e2ee_jobs import creer_job
            e2ee_job, erreur_job = creer_job(request.user, session, cle_ephemere)
            if erreur_job:
                return Response({'error': erreur_job},
                                status=status.HTTP_400_BAD_REQUEST)
            e2ee_job_id = str(e2ee_job.job_id)

        # Mettre à jour le statut en "pending"
        session.processing_status = 'pending'
        session.submitted_at = timezone.now()
        session.error_message = None
        session.save()
        
        logger.info(
            f"🎵 [Process] Session {session_id} lancée en arrière-plan | "
            f"audio_duration={duration_seconds:.2f}s ({duration_minutes:.1f}min)"
        )
        
        # 🚀 Lancer via Celery en arrière-plan (APRÈS commit)
        from django.db import transaction
        session_id_for_celery = session.id
        user_id_for_celery = request.user.id
        
        def trigger_celery_process():
            try:
                from .tasks import process_audio_session_task
                process_audio_session_task.delay(
                    session_id_for_celery, user_id_for_celery, e2ee_job_id,
                    summary_usage_id)
                logger.info(f"🚀 [Process] Tâche Celery lancée pour session {session_id_for_celery}")
            except Exception as celery_err:
                logger.warning(f"⚠️ [Process] Celery indisponible: {celery_err}")
                if e2ee_job is not None:
                    from users.e2ee_jobs import echouer_job
                    echouer_job(e2ee_job, 'Celery indisponible')
                if summary_usage_id:
                    from .summary_quota import rembourser_generation
                    rembourser_generation(summary_usage_id, 'Celery indisponible')
        
        transaction.on_commit(trigger_celery_process)
        
        return Response({
            'success': True,
            'message': 'Traitement lancé en arrière-plan. La transcription et le résumé seront générés automatiquement.',
            'session_id': session.id,
            'processing_status': 'pending',
            **({'e2ee_job_id': e2ee_job_id} if e2ee_job_id else {}),
            **({'quota': quota_snapshot_data} if quota_snapshot_data else {}),
        })
            
    except Session.DoesNotExist:
        return Response(
            {'error': 'Session non trouvée'}, 
            status=status.HTTP_404_NOT_FOUND
        )
    except Exception as e:
        # En cas d'erreur, mettre à jour le statut
        try:
            session = Session.objects.get(id=session_id)
            session.processing_status = 'failed'
            session.error_message = f'Erreur serveur: {str(e)}'
            session.save()
        except:
            pass
        
        return Response(
            {'error': f'Erreur lors du traitement: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def retry_failed_session(request, session_id):
    """
    🔥 Relance le traitement d'une session en échec via Celery (arrière-plan).
    Le traitement est asynchrone pour éviter le timeout HTTP sur les longs audios.
    Filtré par université/promotion/filière de l'utilisateur.
    """
    from django.utils import timezone
    from django.db import transaction
    
    try:
        profile = request.user.profile
        
        # Filtrage strict par université/promotion/filière via le cours
        if profile.is_admin:
            session = Session.objects.get(id=session_id)
        else:
            acces = Q(course__scope='personal', course__owner=request.user)
            if profile.groupe != 'ETUDIANT':
                acces |= Q(
                    course__universites=profile.universite,
                    course__promotions=profile.promotion,
                    course__filieres=profile.filiere,
                    course__is_archived=False,
                )
            session = Session.objects.filter(
                Q(id=session_id) & acces
            ).distinct().get()

        # Vérifier que la session est en échec ou en statut intermédiaire (transcrit mais résumé échoué)
        if session.processing_status not in ('failed', 'transcribed'):
            return Response({
                'success': False,
                'error': f'Cette session n\'est pas en échec (statut actuel: {session.processing_status})'
            }, status=status.HTTP_400_BAD_REQUEST)
        
        previous_status = session.processing_status
        
        # 🔧 Corriger la durée si elle semble incorrecte (0 ou non définie)
        # Ceci répare les sessions uploadées avec l'ancien code qui avait un bug de durée
        import os
        duration_fixed = False
        if session.audio_file and (not session.audio_duration or session.audio_duration <= 0):
            try:
                file_path = session.audio_file.path if hasattr(session.audio_file, 'path') else None
                if file_path and os.path.exists(file_path):
                    from mutagen import File as MutagenFile
                    audio_info = MutagenFile(file_path)
                    if audio_info and audio_info.info:
                        session.audio_duration = float(audio_info.info.length)
                        duration_fixed = True
                        logger.info(
                            f"🔧 [Retry] Durée corrigée via mutagen: {session.audio_duration:.2f}s "
                            f"({session.audio_duration/60:.1f}min)"
                        )
            except Exception as e:
                logger.warning(f"⚠️ [Retry] Impossible de re-lire la durée: {e}")
        
        summary_usage_id = None
        if session.course.scope == 'personal':
            from .summary_quota import reserver_generation
            quota_ok, quota_snap, summary_usage_id = reserver_generation(
                request.user, session)
            if not quota_ok:
                return Response({
                    'error': quota_snap.get('message_blocage')
                             or 'Quota de résumés épuisé.',
                    'quota': quota_snap,
                }, status=status.HTTP_403_FORBIDDEN)

        # Réinitialiser le statut pour relancer
        session.processing_status = 'pending'
        session.error_message = None
        session.submitted_at = timezone.now()
        session.save()
        
        logger.info(
            f"🔄 [Retry] Session {session_id} réinitialisée (était: {previous_status}) | "
            f"audio_duration={session.audio_duration}s ({session.audio_duration/60:.1f}min)"
            f"{' [durée corrigée]' if duration_fixed else ''}"
        )
        
        # 🚀 Lancer via Celery en arrière-plan (APRÈS commit)
        # Si la transcription existait déjà → relancer juste le résumé
        # Sinon → relancer tout le pipeline
        session_id_for_celery = session.id
        user_id_for_celery = request.user.id
        was_transcribed = previous_status == 'transcribed'
        
        def trigger_celery_retry():
            try:
                if was_transcribed:
                    # Transcription déjà OK → relancer uniquement le résumé
                    from .tasks import generate_summary_task
                    generate_summary_task.delay(
                        session_id_for_celery, user_id_for_celery,
                        summary_usage_id)
                    logger.info(f"🚀 [Retry] Tâche résumé seul lancée pour session {session_id_for_celery}")
                else:
                    # Échec complet → relancer tout le pipeline
                    from .tasks import process_audio_session_task
                    process_audio_session_task.delay(
                        session_id_for_celery, user_id_for_celery, None,
                        summary_usage_id)
                    logger.info(f"🚀 [Retry] Tâche complète lancée pour session {session_id_for_celery}")
            except Exception as celery_err:
                logger.warning(f"⚠️ [Retry] Celery indisponible: {celery_err}")
                if summary_usage_id:
                    from .summary_quota import rembourser_generation
                    rembourser_generation(
                        summary_usage_id, 'Celery indisponible')
        
        transaction.on_commit(trigger_celery_retry)
        
        retry_type = 'résumé uniquement' if was_transcribed else 'transcription + résumé'
        return Response({
            'success': True,
            'message': f'Session relancée en arrière-plan ({retry_type}). Le traitement est en cours.',
            'session_id': session.id,
            'processing_status': 'pending',
            'retry_type': 'summary_only' if was_transcribed else 'full'
        })
            
    except Session.DoesNotExist:
        return Response(
            {'error': 'Session non trouvée'}, 
            status=status.HTTP_404_NOT_FOUND
        )
    except Exception as e:
        try:
            session = Session.objects.get(id=session_id)
            session.processing_status = 'failed'
            session.error_message = f'Erreur lors de la relance: {str(e)}'
            session.save()
        except:
            pass
        
        return Response(
            {'error': f'Erreur lors de la relance: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


# DÉLAI MAXIMAL SANS PROGRESSION AVANT DE DÉCLARER UNE TRANSCRIPTION EN ÉCHEC
# (tâche 42, §1). Constante explicite : c'est un choix métier, pas un détail —
# une transcription qui n'a pas bougé depuis dix minutes est considérée comme
# bloquée, et l'utilisateur peut la relancer (route `retry_failed_session`).
DELAI_MAX_TRANSCRIPTION_SANS_PROGRESSION = 10  # minutes


def _delai_max_sans_progression(duree_audio):
    """Délai d'inactivité toléré, adapté à la durée de l'audio.

    Une transcription (Deepgram) et un résumé (DeepSeek) d'un cours de 90
    minutes peuvent dépasser largement dix minutes sans qu'aucun nouvel état ne
    soit enregistré. Le watchdog de dix minutes marquait alors « échoué » un
    traitement encore actif — d'où les sessions longues qui « ne marchaient pas
    toujours ». On ajoute donc à la marge de base la durée de l'audio, bornée à
    3 heures (limite métier).
    """
    from datetime import timedelta

    marge = timedelta(
        minutes=DELAI_MAX_TRANSCRIPTION_SANS_PROGRESSION
    )
    duree = duree_audio or 0
    try:
        duree = float(duree)
    except (TypeError, ValueError):
        duree = 0
    if duree > 0:
        marge += timedelta(seconds=min(duree, 10800))
    return marge


def _expirer_transcriptions_bloquees(base_queryset):
    """Passe en ÉCHEC les transcriptions réellement bloquées.

    DISTINGUER UN TRAITEMENT BLOQUÉ D'UN TRAITEMENT ACTIF : une session ne sort
    de `pending`/`processing` qu'en atteignant un nouvel état (`transcribed`,
    `summarized`) ou `failed`. On mesure donc le temps écoulé depuis
    `updated_at` — mis à jour à chaque changement d'étape par le worker — et on
    tolère, en plus de la marge de base, la durée réelle de l'audio (voir
    `_delai_max_sans_progression`). Une transcription de 90 minutes n'est donc
    plus déclarée morte au bout de 10 minutes.

    POURQUOI À LA LECTURE, et non par une tâche planifiée : le seul instant où
    cet état importe est celui où la file est consultée. Le marquage y est donc
    immédiat et ne dépend pas de Celery beat. Le défaut est borné (`[:500]`) :
    on ne bloque pas la requête sur un arriéré anormal.

    `update()` n'est pas utilisable sur le queryset fourni : il porte un
    `distinct()` (filtrage par relations plusieurs-à-plusieurs). On passe donc
    par les identifiants.
    """
    from datetime import timedelta
    # `timezone` n'est importé que LOCALEMENT dans la vue d'upload : sans cet
    # import, le helper levait « name 'timezone' is not defined » et la file
    # entière répondait une erreur. L'import est donc fait ici, au plus près de
    # son usage, comme ailleurs dans ce fichier.
    from django.utils import timezone

    maintenant = timezone.now()
    seuil_minimal = maintenant - timedelta(
        minutes=DELAI_MAX_TRANSCRIPTION_SANS_PROGRESSION)
    candidates = base_queryset.filter(
        processing_status__in=['pending', 'processing'],
        updated_at__lt=seuil_minimal,
    ).values_list('id', 'audio_duration', 'updated_at')[:500]

    ids = [
        session_id
        for session_id, duree_audio, derniere_maj in candidates
        if derniere_maj
        and maintenant - derniere_maj > _delai_max_sans_progression(duree_audio)
    ]
    if not ids:
        return 0
    return Session.objects.filter(id__in=ids).update(
        processing_status='failed',
        error_message=(
            "Traitement interrompu : aucune progression depuis un délai "
            "anormal (délai adapté à la durée de l'audio). "
            "Vous pouvez relancer la transcription."
        ),
    )


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_sessions_queue(request):
    """
    🔥 NOUVEAU: Récupère la file d'attente des sessions avec leurs statuts
    Filtré par université/promotion/filière de l'utilisateur
    """
    try:
        # Filtrage par cohorte + relations préchargées (même règle que
        # l'audio détaillé). L'admin voit toutes les sessions.
        base_queryset = _sessions_audio_visibles(request.user)

        # EXPIRATION DES TRANSCRIPTIONS BLOQUÉES (tâche 42, §1). Faite AVANT les
        # statistiques : l'échec doit déjà être compté quand la file s'affiche.
        expirees = _expirer_transcriptions_bloquees(base_queryset)
        if expirees:
            logger.info(
                "⏱️ %s transcription(s) expirée(s) après %s minutes sans progression.",
                expirees, DELAI_MAX_TRANSCRIPTION_SANS_PROGRESSION)

        # Filtrer par statut si spécifié
        status_filter = request.query_params.get('status', None)
        
        queryset = base_queryset
        
        if status_filter:
            queryset = queryset.filter(processing_status=status_filter)
        
        # Ordonner par date de création décroissante
        queryset = queryset.order_by('-created_at')
        
        from .serializers import SessionSerializer
        serializer = SessionSerializer(queryset, many=True)
        
        # Statistiques en UNE requête (au lieu de 6 COUNT).
        stats = base_queryset.aggregate(
            total=Count('id', distinct=True),
            pending=Count('id', filter=Q(processing_status='pending'), distinct=True),
            processing=Count('id', filter=Q(processing_status='processing'), distinct=True),
            transcribed=Count('id', filter=Q(processing_status='transcribed'), distinct=True),
            summarized=Count('id', filter=Q(processing_status='summarized'), distinct=True),
            failed=Count('id', filter=Q(processing_status='failed'), distinct=True),
        )
        
        return Response({
            'success': True,
            'sessions': serializer.data,
            'stats': stats
        })

    except Exception as e:
        logger.exception(
            "Erreur lors de la récupération de la file audio: %s", e,
        )
        return Response(
            {'error': f'Erreur lors de la récupération: {str(e)}'},
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['DELETE'])
@permission_classes([permissions.IsAuthenticated])
def supprimer_session_audio(request, session_id):
    """Supprime un audio de la file d'attente (tâche 42, §2).

    SEULEMENT « EN ATTENTE » OU « ÉCHEC ». Une transcription en cours ne doit pas
    être supprimée sous les pieds du traitement — on ne saurait plus quel
    résultat rattacher à quoi — et un enregistrement déjà traité porte un résumé
    qui se détruirait d'un geste mal placé.

    PÉRIMÈTRE IDENTIQUE À LA FILE : la session doit appartenir à l'université,
    la promotion et la filière du demandeur (ou l'utilisateur être administrateur).
    Une session invisible dans la file ne peut pas être supprimée par son
    identifiant.

    LE FICHIER EST SUPPRIMÉ AVANT LA LIGNE : dans l'autre ordre, une erreur
    laisserait un fichier orphelin sur le disque, sans plus rien pour le
    désigner. Un fichier déjà absent n'empêche pas la suppression.
    """
    try:
        profile = request.user.profile
    except Exception:
        return Response({'error': 'Profil introuvable.'},
                        status=status.HTTP_403_FORBIDDEN)

    base = Session.objects.all()
    if not profile.is_admin:
        acces = Q(course__scope='personal', course__owner=request.user)
        if profile.groupe != 'ETUDIANT':
            acces |= Q(
                course__universites=profile.universite,
                course__promotions=profile.promotion,
                course__filieres=profile.filiere,
            )
        base = base.filter(acces)
    session = base.filter(id=session_id).distinct().first()

    if session is None:
        return Response({'error': 'Enregistrement introuvable.'},
                        status=status.HTTP_404_NOT_FOUND)

    if session.processing_status == 'processing':
        return Response({
            'error': "Arrêtez d'abord le traitement avant de supprimer cet "
                     "enregistrement."
        }, status=status.HTTP_400_BAD_REQUEST)

    if (session.course.scope != 'personal'
            and session.processing_status not in ('pending', 'failed', 'cancelled')):
        return Response({
            'error': "Cet enregistrement du catalogue partagé ne peut être "
                     "supprimé qu'en attente, en échec ou annulé."
        }, status=status.HTTP_400_BAD_REQUEST)

    try:
        if session.audio_file:
            session.audio_file.delete(save=False)
    except Exception as erreur:
        # Le fichier a peut-être déjà disparu du disque : la ligne, elle, doit
        # pouvoir partir. On le signale sans bloquer.
        logger.warning("⚠️ Fichier audio non supprimé (session %s) : %s",
                       session.id, erreur)

    session.delete()
    return Response({
        'success': True,
        'message': "Enregistrement supprimé.",
    }, status=status.HTTP_200_OK)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_audio_file(request, session_id):
    """
    🔥 AMÉLIORÉ: Sert le fichier audio pour lecture dans l'app
    Filtré par université/promotion/filière de l'utilisateur
    """
    try:
        profile = request.user.profile
        
        # Filtrage strict par université/promotion/filière via le cours
        if profile.is_admin:
            session = Session.objects.get(id=session_id)
        else:
            acces = Q(course__scope='personal', course__owner=request.user)
            if profile.groupe != 'ETUDIANT':
                acces |= Q(
                    course__universites=profile.universite,
                    course__promotions=profile.promotion,
                    course__filieres=profile.filiere,
                    course__is_archived=False,
                )
            session = Session.objects.filter(
                Q(id=session_id) & acces
            ).distinct().get()
        if not session.audio_file:
            return Response(
                {'error': 'Aucun fichier audio pour cette session'}, 
                status=status.HTTP_404_NOT_FOUND
            )
        
        # Vérifier si le fichier existe physiquement
        file_exists = False
        file_size = 0
        try:
            if hasattr(session.audio_file, 'path'):
                file_exists = os.path.exists(session.audio_file.path)
                if file_exists:
                    file_size = os.path.getsize(session.audio_file.path)
            elif hasattr(session.audio_file, 'size'):
                file_size = session.audio_file.size
                file_exists = file_size > 0
        except:
            pass
        
        # URL signée courte : le fichier direct n'est plus exposé sans preuve
        # d'autorisation dans le parcours applicatif.
        from django.core import signing
        token = signing.TimestampSigner().sign(str(session.id))
        audio_url = request.build_absolute_uri(
            f'/api/courses/sessions/{session.id}/serve-audio/?token={token}')
        
        # Retourner les informations complètes
        return Response({
            'success': True,
            'audio_url': audio_url,
            'file_info': {
                'name': session.audio_file.name,
                'size': file_size,
                'size_mb': round(file_size / (1024 * 1024), 2) if file_size else 0,
                'exists': file_exists,
                'course': session.course.nom,
                'professor': session.professeur,
                'date': session.date,
                'session_id': session_id
            },
            'playback_info': {
                'mime_type': mimetypes.guess_type(session.audio_file.name)[0] or 'audio/wav',
                'supports_streaming': True,
                'cors_enabled': True
            }
        })
        
    except Session.DoesNotExist:
        return Response(
            {'error': 'Session non trouvée'}, 
            status=status.HTTP_404_NOT_FOUND
        )
    except Exception:
        logger.exception("Erreur lecture métadonnées audio session=%s", session_id)
        return Response(
            {'error': 'Erreur interne du serveur'},
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['GET'])
def serve_audio_file(request, session_id):
    """
    🔥 NOUVEAU: Sert directement le fichier audio (sans authentification pour les tests)
    """
    try:
        session = Session.objects.get(
            id=session_id, course__is_archived=False,
        )

        from django.core import signing
        token = request.query_params.get('token') or ''
        try:
            if signing.TimestampSigner().unsign(
                    token, max_age=3600) != str(session.id):
                raise signing.BadSignature('session')
        except (signing.BadSignature, signing.SignatureExpired):
            return HttpResponse('Lien audio invalide ou expiré', status=403)

        if not session.audio_file:
            raise Http404("Fichier audio non trouvé")
        
        # Servir le fichier directement
        try:
            if hasattr(session.audio_file, 'path') and os.path.exists(session.audio_file.path):
                response = FileResponse(
                    open(session.audio_file.path, 'rb'),
                    content_type=mimetypes.guess_type(session.audio_file.name)[0] or 'audio/wav'
                )
                response['Content-Disposition'] = f'inline; filename="{os.path.basename(session.audio_file.name)}"'
                response['Accept-Ranges'] = 'bytes'
                response['Access-Control-Allow-Origin'] = '*'
                return response
            else:
                raise Http404("Fichier physique non trouvé")
                
        except Exception:
            logger.exception("Erreur lecture fichier audio session=%s", session_id)
            return HttpResponse("Erreur interne du serveur", status=500)
        
    except Session.DoesNotExist:
        raise Http404("Session non trouvée")
    except Exception:
        logger.exception("Erreur service audio session=%s", session_id)
        return HttpResponse("Erreur interne du serveur", status=500)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_audio_processing_stats(request):
    """
    🔥 NOUVEAU: Statistiques de traitement audio
    """
    try:
        from .audio_processing import audio_processor
        stats = audio_processor.get_processing_stats()
        
        return Response({
            'success': True,
            'stats': stats
        })
        
    except Exception as e:
        return Response(
            {'error': f'Erreur lors de la récupération des statistiques: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def batch_process_audio_sessions(request):
    """
    🔥 NOUVEAU: Traite plusieurs sessions audio en lot
    """
    try:
        session_ids = request.data.get('session_ids', [])
        
        if not session_ids:
            return Response(
                {'error': 'Aucun ID de session fourni'}, 
                status=status.HTTP_400_BAD_REQUEST
            )
        
        from .audio_processing import audio_processor
        results = audio_processor.batch_process_sessions(session_ids)
        
        return Response({
            'success': True,
            'processed_count': len(results),
            'results': results
        })
        
    except Exception as e:
        return Response(
            {'error': f'Erreur lors du traitement en lot: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def auto_process_pending_sessions(request):
    """
    🔥 NOUVEAU: Traite automatiquement toutes les sessions en attente
    """
    try:
        from .audio_processing import audio_processor
        result = audio_processor.auto_process_pending_sessions()
        
        if result['success']:
            return Response({
                'success': True,
                'message': f'{result["processed_count"]} sessions traitées automatiquement',
                'processed_count': result['processed_count'],
                'results': result['results']
            })
        else:
            return Response(
                {'error': result['error']}, 
                status=status.HTTP_500_INTERNAL_SERVER_ERROR
            )
        
    except Exception as e:
        return Response(
            {'error': f'Erreur lors du traitement automatique: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def cleanup_old_audio_files(request):
    """
    🔥 NOUVEAU: Nettoie les anciens fichiers audio
    """
    try:
        days_old = request.data.get('days_old', 30)
        
        from .audio_processing import audio_processor
        result = audio_processor.cleanup_old_audio_files(days_old)
        
        if result['success']:
            return Response({
                'success': True,
                'message': result['message'],
                'cleaned_count': result['cleaned_count']
            })
        else:
            return Response(
                {'error': result['error']}, 
                status=status.HTTP_500_INTERNAL_SERVER_ERROR
            )
        
    except Exception as e:
        return Response(
            {'error': f'Erreur lors du nettoyage: {str(e)}'}, 
            status=status.HTTP_500_INTERNAL_SERVER_ERROR
        )


class ProfesseurListView(generics.ListAPIView):
    """
    🔥 NOUVEAU: Endpoint pour lister les professeurs actifs
    Filtrage par université et filière de l'utilisateur connecté
    """
    serializer_class = ProfesseurSerializer
    filter_backends = [DjangoFilterBackend, SearchFilter, OrderingFilter]
    filterset_fields = ['universite', 'filieres', 'is_active']
    search_fields = ['user__first_name', 'user__last_name', 'specialite']
    ordering_fields = ['user__last_name', 'created_at']
    ordering = ['user__last_name']
    permission_classes = [permissions.IsAuthenticated]
    
    def get_queryset(self):
        """Filtrer les professeurs par université/filière de l'utilisateur"""
        try:
            user = self.request.user
            queryset = Professeur.objects.filter(is_active=True)

            if not (hasattr(user, 'profile') and user.profile):
                logger.info("🔍 Aucun profil trouvé, retour de liste vide")
                return Professeur.objects.none()

            profile = user.profile

            # Filtrer par université
            if profile.universite:
                queryset = queryset.filter(universite=profile.universite)
                logger.info(f"🔍 Professeurs filtrés par université: {profile.universite}")
            else:
                logger.info("🔍 Aucune université dans le profil, retour de liste vide")
                return Professeur.objects.none()

            # Filtrer par filière si disponible
            if profile.filiere:
                queryset = queryset.filter(filieres=profile.filiere)
                logger.info(f"🔍 Professeurs filtrés par filière: {profile.filiere}")

            return queryset.select_related('user', 'universite').prefetch_related('filieres').distinct()
        except Exception as e:
            logger.error(f"❌ Erreur dans ProfesseurListView.get_queryset: {e}")
            return Professeur.objects.none()


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def validate_summary_view(request, summary_id):
    """
    Valide ou invalide un résumé (accessible uniquement aux CP et Admin)
    """
    try:
        # Vérifier les permissions
        if not hasattr(request.user, 'profile') or not request.user.profile.can_create_summary():
            return Response({
                'error': 'Permission refusée. Seuls les CP et Admin peuvent valider les résumés.'
            }, status=status.HTTP_403_FORBIDDEN)
        
        summary = get_object_or_404(Summary, id=summary_id)
        if getattr(summary, 'scope', 'shared') == 'personal':
            return Response({
                'error': 'Un résumé personnel ne passe pas par la validation CP.'
            }, status=status.HTTP_400_BAD_REQUEST)
        is_validated = request.data.get('is_validated', False)
        was_validated = summary.is_validated

        # ── Règle métier : un résumé DÉJÀ ACHETÉ ne peut plus être invalidé ──
        # Retirer la validation d'un résumé vendu le retirerait de la
        # circulation pour les étudiants qui l'ont payé.
        #
        # Le critère de protection est volontairement le MÊME que celui de la
        # suppression (delete_summary_view ci-dessous) : toute trace d'achat,
        # quel que soit le statut du paiement. Deux notions différentes de
        # « acheté » dans le même module seraient une source d'incohérence
        # (suppression refusée mais invalidation acceptée sur le même résumé).
        #
        # Contrôle sur la TRANSITION (validé → invalidé) uniquement : une
        # demande de validation, ou un appel qui ne change rien, garde
        # exactement le comportement d'avant.
        if was_validated and not is_validated:
            if Purchase.objects.filter(summary=summary).exists():
                logger.warning(
                    f"⛔ Invalidation refusée : résumé {summary_id} déjà acheté "
                    f"(demandée par {request.user.username})"
                )
                return Response({
                    'error': 'Ce résumé a déjà été acheté : il ne peut plus être invalidé.'
                }, status=status.HTTP_400_BAD_REQUEST)

        # Mettre à jour le statut de validation
        summary.is_validated = is_validated
        summary.save()
        
        action = "validé" if is_validated else "invalidé"
        logger.info(f"Résumé {summary_id} {action} par {request.user.username}")

        # Envoyer une notification push aux étudiants ciblés lors de la validation
        if is_validated and not was_validated:
            try:
                from notifications.tasks import (
                    create_and_send_notification,
                    notify_summary_validated_cp,
                )
                course = summary.course

                # 1. Confirmation personnelle au CP qui valide. Elle ne dépend
                #    pas du ciblage de cohorte : le CP doit toujours savoir que
                #    son action a réussi.
                notify_summary_validated_cp.apply_async(
                    kwargs={
                        'summary_id': summary.id,
                        'cp_user_id': request.user.id,
                    },
                    countdown=1,
                )

                # 2. Diffusion aux étudiants de la cohorte. `sender_id` garantit
                #    que le CP reçoit aussi cette publication, même si son profil
                #    ne correspond pas aux identifiants de ciblage du cours.
                create_and_send_notification.apply_async(kwargs={
                    'title': '📚 Nouveau résumé disponible',
                    'body': f'Le résumé « {summary.titre} » du cours {course.nom} est maintenant disponible.',
                    'notification_type': 'summary_validated',
                    'universite_id': course.universites.values_list('id', flat=True).first(),
                    'filiere_id': course.filieres.values_list('id', flat=True).first(),
                    'promotion_id': course.promotions.values_list('id', flat=True).first(),
                    'summary_id': summary.id,
                    'course_id': course.id,
                    'sender_id': request.user.id,
                }, countdown=3)
                logger.info(
                    f"🔔 Notifications planifiées pour le résumé {summary_id} "
                    f"(confirmation CP + diffusion étudiants)"
                )
            except Exception as notif_err:
                logger.warning(f"⚠️ Notification non envoyée (non bloquant): {notif_err}")
        
        return Response({
            'message': f'Résumé {action} avec succès',
            'summary_id': summary.id,
            'is_validated': summary.is_validated,
            'title': summary.titre
        }, status=status.HTTP_200_OK)
        
    except Summary.DoesNotExist:
        return Response({
            'error': 'Résumé introuvable'
        }, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur validation résumé: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['PUT'])
@permission_classes([permissions.IsAuthenticated])
def edit_summary_view(request, summary_id):
    """
    Modifie un résumé (accessible uniquement aux CP et Admin)
    """
    try:
        # Vérifier les permissions
        if not hasattr(request.user, 'profile') or not request.user.profile.can_create_summary():
            return Response({
                'error': 'Permission refusée. Seuls les CP et Admin peuvent modifier les résumés.'
            }, status=status.HTTP_403_FORBIDDEN)
        
        summary = get_object_or_404(Summary, id=summary_id)
        
        # Mettre à jour les champs modifiables
        if 'titre' in request.data:
            summary.titre = request.data['titre']
        
        if 'texte_resume' in request.data:
            summary.texte_resume = request.data['texte_resume']
        
        if 'prix' in request.data:
            try:
                price = float(request.data['prix'])
                if price < 0:
                    return Response({
                        'error': 'Le prix ne peut pas être négatif'
                    }, status=status.HTTP_400_BAD_REQUEST)
                min_price = get_minimum_resume_price()
                if price < min_price:
                    return Response({
                        'error': f'Le prix minimum autorisé pour un résumé est de {int(min_price)} FC.'
                    }, status=status.HTTP_400_BAD_REQUEST)
                summary.prix = price
            except (ValueError, TypeError):
                return Response({
                    'error': 'Le prix doit être un nombre valide'
                }, status=status.HTTP_400_BAD_REQUEST)
        
        # Aucun résumé ne peut être gratuit - forcer is_free à False
        summary.is_free = False
        
        # Si c'est une modification manuelle par un CP, marquer comme validé
        if summary.author_type == 'cp':
            summary.is_validated = True
        
        summary.save()
        
        logger.info(f"Résumé {summary_id} modifié par {request.user.username}")
        
        return Response({
            'message': 'Résumé modifié avec succès',
            'summary': {
                'id': summary.id,
                'titre': summary.titre,
                'texte_resume': summary.texte_resume,
                'prix': float(summary.prix),
                'is_free': summary.is_free,
                'is_validated': summary.is_validated,
                'author_type': summary.author_type
            }
        }, status=status.HTTP_200_OK)
        
    except Summary.DoesNotExist:
        return Response({
            'error': 'Résumé introuvable'
        }, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur modification résumé: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['DELETE'])
@permission_classes([permissions.IsAuthenticated])
def delete_summary_view(request, summary_id):
    """
    Supprime un résumé ENCORE EN ATTENTE DE VALIDATION (CP et Admin uniquement).

    Règles :
    - Un résumé déjà validé/publié n'est JAMAIS supprimable (comportement existant
      conservé : on demande de l'invalider d'abord si c'est volontaire).
    - Un résumé lié à un achat est protégé : on ne détruit pas une trace
      financière, même si le résumé n'est pas validé.
    - Les données liées (exercices QCM, PDF) sont nettoyées pour éviter
      toute référence orpheline.
    """
    from django.db import transaction
    from .models import Exercise

    try:
        # Vérifier les permissions
        if not hasattr(request.user, 'profile') or not request.user.profile.can_create_summary():
            return Response({
                'error': 'Permission refusée. Seuls les CP et Admin peuvent supprimer les résumés.'
            }, status=status.HTTP_403_FORBIDDEN)

        summary = get_object_or_404(Summary, id=summary_id)

        # Un résumé validé est publié : on ne le supprime pas ici.
        # (Pour le retirer de la circulation, le CP doit d'abord l'invalider.)
        if summary.is_validated:
            return Response({
                'error': 'Ce résumé est validé. Invalidez-le d\'abord pour pouvoir le supprimer.'
            }, status=status.HTTP_400_BAD_REQUEST)

        # Protéger les données liées non destructibles
        achats = Purchase.objects.filter(summary=summary)
        if achats.exists():
            return Response({
                'error': 'Ce résumé est lié à un ou plusieurs achats et ne peut pas être supprimé.'
            }, status=status.HTTP_400_BAD_REQUEST)

        titre = summary.titre
        pdf_file = summary.pdf_file
        nb_exercices = Exercise.objects.filter(summary=summary).count()

        with transaction.atomic():
            # Les exercices QCM pointent vers le résumé en CASCADE : on les
            # supprime explicitement pour que le nettoyage soit visible et
            # loggé plutôt que silencieux.
            if nb_exercices:
                Exercise.objects.filter(summary=summary).delete()

            summary.delete()

        # Supprimer le fichier PDF associé sur le disque (après le commit)
        if pdf_file:
            try:
                pdf_file.delete(save=False)
            except Exception as pdf_err:
                logger.warning(f"⚠️ PDF non supprimé pour le résumé {summary_id}: {pdf_err}")

        logger.info(
            f"🗑️ Résumé {summary_id} « {titre} » supprimé par {request.user.username} "
            f"({nb_exercices} exercice(s) lié(s) supprimé(s))"
        )

        return Response({
            'message': 'Résumé supprimé avec succès',
            'summary_id': summary_id,
            'title': titre,
            'deleted_exercises': nb_exercices,
        }, status=status.HTTP_200_OK)

    except Http404:
        # get_object_or_404 : ne pas transformer le 404 en 500
        return Response({
            'error': 'Résumé introuvable'
        }, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur suppression résumé: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_summaries_for_validation_view(request):
    """
    Récupère la liste des résumés à valider (pour les CP et Admin)

    Query params optionnels :
      - search (str)
      - is_validated (true/false) : filtre serveur pour les onglets
      - page / page_size : pagination opt-in (sans eux, liste complète)
    """
    try:
        # Vérifier les permissions
        if not hasattr(request.user, 'profile') or not request.user.profile.can_create_summary():
            return Response({
                'error': 'Permission refusée. Seuls les CP et Admin peuvent accéder à cette fonctionnalité.'
            }, status=status.HTTP_403_FORBIDDEN)
        
        # Récupérer les paramètres de recherche
        search_query = request.query_params.get('search', '').strip()
        
        # Récupérer les résumés: CP voit les résumés de sa université/filière/promotion, ADMIN voit tout
        summaries = Summary.objects.select_related('course', 'author_user', 'professeur', 'professeur__user').all().order_by('-created_at')
        
        profile = request.user.profile
        groupe = profile.groupe.upper() if hasattr(request.user, 'profile') else ''
        
        from django.db.models import Q
        
        if groupe == 'CP':
            summaries = summaries.filter(
                Q(author_user=request.user) |
                Q(
                    course__universites=profile.universite,
                    course__promotions=profile.promotion,
                    course__filieres=profile.filiere
                )
            ).distinct()
            
        # Appliquer la recherche si présente
        if search_query:
            summaries = summaries.filter(
                Q(titre__icontains=search_query) |
                Q(course__nom__icontains=search_query) |
                Q(professeur__user__first_name__icontains=search_query) |
                Q(professeur__user__last_name__icontains=search_query) |
                Q(professeur__specialite__icontains=search_query)
            ).distinct()

        # Filtre serveur des onglets (all / validated / pending). Sans ce
        # paramètre, le comportement historique est conservé : tout est renvoyé.
        # Les compteurs des onglets restent calculés sur l'ensemble accessible
        # (et filtré par la recherche), pas sur l'onglet courant.
        summaries_base = summaries
        is_validated_param = request.query_params.get('is_validated', '').strip().lower()
        if is_validated_param in ('true', '1'):
            summaries = summaries.filter(is_validated=True)
        elif is_validated_param in ('false', '0'):
            summaries = summaries.filter(is_validated=False)

        # Pagination opt-in : les compteurs (total/validés/en attente) portent
        # toujours sur l'ensemble filtré, pas seulement sur la page renvoyée.
        total_count = validated_count = pending_count = None
        page = page_size = None
        if 'page' in request.query_params or 'page_size' in request.query_params:
            try:
                page = max(1, int(request.query_params.get('page', 1)))
                page_size = min(100, max(1, int(request.query_params.get('page_size', 50))))
            except (TypeError, ValueError):
                return Response(
                    {'error': 'Paramètres de pagination invalides'},
                    status=status.HTTP_400_BAD_REQUEST
                )
            # Un seul aggregate : évite deux COUNT supplémentaires. Calculé
            # sur `summaries_base` pour que les onglets gardent leurs
            # compteurs globaux même quand un onglet est sélectionné.
            counts = summaries_base.aggregate(
                total_count=Count('id', distinct=True),
                validated_count=Count('id', filter=Q(is_validated=True), distinct=True),
            )
            total_count = counts['total_count']
            validated_count = counts['validated_count']
            pending_count = total_count - validated_count
            start = (page - 1) * page_size
            summaries = list(summaries[start:start + page_size])
        else:
            summaries = list(summaries)

        # Résumés déjà achetés : le CP ne pouvait pas le savoir, alors que le
        # backend refuse (à raison) de les invalider ou de les supprimer. On le
        # lui expose pour que les boutons concernés soient bloqués dans l'UI au
        # lieu d'échouer après coup.
        #
        # Champ AJOUTÉ à la réponse : aucun champ existant n'est modifié ni
        # retiré. Une seule requête pour la page renvoyée (pas de N+1).
        ids_achetes = set(
            Purchase.objects.filter(summary_id__in=[s.id for s in summaries])
            .values_list('summary_id', flat=True)
        )

        summaries_data = []
        for summary in summaries:
            summaries_data.append({
                'id': summary.id,
                'titre': summary.titre,
                'texte_resume': summary.texte_resume,
                'course_name': summary.course.nom,
                'author_type': summary.author_type,
                'author_name': summary.author_user.get_full_name() if summary.author_user else 'Inconnu',
                'is_validated': summary.is_validated,
                'created_at': summary.created_at.isoformat(),
                'updated_at': summary.updated_at.isoformat(),
                'prix': float(summary.prix),
                'is_free': summary.is_free,
                # Règle métier : un résumé acheté ne peut plus être invalidé
                # ni supprimé (cf. validate_summary_view / delete_summary_view).
                'has_purchases': summary.id in ids_achetes
            })
        
        if total_count is None:
            if is_validated_param in ('true', '1', 'false', '0'):
                # Un onglet est filtré : les compteurs restent globaux.
                counts = summaries_base.aggregate(
                    total_count=Count('id', distinct=True),
                    validated_count=Count('id', filter=Q(is_validated=True), distinct=True),
                )
                total_count = counts['total_count']
                validated_count = counts['validated_count']
            else:
                total_count = len(summaries_data)
                validated_count = sum(1 for s in summaries_data if s['is_validated'])
            pending_count = total_count - validated_count

        payload = {
            'summaries': summaries_data,
            'total_count': total_count,
            'validated_count': validated_count,
            'pending_count': pending_count,
        }
        if page is not None:
            payload.update({
                'page': page,
                'page_size': page_size,
                'total_pages': (total_count + page_size - 1) // page_size,
                'has_more': page * page_size < total_count,
            })
        return Response(payload, status=status.HTTP_200_OK)
        
    except Exception as e:
        logger.error(f"Erreur récupération résumés validation: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


# ============================================================
# ONBOARDING — Parcours de première utilisation (Objectif 1)
# ============================================================

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def onboarding_status_view(request):
    """
    Vérifie si l'utilisateur CP doit faire l'onboarding.

    SOURCE DE VÉRITÉ UNIQUE : le champ cp_onboarding_completed.
    AUCUNE requête sur les tables d'association (professeur/cours/session/résumé)
    pour décider — le champ est mis à jour exclusivement par le backend
    quand l'onboarding est entièrement terminé.

    Les 'steps' sont conservés uniquement pour l'affichage, pas pour la décision.
    """
    try:
        user = request.user
        if not hasattr(user, 'profile'):
            return Response({'error': 'Profil non trouvé'}, status=404)

        profile = user.profile

        cp_onboarding_completed = profile.cp_onboarding_completed

        # Décision basée UNIQUEMENT sur le champ
        is_first_use = not cp_onboarding_completed

        # Steps (affichage uniquement — optionnel)
        has_professeur = Professeur.objects.filter(
            universite=profile.universite
        ).exists() if profile.universite else False

        has_course = Course.objects.filter(
            universites=profile.universite,
            filieres=profile.filiere,
            promotions=profile.promotion
        ).exists() if (profile.universite and profile.filiere and profile.promotion) else False

        return Response({
            'is_first_use': is_first_use,
            'steps': {
                'has_professeur': has_professeur,
                'has_course': has_course,
                'has_session': False,
                'has_summary': False,
            },
            'cp_onboarding_completed': cp_onboarding_completed,
            'groupe': profile.groupe,
        })

    except Exception as e:
        logger.error(f"Erreur onboarding_status: {e}")
        return Response({'error': str(e)}, status=500)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def complete_cp_onboarding_view(request):
    """
    Termine l'onboarding CP de manière ATOMIQUE (prévention des doublons).

    Crée en UNE seule transaction :
      1. le professeur (User + UserProfile + Professeur) ;
      2. le cours (associé à l'université/filière/promotion du CP) ;
      3. l'association Professeur ↔ Cours (Dispense) ;
      4. marque l'onboarding CP comme terminé.

    Si une étape échoue, la transaction est annulée → AUCUNE création
    partielle n'est conservée. Un CP qui abandonne l'onboarding avant ce
    point ne laisse donc rien en base (pas de doublon à la reprise).
    """
    from django.db import transaction
    from django.contrib.auth.models import User
    from users.models import UserProfile

    try:
        profile = request.user.profile

        if profile.groupe not in ['CP', 'ADMIN']:
            return Response({
                'error': 'Seul un CP peut valider cet onboarding.'
            }, status=status.HTTP_403_FORBIDDEN)

        # Idempotence (barrière définitive côté backend) : si l'onboarding est
        # déjà finalisé, on ne recrée RIEN. Un double clic sur « Finaliser » ou
        # un écran d'onboarding resté dans la pile de navigation ne doit jamais
        # dupliquer professeur/cours ni réinitialiser l'état.
        if profile.cp_onboarding_completed:
            logger.info(
                f"ℹ️ [Onboarding CP] Déjà finalisé pour "
                f"{profile.user.username} — aucun re-traitement."
            )
            return Response({
                'success': True,
                'message': 'Onboarding CP déjà terminé.',
            }, status=status.HTTP_200_OK)

        if not (profile.universite and profile.filiere and profile.promotion):
            return Response({
                'error': 'Profil incomplet (université/filière/promotion).'
            }, status=status.HTTP_400_BAD_REQUEST)

        professeur_nom = request.data.get('professeur_nom', '').strip()
        professeur_telephone = request.data.get('professeur_telephone', '').strip()
        professeur_specialite = request.data.get('professeur_specialite', '').strip()
        cours_nom = request.data.get('cours_nom', '').strip()
        cours_description = request.data.get('cours_description', '').strip()

        if not professeur_nom or not cours_nom:
            return Response({
                'error': 'professeur_nom et cours_nom sont requis.'
            }, status=status.HTTP_400_BAD_REQUEST)

        with transaction.atomic():
            # ── 1. Professeur ──────────────────────────────────────────────
            import re
            base_username = re.sub(r'[^a-zA-Z0-9]', '', professeur_nom.lower())[:20]
            username = base_username
            counter = 1
            while User.objects.filter(username=username).exists():
                username = f"{base_username}{counter}"
                counter += 1

            prof_user = User.objects.create(
                username=username,
                first_name=professeur_nom.split()[0] if ' ' in professeur_nom else professeur_nom,
                last_name=' '.join(professeur_nom.split()[1:]) if ' ' in professeur_nom else '',
                email=f"{username}@resumeplus.local",
                is_active=True,
            )
            prof_user.set_password(User.objects.make_random_password())
            prof_user.save()

            UserProfile.objects.get_or_create(
                user=prof_user,
                defaults={
                    'groupe': 'Prof',
                    'phone': professeur_telephone,
                    'universite': profile.universite,
                    'filiere': profile.filiere,
                    'promotion': profile.promotion,
                }
            )

            professeur = Professeur.objects.create(
                user=prof_user,
                telephone=professeur_telephone,
                specialite=professeur_specialite,
                universite=profile.universite,
            )
            if profile.filiere:
                professeur.filieres.add(profile.filiere)

            # ── 2. Cours ───────────────────────────────────────────────────
            course = Course.objects.create(
                nom=cours_nom,
                description=cours_description or None,
                university=profile.universite.nom if profile.universite else '',
                filiere=profile.filiere.nom if profile.filiere else '',
            )
            if profile.universite:
                course.universites.add(profile.universite)
            if profile.promotion:
                course.promotions.add(profile.promotion)
            if profile.filiere:
                course.filieres.add(profile.filiere)

            # ── 3. Dispense (association Professeur ↔ Cours) ──────────────
            Dispense.objects.get_or_create(
                professeur=professeur,
                cours=course,
                promotion=profile.promotion,
                defaults={
                    'universite': profile.universite,
                    'filiere': profile.filiere,
                }
            )

            # ── 4. Onboarding terminé (source de vérité) ──────────────────
            profile.cp_onboarding_completed = True
            profile.save()

        logger.info(
            f"✅ [Onboarding CP] Atomique terminé — prof={professeur.id}, "
            f"cours={course.id} pour {profile.user.username}"
        )
        return Response({
            'success': True,
            'message': 'Onboarding CP terminé avec succès.',
            'professeur_id': professeur.id,
            'cours_id': course.id,
        }, status=status.HTTP_200_OK)

    except Exception as e:
        logger.error(f"Erreur complete_cp_onboarding atomique: {e}")
        return Response({'error': str(e)}, status=500)


# ============================================================
# PROFESSEUR — Création simplifiée (Objectif 2)
# ============================================================

@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def create_professeur_simple_view(request):
    """
    Création simplifiée d'un professeur.

    Deux modes de fonctionnement :
    - Mode ONBOARDING (is_onboarding=True) : crée automatiquement une Dispense
      si un cours existe déjà. Utilisé pendant le parcours de première connexion.
    - Mode GESTION (is_onboarding=False ou absent) : crée UNIQUEMENT le professeur.
      Aucune association Dispense créée. Utilisé depuis le menu "+" → Créer.

    L'utilisateur renseigne uniquement : nom_complet, telephone, specialite.
    Le backend crée automatiquement le User Django et le Professeur,
    en associant l'université de l'utilisateur connecté.
    """
    try:
        user = request.user
        if not hasattr(user, 'profile') or not user.profile.universite:
            return Response({
                'error': 'Votre profil ne contient pas d\'université. Contactez un administrateur.'
            }, status=400)

        profile = user.profile
        nom_complet = request.data.get('nom_complet', '').strip()
        telephone = request.data.get('telephone', '').strip()
        specialite = request.data.get('specialite', '').strip()
        is_onboarding = request.data.get('is_onboarding', False) in (True, 'true', 'True', 1, '1')

        if not nom_complet:
            return Response({'error': 'Le nom complet est requis.'}, status=400)

        import re
        base_username = re.sub(r'[^a-zA-Z0-9]', '', nom_complet.lower())[:20]
        username = base_username
        counter = 1
        while User.objects.filter(username=username).exists():
            username = f"{base_username}{counter}"
            counter += 1

        prof_user = User.objects.create(
            username=username,
            first_name=nom_complet.split()[0] if ' ' in nom_complet else nom_complet,
            last_name=' '.join(nom_complet.split()[1:]) if ' ' in nom_complet else '',
            email=f"{username}@resumeplus.local",
            is_active=True,
        )
        prof_user.set_password(User.objects.make_random_password())
        prof_user.save()

        from users.models import UserProfile
        UserProfile.objects.get_or_create(
            user=prof_user,
            defaults={
                'groupe': 'Prof',
                'phone': telephone,
                'universite': profile.universite,
                'filiere': profile.filiere,
                'promotion': profile.promotion,
            }
        )

        professeur = Professeur.objects.create(
            user=prof_user,
            telephone=telephone,
            specialite=specialite,
            universite=profile.universite,
        )

        if profile.filiere:
            professeur.filieres.add(profile.filiere)

        # === Mode ONBOARDING : auto-créer une Dispense si un cours existe déjà ===
        if is_onboarding and profile.universite and profile.filiere and profile.promotion:
            cours = Course.objects.filter(
                universites=profile.universite,
                filieres=profile.filiere,
                promotions=profile.promotion
            ).first()
            if cours:
                Dispense.objects.get_or_create(
                    professeur=professeur,
                    cours=cours,
                    promotion=profile.promotion,
                    defaults={
                        'universite': profile.universite,
                        'filiere': profile.filiere,
                    }
                )
                logger.info(f"🔗 [Onboarding] Dispense auto-créée: Professeur={professeur.id}, Cours={cours.id}")

        serializer = ProfesseurSerializer(professeur)
        return Response({
            'message': 'Professeur créé avec succès.',
            'professeur': serializer.data,
        }, status=201)

    except Exception as e:
        logger.error(f"Erreur création professeur simplifié: {e}")
        return Response({'error': str(e)}, status=500)




# ============================================================
# DISPENSE — Création automatique (Objectif 5)
# ============================================================

@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def create_dispense_view(request):
    """
    Crée une dispense (liaison professeur-cours).
    Utilisé après la création du premier professeur et du premier cours.
    """
    try:
        user = request.user
        if not hasattr(user, 'profile'):
            return Response({'error': 'Profil non trouvé'}, status=404)

        profile = user.profile
        professeur_id = request.data.get('professeur_id')
        cours_id = request.data.get('cours_id')

        if not professeur_id or not cours_id:
            return Response({'error': 'professeur_id et cours_id sont requis.'}, status=400)

        professeur = get_object_or_404(Professeur, id=professeur_id)
        cours = get_object_or_404(Course, id=cours_id)

        if not profile.universite or not profile.filiere or not profile.promotion:
            return Response({'error': 'Profil incomplet (université/filière/promotion).'}, status=400)

        dispense, created = Dispense.objects.get_or_create(
            professeur=professeur,
            cours=cours,
            promotion=profile.promotion,
            defaults={
                'universite': profile.universite,
                'filiere': profile.filiere,
            }
        )

        if created:
            logger.info(f"Dispense créée: {dispense}")
            return Response({
                'message': 'Dispense créée avec succès.',
                'dispense_id': dispense.id,
                'created': True,
            }, status=201)
        else:
            return Response({
                'message': 'Cette dispense existe déjà.',
                'dispense_id': dispense.id,
                'created': False,
            })

    except Exception as e:
        logger.error(f"Erreur création dispense: {e}")
        return Response({'error': str(e)}, status=500)


# ============================================================
# PROFESSEUR — Suppression (CRUD Écran Création)
# ============================================================

@api_view(['DELETE'])
@permission_classes([permissions.IsAuthenticated])
def delete_professeur_view(request, professeur_id):
    """Supprime un professeur appartenant à l'université de l'utilisateur connecté."""
    try:
        profile = request.user.profile
        if not profile.universite:
            return Response({'error': 'Profil incomplet'}, status=400)
        professeur = get_object_or_404(Professeur, id=professeur_id, universite=profile.universite)
        professeur.delete()
        return Response({'message': 'Professeur supprimé.'}, status=200)
    except Exception as e:
        logger.error(f"Erreur suppression professeur: {e}")
        return Response({'error': str(e)}, status=500)


# ============================================================
# DISPENSE — Liste + Suppression (CRUD Écran Association)
# ============================================================

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def list_dispenses_view(request):
    """Liste les dispenses du contexte académique de l'utilisateur connecté.

    Query params optionnels : `page` / `page_size` (pagination opt-in).
    Sans eux, la réponse reste la liste complète (rétrocompatible).
    """
    try:
        paginated = 'page' in request.query_params or 'page_size' in request.query_params
        page = page_size = None
        if paginated:
            try:
                page = max(1, int(request.query_params.get('page', 1)))
                page_size = min(100, max(1, int(request.query_params.get('page_size', 50))))
            except (TypeError, ValueError):
                return Response(
                    {'error': 'Paramètres de pagination invalides'},
                    status=status.HTTP_400_BAD_REQUEST
                )

        profile = request.user.profile
        if not profile.universite or not profile.filiere or not profile.promotion:
            if paginated:
                return Response({
                    'results': [], 'total': 0, 'page': page,
                    'page_size': page_size, 'total_pages': 0, 'has_more': False,
                }, status=200)
            return Response([], status=200)

        dispenses = Dispense.objects.filter(
            universite=profile.universite,
            filiere=profile.filiere,
            promotion=profile.promotion,
        ).select_related('professeur__user', 'cours').order_by('-created_at')

        total = None
        if paginated:
            total = dispenses.count()
            start = (page - 1) * page_size
            dispenses = dispenses[start:start + page_size]

        data = [
            {
                'id': d.id,
                'professeur_id': d.professeur.id,
                'professeur_name': d.professeur.user.get_full_name() or d.professeur.user.username,
                'professeur_specialite': d.professeur.specialite or '',
                'cours_id': d.cours.id,
                'cours_nom': d.cours.nom,
                'cours_filiere': d.cours.filiere,
            }
            for d in dispenses
        ]

        if total is not None:
            return Response({
                'results': data,
                'total': total,
                'page': page,
                'page_size': page_size,
                'total_pages': (total + page_size - 1) // page_size,
                'has_more': page * page_size < total,
            }, status=200)

        return Response(data, status=200)
    except Exception as e:
        logger.error(f"Erreur liste dispenses: {e}")
        return Response({'error': str(e)}, status=500)


@api_view(['DELETE'])
@permission_classes([permissions.IsAuthenticated])
def delete_dispense_view(request, dispense_id):
    """Supprime une dispense appartenant au contexte académique de l'utilisateur."""
    try:
        profile = request.user.profile
        if not profile.universite or not profile.filiere or not profile.promotion:
            return Response({'error': 'Profil incomplet'}, status=400)
        dispense = get_object_or_404(
            Dispense, id=dispense_id,
            universite=profile.universite,
            filiere=profile.filiere,
            promotion=profile.promotion,
        )
        dispense.delete()
        return Response({'message': 'Association supprimée.'}, status=200)
    except Exception as e:
        logger.error(f"Erreur suppression dispense: {e}")
        return Response({'error': str(e)}, status=500)


# ============================================================
# RESOLVE PROFESSOR — Récupération automatique (Objectif 7)
# ============================================================

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def resolve_professor_view(request):
    """
    Recherche automatique du professeur associé à un cours
    via la table Dispense, en fonction du contexte académique de l'utilisateur.
    """
    course_id = request.query_params.get('course_id')
    if not course_id:
        return Response({'error': 'course_id requis'}, status=400)

    try:
        course = Course.objects.get(id=course_id)
    except Course.DoesNotExist:
        return Response({'error': 'Cours introuvable'}, status=404)

    profile = request.user.profile
    if not profile.universite or not profile.filiere or not profile.promotion:
        return Response({'found': False, 'professor': None})

    dispense = Dispense.objects.filter(
        cours=course,
        universite=profile.universite,
        filiere=profile.filiere,
        promotion=profile.promotion
    ).select_related('professeur__user').first()

    if dispense:
        prof = dispense.professeur
        return Response({
            'found': True,
            'professor': {
                'id': prof.id,
                'name': prof.user.get_full_name() or prof.user.username,
                'professeur_fk': prof.id,
            }
        })
    return Response({'found': False, 'professor': None})

@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def cancel_audio_session(request, session_id):
    """Annule un traitement encore en attente, en cours ou transcrit.

    Le statut est écrit sous verrou ; la tâche Celery vérifie ce statut avant
    de finaliser et ne peut donc pas produire un résumé après l'annulation.
    Le quota réservé est remboursé.
    """
    from django.db import transaction
    try:
        profile = request.user.profile
    except Exception:
        return Response({'error': 'Profil introuvable.'}, status=403)

    with transaction.atomic():
        acces = Q(course__scope='personal', course__owner=request.user)
        if profile.is_admin:
            acces = Q()
        elif profile.groupe != 'ETUDIANT':
            acces |= Q(
                course__universites=profile.universite,
                course__promotions=profile.promotion,
                course__filieres=profile.filiere,
                course__is_archived=False,
            )
        # PostgreSQL interdit FOR UPDATE avec DISTINCT (jointures M2M de la
        # cohorte). On résout d'abord l'identifiant accessible, puis on pose
        # le verrou sur la seule ligne Session.
        sid = Session.objects.filter(
            Q(id=session_id) & acces).values_list('id', flat=True).distinct().first()
        if sid is None:
            return Response({'error': 'Enregistrement introuvable.'}, status=404)
        session = Session.objects.select_for_update().filter(pk=sid).first()
        if session is None:
            return Response({'error': 'Enregistrement introuvable.'}, status=404)
        if session.processing_status == 'cancelled':
            return Response({'success': True, 'processing_status': 'cancelled',
                             'message': 'Traitement déjà annulé.'})
        if session.processing_status not in ('pending', 'processing', 'transcribed'):
            return Response({
                'error': "Ce traitement ne peut plus être annulé."
            }, status=400)

        session.processing_status = 'cancelled'
        session.error_message = "Traitement annulé par l'utilisateur."
        session.save(update_fields=['processing_status', 'error_message'])

        from .models import SummaryGenerationUsage
        from .summary_quota import rembourser_generation
        for usage in SummaryGenerationUsage.objects.filter(
                session=session, status='reserved'):
            rembourser_generation(usage.id, 'Traitement annulé')

    return Response({
        'success': True,
        'processing_status': 'cancelled',
        'message': 'Traitement annulé.',
    })


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def confirm_local_archive(request, session_id):
    """Confirme qu'un contenu personnel est enregistré localement.

    Supprime alors les transcriptions, résumés et QCM personnels du serveur,
    ainsi que le fichier audio. La ligne Session et l'historique de quota sont
    conservés (métadonnées techniques uniquement), et l'action est idempotente.
    """
    from django.db import transaction
    try:
        profile = request.user.profile
    except Exception:
        return Response({'error': 'Profil introuvable.'}, status=403)

    with transaction.atomic():
        from .models import LocalArchiveRecord
        deja = LocalArchiveRecord.objects.filter(session_id=session_id).first()
        if deja is not None:
            if deja.user_id == request.user.id:
                return Response({'success': True,
                                 'processing_status': 'local_archived'})
            return Response({'error': 'Enregistrement introuvable.'}, status=404)
        session = Session.objects.select_for_update().filter(
            id=session_id,
            course__scope='personal',
            course__owner=request.user,
        ).first()
        if session is None:
            return Response({'error': 'Enregistrement introuvable.'}, status=404)
        if session.processing_status == 'local_archived':
            return Response({'success': True, 'processing_status': 'local_archived'})
        if session.processing_status not in ('summarized', 'transcribed',
                                             'failed', 'cancelled'):
            return Response({
                'error': "Le traitement doit être terminé avant l'archivage local."
            }, status=400)

        LocalArchiveRecord.objects.create(
            user=request.user, session_id=session_id)
        from .models import Transcription
        Transcription.objects.filter(session=session).delete()
        session.summaries.all().delete()
        if session.audio_file:
            try:
                session.audio_file.delete(save=False)
            except Exception:
                pass
            session.audio_file = None
        # Le contenu personnel vit désormais sur le téléphone : on supprime
        # la session temporaire et, si c'était le dernier usage, le cours
        # temporaire. L'historique de quota reste (session mise à NULL).
        cours = session.course
        session.delete()
        if (cours.scope == 'personal' and cours.owner_id == request.user.id
                and not cours.sessions.exists()):
            cours.delete()

    return Response({'success': True, 'processing_status': 'local_archived'})


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def summary_quota_status(request):
    """Droit de génération de résumé et quotas restants (essai/abonnement)."""
    from .summary_quota import quota_snapshot
    return Response(quota_snapshot(request.user))


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def my_personal_course_ids(request):
    """Identifiants des cours personnels réellement possédés par le compte.

    Permet au client de masquer d'anciennes copies locales héritées d'un autre
    compte avant le cloisonnement, sans supprimer ces données.
    """
    cours = Course.objects.filter(
        owner=request.user, scope='personal',
    ).values_list('id', 'client_id')
    return Response({
        'ids': [c[0] for c in cours],
        'client_ids': [str(c[1]) for c in cours if c[1]],
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def session_local_package(request, session_id):
    """Paquet complet pour archivage local vérifié avant purge serveur.

    Contient la session, la transcription complète, le résumé personnel complet,
    l'URL audio signée et les QCM personnalisés avec réponses, uniquement pour
    le propriétaire (ou CP/ADMIN de la cohorte).
    """
    from django.core import signing
    try:
        profile = request.user.profile
    except Exception:
        return Response({'error': 'Profil introuvable.'}, status=403)

    acces = Q(course__scope='personal', course__owner=request.user)
    if profile.is_admin:
        acces = Q()
    elif profile.groupe != 'ETUDIANT':
        acces |= Q(
            course__universites=profile.universite,
            course__promotions=profile.promotion,
            course__filieres=profile.filiere,
            course__is_archived=False,
        )
    session = Session.objects.filter(
        Q(id=session_id) & acces).select_related('course').distinct().first()
    if session is None:
        return Response({'error': 'Session introuvable.'}, status=404)

    transcription = session.transcriptions.order_by('-id').first()
    summary = session.summaries.filter(
        scope='personal').order_by('-id').first()
    if summary is None:
        summary = session.summaries.order_by('-id').first()

    summary_data = None
    exercises = []
    if summary is not None:
        summary_data = SummarySerializer(
            summary, context={'request': request}).data
        from .models import UserPersonalizedExercise
        for ex in UserPersonalizedExercise.objects.filter(
                summary=summary, user=request.user,
                status='completed').prefetch_related('questions'):
            questions = []
            for idx, q in enumerate(ex.questions.all().order_by('order')):
                questions.append({
                    'index': idx,
                    'question_text': q.question_text,
                    'options': q.options,
                    'correct_answer': q.correct_answer,
                    'explanation': q.explanation or '',
                    'code_language': q.code_language,
                    'code_block': q.code_block,
                })
            exercises.append({
                'status': 'completed',
                'exercise': {
                    'id': ex.id,
                    'summary_id': summary.id,
                    'summary_title': summary.titre,
                    'difficulty': ex.difficulty,
                    'difficulty_label': {
                        'easy': 'Facile', 'medium': 'Moyen',
                        'hard': 'Difficile'}.get(ex.difficulty, 'Moyen'),
                    'questions_count': len(questions),
                    'generated_by_ai': ex.generated_by_ai,
                    'regenerated_count': ex.regenerated_count,
                    'created_at': ex.created_at.isoformat(),
                },
                'questions': questions,
            })

    audio_url = None
    if session.audio_file:
        token = signing.TimestampSigner().sign(str(session.id))
        audio_url = request.build_absolute_uri(
            f'/api/courses/sessions/{session.id}/serve-audio/?token={token}')

    return Response({
        'session': {
            'id': session.id,
            'course_id': session.course_id,
            'course_client_id': session.course.client_id,
            'course_name': session.course.nom,
            'date': session.date,
            'summary_title': session.summary_title,
            'summary_price': float(session.summary_price or 0),
            'audio_duration': session.audio_duration,
            'processing_status': session.processing_status,
            'submitted_at': session.submitted_at,
            'processed_at': session.processed_at,
            'created_at': session.created_at,
            'error_message': session.error_message,
        },
        'transcription': {
            'id': transcription.id if transcription else None,
            'texte_transcription':
                transcription.texte_transcription if transcription else '',
            'langue': transcription.langue if transcription else '',
            'status': transcription.status if transcription else None,
            'duree_audio': transcription.duree_audio if transcription else None,
        } if transcription else None,
        'summary': summary_data,
        'exercises': exercises,
        'audio_url': audio_url,
    })
