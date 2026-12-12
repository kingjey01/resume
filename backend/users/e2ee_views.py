"""Enveloppe de clé E2EE — étape 2.

Le serveur publie et restitue l'enveloppe chiffrée de l'UMK. Il ne détient
aucune clé en clair et ne peut pas déballer l'enveloppe.
"""
import base64
import binascii
import hashlib
import uuid
from functools import wraps

from django.conf import settings

from django.db import transaction
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import permissions, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from .models import EncryptedContent, EphemeralJob, UserKeyEnvelope

def e2ee_required(view):
    """Refuse les endpoints E2EE tant que l'interrupteur global est désactivé."""
    @wraps(view)
    def wrapper(request, *args, **kwargs):
        if not getattr(settings, 'E2EE_ENABLED', False):
            return Response(
                {'error': "Le chiffrement de bout en bout n'est pas activé.",
                 'code': 'e2ee_disabled'},
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        return view(request, *args, **kwargs)
    return wrapper


FORMAT_ATTENDU = 'muhtasari-e2ee-key-v1'
LONGUEUR_SEL = 16
LONGUEUR_NONCE = 12
LONGUEUR_UMK_EMBALLEE = 48  # 32 octets + tag GCM 16
BORNES_KDF = {
    'memory_kib': (16384, 262144),
    'iterations': (1, 10),
    'parallelism': (1, 8),
}


def _b64(valeur, longueur=None):
    try:
        octets = base64.b64decode(valeur or '', validate=True)
    except (binascii.Error, ValueError):
        return None
    if longueur is not None and len(octets) != longueur:
        return None
    return octets


def _valider_kdf(kdf):
    if not isinstance(kdf, dict):
        return 'kdf doit être un objet'
    if kdf.get('name') != 'argon2id':
        return 'Seul Argon2id est accepté'
    for champ, (mini, maxi) in BORNES_KDF.items():
        valeur = kdf.get(champ)
        if not isinstance(valeur, int) or isinstance(valeur, bool):
            return f'{champ} doit être un entier'
        if not mini <= valeur <= maxi:
            return f'{champ} hors bornes ({mini}..{maxi})'
    if _b64(kdf.get('salt'), LONGUEUR_SEL) is None:
        return f'salt doit être du base64 de {LONGUEUR_SEL} octets'
    return None


def _enveloppe_json(enveloppe):
    return {
        'format': enveloppe.format,
        'owner_public_id': enveloppe.owner_public_id,
        'key_version': enveloppe.key_version,
        'kdf': enveloppe.kdf,
        'wrapped_umk': enveloppe.wrapped_umk,
        'wrap_nonce': enveloppe.wrap_nonce,
        'verifier_hash': enveloppe.verifier_hash,
        'rotation_verifier_hash': enveloppe.rotation_verifier_hash,
        'activated_at': (
            enveloppe.activated_at.isoformat()
            if enveloppe.activated_at else None
        ),
        'updated_at': enveloppe.updated_at.isoformat(),
    }


@api_view(['GET', 'PUT'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def key_envelope(request):
    profile = request.user.profile
    existante = UserKeyEnvelope.objects.filter(user=request.user).first()

    if request.method == 'GET':
        if existante is None:
            return Response({'exists': False})
        return Response({'exists': True, **_enveloppe_json(existante)})

    data = request.data
    if data.get('format') != FORMAT_ATTENDU:
        return Response({'error': 'Format d’enveloppe inconnu'},
                        status=status.HTTP_400_BAD_REQUEST)

    owner = (data.get('owner_public_id') or '').strip().upper()
    if not profile.public_id or owner != profile.public_id:
        return Response({
            'error': "L'identifiant public ne correspond pas au compte"
        }, status=status.HTTP_400_BAD_REQUEST)

    try:
        version = int(data.get('key_version', 1))
    except (TypeError, ValueError):
        return Response({'error': 'key_version invalide'},
                        status=status.HTTP_400_BAD_REQUEST)
    if version < 1:
        return Response({'error': 'key_version invalide'},
                        status=status.HTTP_400_BAD_REQUEST)

    erreur_kdf = _valider_kdf(data.get('kdf'))
    if erreur_kdf:
        return Response({'error': erreur_kdf},
                        status=status.HTTP_400_BAD_REQUEST)

    if _b64(data.get('wrapped_umk'), LONGUEUR_UMK_EMBALLEE) is None:
        return Response({
            'error': 'wrapped_umk doit être du base64 de 48 octets'
        }, status=status.HTTP_400_BAD_REQUEST)
    if _b64(data.get('wrap_nonce'), LONGUEUR_NONCE) is None:
        return Response({
            'error': 'wrap_nonce doit être du base64 de 12 octets'
        }, status=status.HTTP_400_BAD_REQUEST)

    verifier = (data.get('verifier_hash') or '').strip().lower()
    if len(verifier) != 64 or any(c not in '0123456789abcdef' for c in verifier):
        return Response({
            'error': 'verifier_hash doit être un SHA-256 hexadécimal'
        }, status=status.HTTP_400_BAD_REQUEST)

    rotation_verifier = (data.get('rotation_verifier_hash') or '').strip().lower()
    if rotation_verifier and (
            len(rotation_verifier) != 64 or
            any(c not in '0123456789abcdef' for c in rotation_verifier)):
        return Response({
            'error': 'rotation_verifier_hash doit être un SHA-256 hexadécimal'
        }, status=status.HTTP_400_BAD_REQUEST)

    if existante is not None:
        if version != existante.key_version:
            return Response({
                'error': (
                    'La rotation de clé n’est pas disponible : elle exigerait '
                    'de ré-emballer toutes les clés de contenu. Publiez la '
                    'même version à l’identique ou contactez le support.'
                ),
                'code': 'e2ee_rotation_unavailable',
                'current_version': existante.key_version,
            }, status=status.HTTP_409_CONFLICT)
        if version == existante.key_version:
            identique = (
                existante.wrapped_umk == data.get('wrapped_umk') and
                existante.wrap_nonce == data.get('wrap_nonce') and
                existante.verifier_hash == verifier and
                existante.kdf == data.get('kdf')
            )
            if not identique:
                return Response({
                    'error': 'Version de clé déjà publiée avec un contenu différent',
                    'current_version': existante.key_version,
                }, status=status.HTTP_409_CONFLICT)
            return Response({'exists': True, **_enveloppe_json(existante)})

    enveloppe = existante or UserKeyEnvelope(user=request.user)
    enveloppe.owner_public_id = owner
    enveloppe.key_version = version
    enveloppe.format = FORMAT_ATTENDU
    enveloppe.kdf = data['kdf']
    enveloppe.wrapped_umk = data['wrapped_umk']
    enveloppe.wrap_nonce = data['wrap_nonce']
    enveloppe.verifier_hash = verifier
    if rotation_verifier:
        enveloppe.rotation_verifier_hash = rotation_verifier
    if enveloppe.activated_at is None:
        enveloppe.activated_at = timezone.now()
    enveloppe.save()

    return Response({'exists': True, **_enveloppe_json(enveloppe)})


# ── Étape 3 : blobs de contenus chiffrés ────────────────────────────────────

FORMAT_CONTENU = 'muhtasari-e2ee-content-v1'
LONGUEUR_CEK_EMBALLEE = 48
MAX_CONTENU_OCTETS = 2 * 1024 * 1024
KINDS_AUTORISES = {'summary', 'transcription', 'exercise', 'attempt'}


def _content_json(blob):
    return {
        'content_id': str(blob.content_id),
        'kind': blob.kind,
        'format': blob.format,
        'key_version': blob.key_version,
        'nonce': blob.nonce,
        'ciphertext': blob.ciphertext,
        'wrapped_cek': blob.wrapped_cek,
        'wrap_nonce': blob.wrap_nonce,
        'sha256': blob.sha256,
        'size': blob.size,
        'deleted': blob.deleted,
        'updated_at': blob.updated_at.isoformat(),
    }


def _valider_operation(op):
    action = op.get('action')
    if action not in ('upsert', 'delete'):
        return None, 'Action inconnue'
    try:
        content_id = uuid.UUID(str(op.get('content_id')))
    except (TypeError, ValueError):
        return None, 'content_id invalide'
    kind = op.get('kind')
    if kind not in KINDS_AUTORISES:
        return None, 'kind invalide'
    try:
        version = int(op.get('key_version', 1))
    except (TypeError, ValueError):
        return None, 'key_version invalide'
    if version < 1:
        return None, 'key_version invalide'

    if action == 'delete':
        return {
            'action': action, 'content_id': content_id, 'kind': kind,
            'key_version': version, 'client_updated_at': op.get('client_updated_at'),
        }, None

    if op.get('format') != FORMAT_CONTENU:
        return None, 'Format de contenu inconnu'
    if _b64(op.get('nonce'), LONGUEUR_NONCE) is None:
        return None, 'nonce invalide'
    if _b64(op.get('wrap_nonce'), LONGUEUR_NONCE) is None:
        return None, 'wrap_nonce invalide'
    if _b64(op.get('wrapped_cek'), LONGUEUR_CEK_EMBALLEE) is None:
        return None, 'wrapped_cek invalide'
    try:
        chiffre = base64.b64decode(op.get('ciphertext') or '', validate=True)
    except (binascii.Error, ValueError):
        return None, 'ciphertext base64 invalide'
    if len(chiffre) < 16 or len(chiffre) > MAX_CONTENU_OCTETS:
        return None, 'Taille de contenu invalide'

    return {
        'action': action, 'content_id': content_id, 'kind': kind,
        'format': op.get('format'), 'key_version': version,
        'nonce': op.get('nonce'), 'ciphertext': op.get('ciphertext'),
        'wrapped_cek': op.get('wrapped_cek'),
        'wrap_nonce': op.get('wrap_nonce'),
        'sha256': hashlib.sha256(chiffre).hexdigest(),
        'size': len(chiffre),
        'client_updated_at': op.get('client_updated_at'),
    }, None


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def content_push(request):
    operations = request.data.get('operations') or []
    if not isinstance(operations, list) or not operations:
        return Response({'error': 'operations doit être une liste non vide'},
                        status=status.HTTP_400_BAD_REQUEST)
    if len(operations) > 100:
        return Response({'error': 'Maximum 100 opérations par requête'},
                        status=status.HTTP_400_BAD_REQUEST)

    resultats = []
    for op in operations:
        valide, erreur = _valider_operation(op)
        if erreur:
            resultats.append({
                'content_id': op.get('content_id'), 'status': 'rejected',
                'error': erreur,
            })
            continue
        with transaction.atomic():
            existant = EncryptedContent.objects.select_for_update().filter(
                user=request.user, content_id=valide['content_id'],
            ).first()

            if valide['action'] == 'delete':
                if existant is None:
                    existant = EncryptedContent.objects.create(
                        user=request.user,
                        content_id=valide['content_id'],
                        kind=valide['kind'],
                        key_version=valide['key_version'],
                        deleted=True,
                        ciphertext='', wrapped_cek='', nonce='',
                        wrap_nonce='', size=0,
                    )
                else:
                    existant.deleted = True
                    existant.ciphertext = ''
                    existant.wrapped_cek = ''
                    existant.nonce = ''
                    existant.wrap_nonce = ''
                    existant.size = 0
                    existant.key_version = max(
                        existant.key_version, valide['key_version'])
                    existant.save()
                resultats.append({
                    'content_id': str(existant.content_id), 'status': 'applied',
                    'key_version': existant.key_version, 'deleted': True,
                })
                continue

            if existant is not None and valide['key_version'] < existant.key_version:
                resultats.append({
                    'content_id': str(existant.content_id), 'status': 'conflict',
                    'error': 'Version inférieure à celle du serveur',
                    'content': _content_json(existant),
                })
                continue

            if (existant is not None and
                    valide['key_version'] == existant.key_version):
                identique = (
                    existant.ciphertext == valide['ciphertext'] and
                    existant.wrapped_cek == valide['wrapped_cek'] and
                    existant.nonce == valide['nonce'] and
                    existant.wrap_nonce == valide['wrap_nonce'] and
                    existant.kind == valide['kind']
                )
                if not identique:
                    resultats.append({
                        'content_id': str(existant.content_id),
                        'status': 'conflict',
                        'error': 'Version déjà publiée avec un contenu différent',
                        'content': _content_json(existant),
                    })
                    continue
                resultats.append({
                    'content_id': str(existant.content_id), 'status': 'applied',
                    'key_version': existant.key_version, 'deleted': False,
                })
                continue

            blob = existant or EncryptedContent(
                user=request.user, content_id=valide['content_id'])
            blob.kind = valide['kind']
            blob.format = valide['format']
            blob.key_version = valide['key_version']
            blob.nonce = valide['nonce']
            blob.ciphertext = valide['ciphertext']
            blob.wrapped_cek = valide['wrapped_cek']
            blob.wrap_nonce = valide['wrap_nonce']
            blob.sha256 = valide['sha256']
            blob.size = valide['size']
            blob.deleted = False
            blob.client_updated_at = parse_datetime(
                valide['client_updated_at'] or '')
            blob.save()
            resultats.append({
                'content_id': str(blob.content_id), 'status': 'applied',
                'key_version': blob.key_version, 'deleted': False,
                'sha256': blob.sha256,
            })

    return Response({
        'results': resultats,
        'server_time': timezone.now().isoformat(),
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def content_pull(request):
    depuis = parse_datetime(request.query_params.get('since') or '')
    blobs = EncryptedContent.objects.filter(user=request.user)
    kind = request.query_params.get('kind')
    if kind:
        if kind not in KINDS_AUTORISES:
            return Response({'error': 'kind invalide'},
                            status=status.HTTP_400_BAD_REQUEST)
        blobs = blobs.filter(kind=kind)
    if depuis:
        blobs = blobs.filter(updated_at__gt=depuis)
    return Response({
        'server_time': timezone.now().isoformat(),
        'contents': [_content_json(b) for b in blobs.order_by('updated_at')],
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def content_detail(request, content_id):
    try:
        identifiant = uuid.UUID(str(content_id))
    except (TypeError, ValueError):
        return Response({'error': 'content_id invalide'},
                        status=status.HTTP_400_BAD_REQUEST)
    blob = EncryptedContent.objects.filter(
        user=request.user, content_id=identifiant, deleted=False,
    ).first()
    if blob is None:
        return Response({'error': 'Contenu introuvable'},
                        status=status.HTTP_404_NOT_FOUND)
    return Response(_content_json(blob))


# ── Étape 4 : résultat IA éphémère chiffré ──────────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def job_detail(request, job_id):
    try:
        identifiant = uuid.UUID(str(job_id))
    except (TypeError, ValueError):
        return Response({'error': 'job_id invalide'},
                        status=status.HTTP_400_BAD_REQUEST)

    job = EphemeralJob.objects.filter(
        user=request.user, job_id=identifiant,
    ).first()
    if job is None:
        return Response({'error': 'Job introuvable'},
                        status=status.HTTP_404_NOT_FOUND)

    if job.status == 'pending':
        if timezone.now() > job.expires_at:
            job.status = 'expired'
            job.save(update_fields=['status'])
            return Response({'status': 'expired'},
                            status=status.HTTP_410_GONE)
        return Response({'status': 'pending'},
                        status=status.HTTP_202_ACCEPTED)

    if job.status == 'failed':
        return Response({'status': 'failed', 'error': job.error},
                        status=status.HTTP_400_BAD_REQUEST)

    if job.status == 'consumed':
        return Response({'error': 'Résultat déjà récupéré'},
                        status=status.HTTP_410_GONE)

    if job.status == 'expired' or timezone.now() > job.expires_at:
        job.status = 'expired'
        job.ciphertext = ''
        job.save(update_fields=['status', 'ciphertext'])
        return Response({'status': 'expired'},
                        status=status.HTTP_410_GONE)

    if job.status != 'completed' or not job.ciphertext:
        return Response({'status': job.status},
                        status=status.HTTP_202_ACCEPTED)

    resultat = {
        'status': 'completed',
        'job_id': str(job.job_id),
        'server_public_key': job.server_public_key,
        'nonce': job.nonce,
        'ciphertext': job.ciphertext,
    }
    job.status = 'consumed'
    job.consumed_at = timezone.now()
    job.ciphertext = ''
    job.save(update_fields=['status', 'consumed_at', 'ciphertext'])
    return Response(resultat)


# ── Étape 6 : migration assistée (aucune purge) ────────────────────────────

@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def migration_report(request):
    from .e2ee_migration import rapport
    return Response(rapport(request.user))


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def migration_export(request):
    from .e2ee_migration import exporter
    items = request.data.get('items') or []
    if not isinstance(items, list) or not items:
        return Response({'error': 'items doit être une liste non vide'},
                        status=status.HTTP_400_BAD_REQUEST)
    if len(items) > 200:
        return Response({'error': 'Maximum 200 éléments par requête'},
                        status=status.HTTP_400_BAD_REQUEST)
    return Response({'items': exporter(request.user, items)})


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def migration_confirm(request):
    from .e2ee_migration import confirmer
    items = request.data.get('items') or []
    if not isinstance(items, list) or not items:
        return Response({'error': 'items doit être une liste non vide'},
                        status=status.HTTP_400_BAD_REQUEST)
    return Response({'results': confirmer(request.user, items)})


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def migration_cancel(request):
    from .e2ee_migration import annuler
    items = request.data.get('items') or []
    return Response({'cancelled': annuler(request.user, items)})


# ── Rotation complète de l'UMK (étape post-revue) ──────────────────────────

def _valider_enveloppe_rotation(data, profile, version_attendue):
    if data.get('format') != FORMAT_ATTENDU:
        return None, 'Format d’enveloppe inconnu'
    owner = (data.get('owner_public_id') or '').strip().upper()
    if not profile.public_id or owner != profile.public_id:
        return None, "L'identifiant public ne correspond pas au compte"
    try:
        version = int(data.get('key_version'))
    except (TypeError, ValueError):
        return None, 'key_version invalide'
    if version != version_attendue:
        return None, 'Version de rotation invalide'
    erreur_kdf = _valider_kdf(data.get('kdf'))
    if erreur_kdf:
        return None, erreur_kdf
    if _b64(data.get('wrapped_umk'), LONGUEUR_UMK_EMBALLEE) is None:
        return None, 'wrapped_umk invalide'
    if _b64(data.get('wrap_nonce'), LONGUEUR_NONCE) is None:
        return None, 'wrap_nonce invalide'
    verifier = (data.get('verifier_hash') or '').strip().lower()
    rotation_verifier = (data.get('rotation_verifier_hash') or '').strip().lower()
    for nom, valeur in (('verifier_hash', verifier),
                        ('rotation_verifier_hash', rotation_verifier)):
        if len(valeur) != 64 or any(c not in '0123456789abcdef' for c in valeur):
            return None, f'{nom} invalide'
    return {
        'format': FORMAT_ATTENDU,
        'owner_public_id': owner,
        'key_version': version,
        'kdf': data['kdf'],
        'wrapped_umk': data['wrapped_umk'],
        'wrap_nonce': data['wrap_nonce'],
        'verifier_hash': verifier,
        'rotation_verifier_hash': rotation_verifier,
    }, None


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
@e2ee_required
def rotate_key(request):
    """Rotation UMK : preuve de l'ancienne clé + rewrap de toutes les CEK."""
    import hmac as hmac_lib

    profile = request.user.profile
    existante = UserKeyEnvelope.objects.filter(user=request.user).first()
    if existante is None:
        return Response({'error': 'Aucune clé E2EE à faire tourner'},
                        status=status.HTTP_404_NOT_FOUND)
    if not existante.rotation_verifier_hash:
        return Response({
            'error': 'Rotation indisponible : clé créée sans preuve de rotation',
            'code': 'e2ee_rotation_not_provisioned',
        }, status=status.HTTP_409_CONFLICT)

    try:
        preuve = base64.b64decode(request.data.get('rotation_proof') or '',
                                  validate=True)
    except (binascii.Error, ValueError):
        return Response({'error': 'rotation_proof invalide'},
                        status=status.HTTP_400_BAD_REQUEST)
    if len(preuve) != 32:
        return Response({'error': 'rotation_proof doit faire 32 octets'},
                        status=status.HTTP_400_BAD_REQUEST)
    empreinte = hashlib.sha256(preuve).hexdigest()
    if not hmac_lib.compare_digest(empreinte, existante.rotation_verifier_hash):
        return Response({'error': 'Preuve de rotation invalide'},
                        status=status.HTTP_403_FORBIDDEN)

    nouvelle, erreur = _valider_enveloppe_rotation(
        request.data.get('new_envelope') or {}, profile,
        existante.key_version + 1)
    if erreur:
        return Response({'error': erreur},
                        status=status.HTTP_400_BAD_REQUEST)

    rewraps = request.data.get('rewrapped_contents') or []
    if not isinstance(rewraps, list):
        return Response({'error': 'rewrapped_contents invalide'},
                        status=status.HTTP_400_BAD_REQUEST)

    blobs = {str(b.content_id): b for b in EncryptedContent.objects.filter(
        user=request.user, deleted=False)}
    fournis = {}
    for item in rewraps:
        try:
            cid = str(uuid.UUID(str(item.get('content_id'))))
        except (TypeError, ValueError):
            return Response({'error': 'content_id invalide'},
                            status=status.HTTP_400_BAD_REQUEST)
        if cid not in blobs:
            return Response({'error': f'Contenu inconnu: {cid}'},
                            status=status.HTTP_400_BAD_REQUEST)
        if _b64(item.get('wrapped_cek'), LONGUEUR_CEK_EMBALLEE) is None:
            return Response({'error': f'wrapped_cek invalide: {cid}'},
                            status=status.HTTP_400_BAD_REQUEST)
        if _b64(item.get('wrap_nonce'), LONGUEUR_NONCE) is None:
            return Response({'error': f'wrap_nonce invalide: {cid}'},
                            status=status.HTTP_400_BAD_REQUEST)
        try:
            version = int(item.get('key_version'))
        except (TypeError, ValueError):
            return Response({'error': f'key_version invalide: {cid}'},
                            status=status.HTTP_400_BAD_REQUEST)
        # `key_version` du blob est la version de FORMAT du contenu : elle
        # ne change pas lors d'une rotation d'UMK, sinon l'AAD du chiffré
        # changerait et le contenu deviendrait indéchiffrable.
        if version != blobs[cid].key_version:
            return Response({'error': f'Version de contenu invalide: {cid}'},
                            status=status.HTTP_400_BAD_REQUEST)
        fournis[cid] = item

    if set(fournis) != set(blobs):
        manquants = sorted(set(blobs) - set(fournis))
        return Response({
            'error': 'Tous les contenus doivent être ré-emballés',
            'missing': manquants,
        }, status=status.HTTP_400_BAD_REQUEST)

    with transaction.atomic():
        for cid, item in fournis.items():
            EncryptedContent.objects.filter(
                user=request.user, content_id=cid, deleted=False,
            ).update(
                wrapped_cek=item['wrapped_cek'],
                wrap_nonce=item['wrap_nonce'],
                updated_at=timezone.now(),
            )
        existante.owner_public_id = nouvelle['owner_public_id']
        existante.key_version = nouvelle['key_version']
        existante.kdf = nouvelle['kdf']
        existante.wrapped_umk = nouvelle['wrapped_umk']
        existante.wrap_nonce = nouvelle['wrap_nonce']
        existante.verifier_hash = nouvelle['verifier_hash']
        existante.rotation_verifier_hash = nouvelle['rotation_verifier_hash']
        existante.save()

    return Response({'exists': True, **_enveloppe_json(existante)})
