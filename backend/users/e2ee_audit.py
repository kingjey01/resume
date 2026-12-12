"""Audit de sécurité E2EE : inventaire et recherche de texte en clair.

Ne modifie ni ne supprime aucune donnée. Ne journalise jamais la valeur
recherchée.
"""
from django.db.models import Q

from .models import (
    E2EEMigrationRecord, EncryptedContent, EphemeralJob, UserKeyEnvelope,
)

CHAMPS_SENSIBLES = [
    'courses.Summary.texte_resume',
    'courses.Summary.titre',
    'courses.Transcription.texte_transcription',
    'courses.ExerciseQuestion.question_text/options/explication',
    'courses.UserPersonalizedQuestion.question_text/options/explication',
    'courses.ExerciseAttempt.answers',
    'courses.UserPersonalizedAttempt.answers',
    'notifications.AppNotification.body',
]


def inventaire(user=None):
    from courses.models import (
        ExerciseQuestion, Summary, Transcription,
        UserPersonalizedQuestion,
    )

    resumes = Summary.objects.filter(scope='personal').exclude(texte_resume='')
    transcriptions = Transcription.objects.filter(
        session__course__scope='personal',
    ).exclude(texte_transcription='')
    if user is not None:
        resumes = resumes.filter(course__owner=user)
        transcriptions = transcriptions.filter(
            session__course__owner=user)

    donnees = {
        'portee': f'utilisateur:{user.id}' if user else 'global',
        'champs_sensibles': CHAMPS_SENSIBLES,
        'resumes_personnels_en_clair': resumes.count(),
        'transcriptions_personnelles_en_clair': transcriptions.count(),
        'blobs_chiffres': EncryptedContent.objects.filter(deleted=False).count(),
        'blobs_supprimes': EncryptedContent.objects.filter(deleted=True).count(),
        'jobs_ephemeres': EphemeralJob.objects.count(),
        'enveloppes_cle': UserKeyEnvelope.objects.count(),
    }
    donnees['migrations'] = {
        statut: E2EEMigrationRecord.objects.filter(status=statut).count()
        for statut in ('pending', 'exported', 'verified', 'skipped')
    }
    donnees['migrations_purgees'] = E2EEMigrationRecord.objects.exclude(
        purged_at=None).count()
    return donnees


def rechercher_valeur(valeur, user=None):
    """Retourne les identifiants de lignes contenant `valeur` en clair.

    La valeur n'est jamais stockée ni journalisée par cette fonction.
    """
    if not valeur:
        return []
    from courses.models import (
        ExerciseAttempt, ExerciseQuestion, Summary, Transcription,
        UserPersonalizedAttempt, UserPersonalizedQuestion,
    )
    from notifications.models import AppNotification

    resultats = []

    def ajouter(modele, ids):
        resultats.extend({'model': modele, 'id': i} for i in ids)

    qs = Summary.objects.filter(
        Q(texte_resume__icontains=valeur) | Q(titre__icontains=valeur))
    if user is not None:
        qs = qs.filter(course__owner=user)
    ajouter('Summary', qs.values_list('id', flat=True))

    qs = Transcription.objects.filter(texte_transcription__icontains=valeur)
    if user is not None:
        qs = qs.filter(session__course__owner=user)
    ajouter('Transcription', qs.values_list('id', flat=True))

    qs = ExerciseQuestion.objects.filter(
        Q(question_text__icontains=valeur) |
        Q(explanation__icontains=valeur) |
        Q(option_a__icontains=valeur) | Q(option_b__icontains=valeur) |
        Q(option_c__icontains=valeur) | Q(option_d__icontains=valeur),
        exercise__summary__scope='personal',
    )
    if user is not None:
        qs = qs.filter(exercise__summary__course__owner=user)
    ajouter('ExerciseQuestion', qs.values_list('id', flat=True))

    qs = UserPersonalizedQuestion.objects.filter(
        Q(question_text__icontains=valeur) |
        Q(explanation__icontains=valeur),
        personalized_exercise__summary__scope='personal',
    )
    if user is not None:
        qs = qs.filter(
            personalized_exercise__summary__course__owner=user)
    ids_questions = set(qs.values_list('id', flat=True))
    # Les options sont un JSONField : on le parcourt en Python (pas de lookup
    # texte fiable selon le backend de base de données).
    options_qs = UserPersonalizedQuestion.objects.filter(
        personalized_exercise__summary__scope='personal',
    )
    if user is not None:
        options_qs = options_qs.filter(
            personalized_exercise__summary__course__owner=user)
    for question in options_qs.only('id', 'options'):
        if valeur.lower() in str(question.options or '').lower():
            ids_questions.add(question.id)
    ajouter('UserPersonalizedQuestion', sorted(ids_questions))

    for modele, champ, filtre in (
        (ExerciseAttempt, 'answers', 'exercise__summary'),
        (UserPersonalizedAttempt, 'answers', 'personalized_exercise__summary'),
    ):
        ids = []
        for obj in modele.objects.filter(
                **{f'{filtre}__scope': 'personal'}).only('id', 'answers'):
            if valeur.lower() in str(obj.answers or {}).lower():
                ids.append(obj.id)
        ajouter(modele.__name__, ids)

    qs = AppNotification.objects.filter(
        Q(title__icontains=valeur) | Q(body__icontains=valeur))
    ajouter('AppNotification', qs.values_list('id', flat=True))

    return resultats
