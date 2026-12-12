"""Purge conditionnelle des originaux en clair après migration vérifiée.

Cette étape n'est jamais automatique : elle exige `confirmation=True` et
refuse tout élément dont le blob chiffré est absent.
"""
from django.utils import timezone

from .models import E2EEMigrationRecord, EncryptedContent

KINDS_PURGEABLES = ('summary', 'transcription')


class PurgeRefusee(Exception):
    pass


def purger_migres(user=None, confirmation=False, dry_run=True):
    if not confirmation and not dry_run:
        raise PurgeRefusee(
            'La purge exige une confirmation explicite (--confirmation).')

    enregistrements = E2EEMigrationRecord.objects.filter(
        status='verified', purged_at__isnull=True,
    )
    if user is not None:
        enregistrements = enregistrements.filter(user=user)

    rapport = {
        'dry_run': dry_run,
        'eligibles': 0,
        'purges': 0,
        'ignores': [],
        'kinds_non_purgeables': [],
    }

    for record in enregistrements:
        if record.kind not in KINDS_PURGEABLES:
            rapport['kinds_non_purgeables'].append({
                'kind': record.kind, 'source_id': record.source_id,
            })
            continue
        blob = EncryptedContent.objects.filter(
            user=record.user, content_id=record.content_id,
            kind=record.kind, deleted=False,
        ).first()
        if blob is None:
            rapport['ignores'].append({
                'kind': record.kind, 'source_id': record.source_id,
                'raison': 'blob_absent',
            })
            continue
        rapport['eligibles'] += 1
        if dry_run:
            continue

        from courses.models import Summary, Transcription
        if record.kind == 'summary':
            Summary.objects.filter(
                pk=record.source_id, scope='personal',
                course__owner=record.user,
            ).update(texte_resume='', titre='Résumé migré (chiffré)')
        else:
            Transcription.objects.filter(
                pk=record.source_id,
                session__course__owner=record.user,
                session__course__scope='personal',
            ).update(texte_transcription='')

        record.purged_at = timezone.now()
        record.save(update_fields=['purged_at', 'updated_at'])
        rapport['purges'] += 1

    return rapport
