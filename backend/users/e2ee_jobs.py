"""Cycle de vie des jobs IA éphémères E2EE (étape 4)."""
import base64
import binascii
import json
import uuid
from datetime import timedelta

from django.utils import timezone

from e2ee.core import chiffrer_pour_client

from .models import EphemeralJob

DUREE_JOB_MINUTES = 15


def creer_job(user, session, client_public_key):
    try:
        octets = base64.b64decode(client_public_key or '', validate=True)
    except (binascii.Error, ValueError):
        return None, 'Clé publique invalide'
    if len(octets) != 32:
        return None, 'Clé publique X25519 invalide (32 octets attendus)'
    job = EphemeralJob.objects.create(
        user=user,
        job_id=uuid.uuid4(),
        session_id=session.id,
        client_public_key=client_public_key,
        expires_at=timezone.now() + timedelta(minutes=DUREE_JOB_MINUTES),
    )
    return job, None


def finaliser_job(job, session, transcription, summary):
    """Chiffre le résultat pour le client puis supprime les temporaires clairs."""
    from courses.models import Summary
    from courses.personal import purger_audio_personnel

    payload = {
        'format': 'muhtasari-e2ee-job-payload-v1',
        'session_id': session.id,
        'course_id': session.course_id,
        'transcription': transcription.texte_transcription if transcription else '',
        'summary_title': summary.titre if summary else '',
        'summary_text': summary.texte_resume if summary else '',
        'summary_price': float(summary.prix) if summary else 0.0,
        'created_at': timezone.now().isoformat(),
    }
    chiffre = chiffrer_pour_client(
        json.dumps(payload, ensure_ascii=False).encode('utf-8'),
        base64.b64decode(job.client_public_key),
        str(job.job_id),
    )
    job.server_public_key = chiffre['server_public_key']
    job.nonce = chiffre['nonce']
    job.ciphertext = chiffre['ciphertext']
    job.status = 'completed'
    job.save(update_fields=[
        'server_public_key', 'nonce', 'ciphertext', 'status',
    ])

    # Purge des copies en clair : le client est désormais seul détenteur.
    if transcription is not None:
        transcription.texte_transcription = ''
        transcription.save(update_fields=['texte_transcription'])
    if summary is not None:
        # On conserve la ligne pour ne pas casser les QCM/tentatives liés ;
        # seul le texte du résumé est retiré côté serveur.
        Summary.objects.filter(pk=summary.pk).update(texte_resume='')
    purger_audio_personnel(session)
    return job


def echouer_job(job, message):
    if job is None:
        return
    job.status = 'failed'
    job.error = (message or '')[:255]
    job.ciphertext = ''
    job.save(update_fields=['status', 'error', 'ciphertext'])
