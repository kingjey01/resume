"""
Vues pour la gestion des exercices QCM
"""
from rest_framework import status, permissions
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response
from django.db.models import Count, Q, Sum
from django.http import Http404
from django.shortcuts import get_object_or_404
from django.contrib.auth.models import User
from .models import Summary, Exercise, ExerciseQuestion, ExerciseAttempt
from payments.models import Service, Abonnement
from .exercise_generator import generate_exercises_for_summary
from .permissions import HasActiveSubscription, user_can_access_summary
from .qcm_quota import (
    consommer_quota,
    get_active_subscription,
    periode_courante,
    quota_snapshot,
    rembourser_quota,
)
from django.utils import timezone
import logging
import threading

logger = logging.getLogger(__name__)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated, HasActiveSubscription])
def generate_exercise_view(request, summary_id):
    """
    Génère un exercice pour un résumé donné
    Accessible uniquement aux utilisateurs abonnés
    """
    try:
        # Lire le niveau de difficulté demandé et force_regenerate
        difficulty = request.data.get('difficulty', 'medium') if request.data else 'medium'
        force_regenerate = request.data.get('force_regenerate', False) if request.data else False
        
        # Vérifier que le résumé existe, est validé et n'est pas archivé
        summary = get_object_or_404(
            Summary, id=summary_id, is_validated=True,
            course__is_archived=False,
        )

        # Un QCM ne peut être lancé que sur un résumé acheté (ou gratuit/CP)
        if not user_can_access_summary(request.user, summary):
            return Response({
                'error': "Vous devez d'abord acheter ce résumé",
                'purchase_required': True,
                'code': 'purchase_required',
            }, status=status.HTTP_403_FORBIDDEN)

        # Vérifier l'abonnement exercice spécifique
        abonnement = get_active_subscription(request.user)
        if abonnement is None:
            return Response({
                'error': 'Abonnement requis',
                'subscription_required': True,
                'code': 'subscription_required',
                'quota': quota_snapshot(None),
            }, status=status.HTTP_403_FORBIDDEN)

        # Vérifier si CET utilisateur a déjà un exercice pour ce résumé+difficulté
        existing_exercise = Exercise.objects.filter(
            summary=summary,
            created_by=request.user,
            difficulty=difficulty
        ).first()

        if existing_exercise and not force_regenerate:
            if existing_exercise.status == 'completed':
                return Response({
                    'message': 'Exercice déjà disponible',
                    'exercise_id': existing_exercise.id,
                    'status': 'completed',
                    'generated_by_ai': existing_exercise.generated_by_ai,
                    'difficulty': difficulty,
                    'quota': quota_snapshot(abonnement),
                }, status=status.HTTP_200_OK)
            elif existing_exercise.status == 'generating':
                # Idempotent : une relance réseau ne consomme pas deux unités.
                return Response({
                    'message': 'Exercice en cours de génération',
                    'exercise_id': existing_exercise.id,
                    'status': 'generating',
                    'generated_by_ai': existing_exercise.generated_by_ai,
                    'difficulty': difficulty,
                    'quota': quota_snapshot(abonnement),
                }, status=status.HTTP_202_ACCEPTED)

        # Une génération réelle va démarrer (création, relance ou régénération).
        # Unité de quota = PACK : les 3 niveaux d'un résumé sur la même période
        # d'abonnement ne consomment qu'une seule unité.
        periode = periode_courante(abonnement)
        pack_deja_paye = Exercise.objects.filter(
            created_by=request.user,
            summary=summary,
            quota_periode_debut=periode,
        ).exists()

        if pack_deja_paye:
            quota = quota_snapshot(abonnement)
            abonnement_id = None
            quota_consomme_le = None
        else:
            quota_ok, quota, abonnement_id = consommer_quota(request.user)
            if not quota_ok:
                code = quota.get('raison_blocage') or 'quota_exhausted'
                return Response({
                    'error': quota.get('message_blocage')
                             or 'Quota de générations QCM épuisé.',
                    'code': code,
                    'quota_exhausted': code == 'quota_exhausted',
                    'quota': quota,
                }, status=status.HTTP_403_FORBIDDEN)
            quota_consomme_le = timezone.now()

        if existing_exercise and not force_regenerate:
            # Relancer la génération après échec (jamais de doublon)
            existing_exercise.status = 'generating'
            if abonnement_id:
                existing_exercise.quota_periode_debut = periode
            existing_exercise.save()
            _launch_exercise_generation(
                existing_exercise, summary_id, difficulty,
                quota_abonnement_id=abonnement_id,
                quota_consomme_le=quota_consomme_le,
                quota_periode_debut=periode if abonnement_id else None,
            )
            return Response({
                'message': 'Nouvelle génération lancée',
                'exercise_id': existing_exercise.id,
                'status': 'generating',
                'generated_by_ai': existing_exercise.generated_by_ai,
                'difficulty': difficulty,
                'quota': quota,
            }, status=status.HTTP_202_ACCEPTED)

        # Si force_regenerate, supprimer uniquement l'exercice de CET utilisateur
        if force_regenerate and existing_exercise:
            existing_exercise.delete()

        # Créer un exercice propre à cet utilisateur
        exercise = Exercise.objects.create(
            summary=summary,
            created_by=request.user,
            titre=f"Exercices - {summary.titre}",
            description=f"Questions à choix multiples basées sur le résumé: {summary.titre}",
            difficulty=difficulty,
            status='generating',
            quota_periode_debut=periode if abonnement_id else None,
        )

        # Lancer la génération en background (ne pas bloquer la requête)
        _launch_exercise_generation(
            exercise, summary_id, difficulty,
            quota_abonnement_id=abonnement_id,
            quota_consomme_le=quota_consomme_le,
            quota_periode_debut=periode if abonnement_id else None,
        )

        return Response({
            'message': 'Génération en cours...',
            'exercise_id': exercise.id,
            'status': 'generating',
            'generated_by_ai': exercise.generated_by_ai,
            'difficulty': difficulty,
            'quota': quota,
        }, status=status.HTTP_201_CREATED)
            
    except (Http404, Summary.DoesNotExist):
        return Response({
            'error': 'Résumé introuvable, non validé ou archivé'
        }, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur génération exercice: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated, HasActiveSubscription])
def get_exercise_view(request, exercise_id):
    """
    Récupère un exercice avec ses questions
    """
    try:
        exercise = get_object_or_404(
            Exercise, id=exercise_id, summary__course__is_archived=False,
        )
        if exercise.created_by is not None and exercise.created_by != request.user:
            return Response({'error': 'Exercice introuvable'}, status=status.HTTP_404_NOT_FOUND)

        # L'accès au QCM est conditionné à l'achat du résumé concerné
        if not user_can_access_summary(request.user, exercise.summary):
            return Response({
                'error': "Vous devez d'abord acheter ce résumé",
                'purchase_required': True,
                'code': 'purchase_required',
            }, status=status.HTTP_403_FORBIDDEN)

        # Si encore en génération, retourner juste le statut (pour le polling Flutter)
        if exercise.status != 'completed':
            return Response({
                'status': exercise.status,
                'exercise_id': exercise.id,
                'generated_by_ai': exercise.generated_by_ai,
                'message': 'Génération en cours...' if exercise.status == 'generating' else 'Génération échouée',
            }, status=status.HTTP_200_OK)

        questions = exercise.questions.all().order_by('order')
        
        # Préparer les données des questions (sans les bonnes réponses)
        questions_data = []
        for question in questions:
            questions_data.append({
                'id': question.id,
                'question_text': question.question_text,
                'options': {
                    'A': question.option_a,
                    'B': question.option_b,
                    'C': question.option_c,
                    'D': question.option_d
                },
                'order': question.order,
                'code_language': question.code_language,
                'code_block': question.code_block,
            })
        
        return Response({
            'status': 'completed',
            'exercise': {
                'id': exercise.id,
                'titre': exercise.titre,
                'description': exercise.description,
                'summary_title': exercise.summary.titre,
                'questions_count': exercise.questions_count,
                'generated_by_ai': exercise.generated_by_ai,
            },
            'questions': questions_data
        }, status=status.HTTP_200_OK)
        
    except (Http404, Exercise.DoesNotExist):
        return Response({
            'error': 'Exercice introuvable ou non disponible'
        }, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur récupération exercice: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated, HasActiveSubscription])
def submit_exercise_view(request, exercise_id):
    """
    Soumet les réponses d'un exercice et calcule le score
    """
    try:
        exercise = get_object_or_404(
            Exercise, id=exercise_id, status='completed',
            summary__course__is_archived=False,
        )

        # S'assurer que l'exercice appartient à cet utilisateur
        if exercise.created_by is not None and exercise.created_by != request.user:
            return Response({'error': 'Exercice introuvable'}, status=status.HTTP_404_NOT_FOUND)

        # L'accès au QCM est conditionné à l'achat du résumé concerné
        if not user_can_access_summary(request.user, exercise.summary):
            return Response({
                'error': "Vous devez d'abord acheter ce résumé",
                'purchase_required': True,
                'code': 'purchase_required',
            }, status=status.HTTP_403_FORBIDDEN)

        answers = request.data.get('answers', {})
        
        if not answers:
            return Response({
                'error': 'Réponses requises'
            }, status=status.HTTP_400_BAD_REQUEST)
        
        # Créer la tentative
        attempt = ExerciseAttempt.objects.create(
            exercise=exercise,
            student=request.user,
            answers=answers
        )
        
        # Calculer le score
        score = attempt.calculate_score()
        
        # Préparer les résultats détaillés
        results = []
        questions = exercise.questions.all().order_by('order')
        
        for question in questions:
            user_answer = answers.get(str(question.id))
            is_correct = user_answer == question.correct_answer
            
            results.append({
                'question_id': question.id,
                'question_text': question.question_text,
                'user_answer': user_answer,
                'correct_answer': question.correct_answer,
                'is_correct': is_correct,
                'explanation': question.explanation,
                'code_language': question.code_language,
                'code_block': question.code_block,
            })
        
        return Response({
            'attempt_id': attempt.id,
            'score': score,
            'total_questions': len(questions),
            'correct_answers': sum(1 for r in results if r['is_correct']),
            'results': results
        }, status=status.HTTP_200_OK)
        
    except (Http404, Exercise.DoesNotExist):
        return Response({
            'error': 'Exercice introuvable'
        }, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur soumission exercice: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_attempt_result_view(request, attempt_id):
    """
    Récupère les détails d'une tentative (questions, réponses, corrections)
    """
    try:
        attempt = get_object_or_404(
            ExerciseAttempt, id=attempt_id, student=request.user,
            exercise__summary__course__is_archived=False,
        )
        exercise = attempt.exercise
        questions = exercise.questions.all().order_by('order')
        answers = attempt.answers or {}

        results = []
        for question in questions:
            user_answer = answers.get(str(question.id))
            is_correct = user_answer == question.correct_answer
            results.append({
                'question_id': question.id,
                'question_text': question.question_text,
                'options': {
                    'A': question.option_a,
                    'B': question.option_b,
                    'C': question.option_c,
                    'D': question.option_d,
                },
                'user_answer': user_answer,
                'correct_answer': question.correct_answer,
                'is_correct': is_correct,
                'explanation': question.explanation,
                'code_language': question.code_language,
                'code_block': question.code_block,
            })

        correct_count = sum(1 for r in results if r['is_correct'])
        return Response({
            'attempt_id': attempt.id,
            'score': attempt.score,
            'total_questions': len(results),
            'correct_answers': correct_count,
            'exercise_title': exercise.titre,
            'summary_title': exercise.summary.titre,
            'results': results,
        }, status=status.HTTP_200_OK)

    except Http404:
        return Response({'error': 'Tentative introuvable'}, status=status.HTTP_404_NOT_FOUND)
    except Exception as e:
        logger.error(f"Erreur récupération résultat tentative: {str(e)}")
        return Response({'error': 'Erreur interne du serveur'}, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def get_exercise_attempts_view(request):
    """
    Récupère l'historique des tentatives d'exercices de l'utilisateur
    Query params: page / page_size (optionnels : pagination opt-in)
    """
    try:
        base = ExerciseAttempt.objects.filter(
            student=request.user,
            exercise__summary__course__is_archived=False,
        )
        attempts = base.select_related(
            'exercise', 'exercise__summary'
        ).order_by('-completed_at')

        # Pagination opt-in : sans `page`/`page_size`, liste complète (rétrocompatible).
        total = None
        stats = None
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
            # Une seule requête pour total/réussis/somme des scores : les
            # statistiques de l'écran portent sur tout l'historique, pas sur
            # la page chargée.
            agg = base.aggregate(
                total=Count('id'),
                passed=Count('id', filter=Q(score__gte=50)),
                score_sum=Sum('score'),
            )
            total = agg['total']
            stats = {
                'total': agg['total'],
                'passed': agg['passed'],
                'score_sum': float(agg['score_sum'] or 0),
            }
            start = (page - 1) * page_size
            attempts = attempts[start:start + page_size]

        attempts_data = []
        for attempt in attempts:
            attempts_data.append({
                'id': attempt.id,
                'exercise_title': attempt.exercise.titre,
                'summary_title': attempt.exercise.summary.titre,
                'score': attempt.score,
                'completed_at': attempt.completed_at.isoformat(),
                'exercise_id': attempt.exercise.id
            })
        
        payload = {
            'attempts': attempts_data,
            'total_attempts': total if total is not None else len(attempts_data),
        }
        if total is not None:
            payload.update({
                'page': page,
                'page_size': page_size,
                'total_pages': (total + page_size - 1) // page_size,
                'has_more': page * page_size < total,
                'stats': stats,
            })
        return Response(payload, status=status.HTTP_200_OK)
        
    except Exception as e:
        logger.error(f"Erreur récupération tentatives: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def check_exercise_subscription_view(request):
    """
    Vérifie si l'utilisateur a un abonnement actif au service d'exercices.
    Retourne aussi si l'abonnement est expiré.
    """
    try:
        user = request.user
        active_subscription = get_active_subscription(user)
        has_active = active_subscription is not None

        # Vérifier s'il y a un abonnement expiré
        is_expired = False
        if not has_active:
            exercise_service = Service.objects.filter(nom__icontains="qcm", is_active=True).first()
            if exercise_service:
                is_expired = Abonnement.objects.filter(
                    user=user,
                    service=exercise_service,
                    date_fin__lt=timezone.now()
                ).exists()

        subscription_info = None
        if active_subscription:
            subscription_info = {
                'service': active_subscription.service.nom,
                'date_debut': active_subscription.date_debut.isoformat(),
                'date_fin': active_subscription.date_fin.isoformat(),
                'montant': float(active_subscription.service.price),
                'devise': active_subscription.service.currency
            }

        # Même sans abonnement actif, on renvoie l'instantané du dernier
        # abonnement (dates, service) pour que l'onglet « Quota » affiche un
        # statut expiré daté plutôt qu'un écran vide.
        abonnement_affiche = active_subscription
        if abonnement_affiche is None:
            abonnement_affiche = Abonnement.objects.filter(
                user=user
            ).select_related('service').order_by('-date_fin').first()

        return Response({
            'has_subscription': has_active,
            'is_expired': is_expired,
            'subscription_info': subscription_info,
            # Quota serveur : l'app ne fait qu'afficher ces valeurs.
            'quota': quota_snapshot(abonnement_affiche),
        }, status=status.HTTP_200_OK)
        
    except Exception as e:
        logger.error(f"Erreur vérification abonnement: {str(e)}")
        return Response({
            'error': 'Erreur interne du serveur'
        }, status=status.HTTP_500_INTERNAL_SERVER_ERROR)


def _launch_exercise_generation(exercise, summary_id, difficulty,
                                quota_abonnement_id=None, quota_consomme_le=None,
                                quota_periode_debut=None):
    """Lance la génération standard en arrière-plan et rembourse le quota
    si aucun exercice exploitable n'est produit (pack libéré pour la période)."""
    def rembourser():
        if not quota_abonnement_id:
            return
        rembourser_quota(quota_abonnement_id, quota_consomme_le)
        if quota_periode_debut:
            Exercise.objects.filter(
                pk=exercise.pk,
                quota_periode_debut=quota_periode_debut,
            ).update(quota_periode_debut=None)
        logger.info(
            f"↩️ Quota remboursé (génération standard sans résultat) "
            f"abonnement={quota_abonnement_id}"
        )

    def run_generation():
        try:
            resultat = generate_exercises_for_summary(
                summary_id,
                existing_exercise=exercise,
                difficulty=difficulty,
            )
            if resultat is None:
                rembourser()
        except Exception as e:
            logger.error(f"Erreur thread génération standard: {e}")
            exercise.status = 'failed'
            exercise.save()
            rembourser()

    try:
        threading.Thread(target=run_generation, daemon=True).start()
    except Exception:
        rembourser()
        raise


def has_exercise_subscription(user):
    """
    Vérifie si l'utilisateur a un abonnement actif au service d'exercices.

    Logique robuste :
    1. Cherche d'abord le service QCM/Exercices par nom (compatibilité).
    2. Si aucun service QCM n'existe OU si l'abonnement n'est pas lié à ce
       service précis, vérifie TOUT abonnement actif de l'utilisateur.
    """
    try:
        now = timezone.now()

        # 1) Essayer le service QCM/Exercices nommé (compatibilité)
        exercise_service = Service.objects.filter(
            nom__icontains="qcm", is_active=True
        ).first()

        if exercise_service:
            has_qcm_sub = Abonnement.objects.filter(
                user=user,
                service=exercise_service,
                status='active',
                date_debut__lte=now,
                date_fin__gte=now
            ).exists()
            if has_qcm_sub:
                return True

        # 2) Fallback : TOUT abonnement actif donne accès aux exercices
        #    (l'app ne vend qu'un seul type d'abonnement : exercices)
        return Abonnement.objects.filter(
            user=user,
            status='active',
            date_debut__lte=now,
            date_fin__gte=now
        ).exists()

    except Exception as e:
        logger.error(f"Erreur vérification abonnement: {str(e)}")
        return False
