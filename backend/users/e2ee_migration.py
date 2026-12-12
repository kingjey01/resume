"""Migration assistée des contenus personnels existants (étape 6).

Aucune donnée en clair n'est supprimée ici. Le client exporte, chiffre, pousse
un blob puis confirme ; l'original reste intact jusqu'à une purge ultérieure
explicitement validée.
"""
import json
import uuid

from django.utils import timezone

from .models import E2EEMigrationRecord, EncryptedContent

OFFSET_PERSONNALISE = 1_000_000_000


def _records(user, kind, entries):
    """Crée les suivis manquants et retourne les entrées avec leur record."""
    for entry in entries:
        E2EEMigrationRecord.objects.get_or_create(
            user=user, kind=kind, source_id=entry['source_id'],
            defaults={'status': 'pending'},
        )
    suivis = {
        (r.kind, r.source_id): r
        for r in E2EEMigrationRecord.objects.filter(user=user, kind=kind)
    }
    for entry in entries:
        entry['record'] = suivis[(kind, entry['source_id'])]
    return entries


def _entrees_resumes(user):
    from courses.models import Summary
    qs = Summary.objects.filter(
        scope='personal', course__owner=user,
    ).exclude(texte_resume='').select_related('course')
    return _records(user, 'summary', [
        {
            'kind': 'summary',
            'source_id': s.id,
            'title': s.titre,
            'size': len(s.texte_resume or ''),
            'source': s,
        }
        for s in qs
    ])


def _entrees_transcriptions(user):
    from courses.models import Transcription
    qs = Transcription.objects.filter(
        session__course__scope='personal',
        session__course__owner=user,
    ).exclude(texte_transcription='').select_related('session')
    return _records(user, 'transcription', [
        {
            'kind': 'transcription',
            'source_id': t.id,
            'title': f'Transcription de la session {t.session_id}',
            'size': len(t.texte_transcription or ''),
            'source': t,
        }
        for t in qs
    ])


def _entrees_exercices(user):
    from courses.models import Exercise, UserPersonalizedExercise
    standard = Exercise.objects.filter(
        summary__scope='personal', summary__course__owner=user,
    ).select_related('summary')
    personnalises = UserPersonalizedExercise.objects.filter(
        summary__scope='personal', summary__course__owner=user, user=user,
    ).select_related('summary')
    entrees = [
        {
            'kind': 'exercise',
            'source_id': e.id,
            'title': e.titre,
            'size': e.questions.count() * 300,
            'model': 'standard',
            'source': e,
        }
        for e in standard
    ] + [
        {
            'kind': 'exercise',
            'source_id': OFFSET_PERSONNALISE + e.id,
            'title': f'QCM personnalisé ({e.difficulty})',
            'size': e.questions.count() * 300,
            'model': 'personalized',
            'source': e,
        }
        for e in personnalises
    ]
    return _records(user, 'exercise', entrees)


def _entrees_tentatives(user):
    from courses.models import ExerciseAttempt, UserPersonalizedAttempt
    standard = ExerciseAttempt.objects.filter(
        student=user,
        exercise__summary__scope='personal',
        exercise__summary__course__owner=user,
    ).select_related('exercise')
    personnalises = UserPersonalizedAttempt.objects.filter(
        user=user,
        personalized_exercise__summary__scope='personal',
        personalized_exercise__summary__course__owner=user,
    ).select_related('personalized_exercise')
    entrees = [
        {
            'kind': 'attempt',
            'source_id': a.id,
            'title': f'Tentative {a.id}',
            'size': len(json.dumps(a.answers or {})),
            'model': 'standard',
            'source': a,
        }
        for a in standard
    ] + [
        {
            'kind': 'attempt',
            'source_id': OFFSET_PERSONNALISE + a.id,
            'title': f'Tentative personnalisée {a.id}',
            'size': len(json.dumps(a.answers or {})),
            'model': 'personalized',
            'source': a,
        }
        for a in personnalises
    ]
    return _records(user, 'attempt', entrees)


def inventaire(user):
    return (
        _entrees_resumes(user) + _entrees_transcriptions(user) +
        _entrees_exercices(user) + _entrees_tentatives(user)
    )


def rapport(user):
    entrees = inventaire(user)
    compteurs = {}
    for e in entrees:
        statut = e['record'].status
        compteurs.setdefault(e['kind'], {})[statut] = (
            compteurs.setdefault(e['kind'], {}).get(statut, 0) + 1
        )
    return {
        'total': len(entrees),
        'counts': compteurs,
        'items': [
            {
                'kind': e['kind'],
                'source_id': e['source_id'],
                'title': e['title'],
                'size': e['size'],
                'status': e['record'].status,
                'content_id': (
                    str(e['record'].content_id)
                    if e['record'].content_id else None
                ),
            }
            for e in entrees
        ],
    }


def _payload(entree):
    source = entree['source']
    if entree['kind'] == 'summary':
        return {
            'kind': 'summary',
            'source_id': source.id,
            'titre': source.titre,
            'texte_resume': source.texte_resume,
            'course_id': source.course_id,
            'author_type': source.author_type,
            'created_at': source.created_at.isoformat(),
        }
    if entree['kind'] == 'transcription':
        return {
            'kind': 'transcription',
            'source_id': source.id,
            'session_id': source.session_id,
            'texte_transcription': source.texte_transcription,
            'langue': source.langue,
            'duree_audio': source.duree_audio,
        }
    if entree['kind'] == 'exercise':
        questions = list(source.questions.order_by('order').values(
            'id', 'question_text', 'option_a', 'option_b', 'option_c',
            'option_d', 'correct_answer', 'explanation', 'order',
            'code_language', 'code_block',
        ))
        return {
            'kind': 'exercise',
            'source_id': entree['source_id'],
            'model': entree['model'],
            'titre': getattr(source, 'titre', None) or entree['title'],
            'questions': questions,
        }
    return {
        'kind': 'attempt',
        'source_id': entree['source_id'],
        'model': entree['model'],
        'answers': source.answers or {},
        'score': source.score,
        'completed_at': (
            source.completed_at.isoformat()
            if getattr(source, 'completed_at', None) else None
        ),
    }


def exporter(user, items):
    """Retourne les payloads en clair au client propriétaire, marque exportés."""
    demandes = {(i.get('kind'), int(i.get('source_id'))) for i in items}
    sortie = []
    for entree in inventaire(user):
        cle = (entree['kind'], entree['source_id'])
        if cle not in demandes:
            continue
        if entree['record'].status == 'verified':
            sortie.append({
                'kind': entree['kind'],
                'source_id': entree['source_id'],
                'status': 'already_verified',
                'content_id': str(entree['record'].content_id),
            })
            continue
        sortie.append({
            'kind': entree['kind'],
            'source_id': entree['source_id'],
            'status': 'exported',
            'payload': _payload(entree),
        })
        entree['record'].status = 'exported'
        entree['record'].exported_at = timezone.now()
        entree['record'].save(update_fields=['status', 'exported_at', 'updated_at'])
    return sortie


def confirmer(user, items):
    """Vérifie que le blob existe et marque la migration vérifiée.

    Ne supprime jamais l'original en clair.
    """
    resultats = []
    for item in items:
        kind = item.get('kind')
        try:
            source_id = int(item.get('source_id'))
        except (TypeError, ValueError):
            resultats.append({'source_id': item.get('source_id'),
                              'status': 'rejected',
                              'error': 'source_id invalide'})
            continue
        enregistrement = E2EEMigrationRecord.objects.filter(
            user=user, kind=kind, source_id=source_id,
        ).first()
        if enregistrement is None:
            resultats.append({'source_id': source_id, 'status': 'rejected',
                              'error': 'Élément inconnu'})
            continue
        try:
            content_id = uuid.UUID(str(item.get('content_id')))
        except (TypeError, ValueError):
            resultats.append({'source_id': source_id, 'status': 'rejected',
                              'error': 'content_id invalide'})
            continue
        blob = EncryptedContent.objects.filter(
            user=user, content_id=content_id, kind=kind, deleted=False,
        ).first()
        if blob is None:
            resultats.append({'source_id': source_id, 'status': 'rejected',
                              'error': 'Blob chiffré introuvable'})
            continue
        enregistrement.status = 'verified'
        enregistrement.content_id = blob.content_id
        enregistrement.verified_at = timezone.now()
        enregistrement.error = ''
        enregistrement.save(update_fields=[
            'status', 'content_id', 'verified_at', 'error', 'updated_at',
        ])
        resultats.append({
            'source_id': source_id, 'status': 'verified',
            'content_id': str(blob.content_id),
        })
    return resultats


def annuler(user, items):
    demandes = {(i.get('kind'), int(i.get('source_id'))) for i in items}
    mis_a_jour = E2EEMigrationRecord.objects.filter(
        user=user, status='exported',
    )
    compteur = 0
    for record in mis_a_jour:
        if (record.kind, record.source_id) in demandes:
            record.status = 'pending'
            record.save(update_fields=['status', 'updated_at'])
            compteur += 1
    return compteur
