"""Synchronisation de l'espace personnel (Prompt 3).

Principes :
- le client génère `client_id` (UUID) et `idempotence_key` (UUID) ;
- rejouer une opération déjà appliquée renvoie son résultat, sans doublon ;
- une mise à jour dont l'horodatage client est plus ancien que le serveur est
  signalée comme conflit, avec l'état serveur ; le client décide ;
- seuls les cours personnels du demandeur sont modifiables par cette API.
"""
from datetime import datetime

from django.db import IntegrityError, transaction
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import permissions, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from .models import Course, SyncOperation
from .personal import doublon_personnel, normaliser_nom
from .serializers import CourseSerializer


def _parse_date(valeur):
    if not valeur:
        return None
    if isinstance(valeur, datetime):
        return valeur
    return parse_datetime(str(valeur))


def _cours_json(course):
    return CourseSerializer(course).data


def _resultat(op, extra=None):
    data = {
        'idempotence_key': str(op.idempotence_key),
        'status': op.status,
        'server_id': op.server_id,
        'error': op.error,
        'server_updated_at': (
            op.server_updated_at.isoformat() if op.server_updated_at else None
        ),
    }
    if extra:
        data.update(extra)
    return data


def _appliquer_course(user, operation):
    entity = operation.get('entity')
    action = operation.get('action')
    cle = operation.get('idempotence_key')
    client_id = operation.get('client_id')
    data = operation.get('payload') or {}
    client_updated_at = _parse_date(operation.get('client_updated_at'))

    try:
        op, creee = SyncOperation.objects.get_or_create(
            idempotence_key=cle,
            defaults={
                'user': user,
                'entity': entity,
                'action': action,
                'client_id': client_id,
                'payload': data,
            },
        )
    except IntegrityError:
        op = SyncOperation.objects.filter(idempotence_key=cle).first()
        if op is None or op.user_id != user.id:
            return {
                'idempotence_key': str(cle),
                'status': 'rejected',
                'error': "Clé d'idempotence déjà utilisée",
                'server_id': None,
            }
        return _resultat(op)

    if not creee:
        if op.user_id != user.id:
            return {
                'idempotence_key': str(cle),
                'status': 'rejected',
                'error': "Clé d'idempotence déjà utilisée",
                'server_id': None,
            }
        return _resultat(op)

    if op.user_id != user.id:
        return _resultat(op)

    if entity != 'course':
        op.status = 'rejected'
        op.error = "Entité non prise en charge dans cette version"
        op.save(update_fields=['status', 'error'])
        return _resultat(op)

    if action == 'create':
        # Verrou utilisateur : deux appareils ne peuvent pas créer le même
        # cours simultanément.
        from django.contrib.auth.models import User
        User.objects.select_for_update().get(pk=user.pk)
        existant = None
        if client_id:
            existant = Course.objects.filter(
                client_id=client_id, owner=user, scope='personal',
            ).first()
        if existant:
            op.status = 'applied'
            op.server_id = existant.id
            op.server_updated_at = existant.updated_at
            op.save(update_fields=['status', 'server_id', 'server_updated_at'])
            return _resultat(op, {'course': _cours_json(existant)})

        nom = (data.get('nom') or '').strip()
        if not nom:
            op.status = 'rejected'
            op.error = 'Le nom du cours est obligatoire'
            op.save(update_fields=['status', 'error'])
            return _resultat(op)

        doublon = doublon_personnel(user, nom)
        if doublon:
            op.status = 'conflict'
            op.error = 'Un cours équivalent existe déjà'
            op.server_id = doublon.id
            op.save(update_fields=['status', 'error', 'server_id'])
            return _resultat(op, {'course': _cours_json(doublon)})

        course = Course.objects.create(
            nom=nom,
            description=(data.get('description') or ''),
            university='',
            filiere='',
            owner=user,
            scope='personal',
            created_by=user,
            client_id=client_id,
        )
        op.status = 'applied'
        op.server_id = course.id
        op.server_updated_at = course.updated_at
        op.save(update_fields=['status', 'server_id', 'server_updated_at'])
        return _resultat(op, {'course': _cours_json(course)})

    # update / delete : la cible doit appartenir à l'utilisateur.
    course = None
    if client_id:
        course = Course.objects.filter(
            client_id=client_id, owner=user, scope='personal',
        ).first()
    if course is None and operation.get('server_id'):
        course = Course.objects.filter(
            id=operation['server_id'], owner=user, scope='personal',
        ).first()
    if course is None:
        op.status = 'rejected'
        op.error = 'Cours personnel introuvable'
        op.save(update_fields=['status', 'error'])
        return _resultat(op)

    if client_updated_at and client_updated_at < course.updated_at:
        op.status = 'conflict'
        op.error = 'Le serveur possède une version plus récente'
        op.server_id = course.id
        op.server_updated_at = course.updated_at
        op.save(update_fields=['status', 'error', 'server_id', 'server_updated_at'])
        return _resultat(op, {'course': _cours_json(course)})

    if action == 'delete':
        op.server_id = course.id
        op.server_updated_at = timezone.now()
        op.save(update_fields=['server_id', 'server_updated_at'])
        course.delete()
        op.status = 'applied'
        op.save(update_fields=['status'])
        return _resultat(op)

    if action == 'update':
        nom = (data.get('nom') or course.nom).strip()
        if not nom:
            op.status = 'rejected'
            op.error = 'Le nom du cours est obligatoire'
            op.save(update_fields=['status', 'error'])
            return _resultat(op)
        doublon = doublon_personnel(user, nom, exclude_id=course.id)
        if doublon:
            op.status = 'conflict'
            op.error = 'Un cours équivalent existe déjà'
            op.server_id = doublon.id
            op.save(update_fields=['status', 'error', 'server_id'])
            return _resultat(op, {'course': _cours_json(doublon)})
        course.nom = nom
        if 'description' in data:
            course.description = data.get('description') or ''
        course.save(update_fields=['nom', 'description', 'updated_at'])
        op.status = 'applied'
        op.server_id = course.id
        op.server_updated_at = course.updated_at
        op.save(update_fields=['status', 'server_id', 'server_updated_at'])
        return _resultat(op, {'course': _cours_json(course)})

    op.status = 'rejected'
    op.error = 'Action non prise en charge'
    op.save(update_fields=['status', 'error'])
    return _resultat(op)


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def push_operations(request):
    operations = request.data.get('operations') or []
    if not isinstance(operations, list) or not operations:
        return Response({'error': 'operations doit être une liste non vide'},
                        status=status.HTTP_400_BAD_REQUEST)
    if len(operations) > 100:
        return Response({'error': 'Maximum 100 opérations par requête'},
                        status=status.HTTP_400_BAD_REQUEST)

    resultats = []
    for operation in operations:
        if not operation.get('idempotence_key'):
            resultats.append({
                'status': 'rejected',
                'error': "idempotence_key est obligatoire",
                'server_id': None,
            })
            continue
        with transaction.atomic():
            resultats.append(_appliquer_course(request.user, operation))

    return Response({
        'results': resultats,
        'server_time': timezone.now().isoformat(),
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def pull_changes(request):
    depuis = _parse_date(request.query_params.get('since'))
    cours = Course.objects.filter(owner=request.user, scope='personal')
    supprimes = SyncOperation.objects.filter(
        user=request.user, entity='course', action='delete', status='applied',
    )
    if depuis:
        cours = cours.filter(updated_at__gt=depuis)
        supprimes = supprimes.filter(applied_at__gt=depuis)

    return Response({
        'server_time': timezone.now().isoformat(),
        'courses': CourseSerializer(cours.order_by('updated_at'), many=True).data,
        'deleted_course_ids': list(
            supprimes.exclude(server_id__isnull=True)
            .values_list('server_id', flat=True)
        ),
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def check_duplicate(request):
    nom = (request.query_params.get('nom') or '').strip()
    if not nom:
        return Response({'error': 'nom est obligatoire'},
                        status=status.HTTP_400_BAD_REQUEST)
    doublon = doublon_personnel(request.user, nom)
    return Response({
        'normalized': normaliser_nom(nom),
        'duplicate': _cours_json(doublon) if doublon else None,
    })
