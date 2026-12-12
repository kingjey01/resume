"""Récupération de compte et sauvegarde chiffrée (Prompt 3, décisions)."""
import base64
import hashlib
import json
import secrets
from datetime import timedelta

from django.conf import settings
from django.contrib.auth.hashers import check_password, make_password
from django.core.files.base import ContentFile
from django.db import transaction
from django.utils import timezone
from rest_framework import permissions, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response
from rest_framework_simplejwt.tokens import RefreshToken

from .models import AccountRecovery, EncryptedBackup, UserProfile
from .rate_limiting import enforce_send_otp_limits
from .utils import hash_otp, is_test_phone, normalize_phone

RECOVERY_TOKEN_MINUTES = 15
RECOVERY_OTP_MINUTES = 10
MAX_BACKUP_BYTES = 10 * 1024 * 1024


def _deja_utilise(phone, exclude_profile_id):
    """Vrai si le numéro (sous ses formes usuelles) appartient à un autre profil."""
    variantes = {phone}
    if phone.startswith('0'):
        variantes.add('+243' + phone[1:])
        variantes.add('243' + phone[1:])
    return UserProfile.objects.filter(phone__in=variantes).exclude(
        id=exclude_profile_id).exists()


def _hash_token(token):
    return hashlib.sha256(token.encode('utf-8')).hexdigest()


def _normaliser_code(code):
    return ''.join(c for c in (code or '').upper() if c.isalnum())


def _generer_code_recovery():
    """Secret de 160 bits : 8 groupes Base32 de 4 caractères."""
    brut = secrets.token_bytes(20)
    encode = base64.b32encode(brut).decode('ascii').rstrip('=')
    return '-'.join(encode[i:i + 4] for i in range(0, 32, 4))


def _envoyer_sms(phone, code, message):
    """Envoi SMS Keccel ; en mode test le code n'est pas envoyé."""
    if is_test_phone(phone):
        print(f'=== [TEST MODE] Récupération — code pour {phone}: {code} ===')
        return True
    try:
        import requests as http_requests

        sms_url = settings.SMS_URL
        sms_token = settings.KECCEL_SMS_TOKEN
        data = {
            'campaignId': 1,
            'routeId': 1,
            'sender': getattr(settings, 'SMS_SENDER', 'Muhtasari'),
            'mode': 'text',
            'message': message,
            'contacts': [{
                'mobile': phone.lstrip('+').strip(),
                'parameters': {'name': phone, 'otp': code},
            }],
        }
        response = http_requests.post(
            sms_url, data=json.dumps(data),
            headers={'Authorization': f'Bearer {sms_token}',
                     'Content-Type': 'application/json'},
            timeout=15,
        )
        return response.status_code in (200, 201)
    except Exception:
        return False


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def generate_recovery_code(request):
    """Génère (ou renouvelle) le code de récupération, affiché une seule fois."""
    profile = request.user.profile
    from .models import UserKeyEnvelope
    if UserKeyEnvelope.objects.filter(user=request.user).exists():
        return Response({
            'error': (
                'La rotation du code de récupération est impossible tant que '
                'le chiffrement de bout en bout est actif : elle rendrait vos '
                'contenus illisibles. Contactez le support.'
            ),
            'code': 'e2ee_key_active',
        }, status=status.HTTP_409_CONFLICT)
    code = _generer_code_recovery()
    profile.recovery_code_hash = make_password(_normaliser_code(code))
    profile.recovery_code_created_at = timezone.now()
    profile.save(update_fields=[
        'recovery_code_hash', 'recovery_code_created_at',
    ])
    return Response({
        'recovery_code': code,
        'message': (
            'Conservez ce code hors de l’application. Il ne sera plus affiché '
            'et permet de restaurer votre compte sur un nouveau téléphone.'
        ),
        'warning': 'Tout nouveau code invalide le précédent.',
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def recovery_code_status(request):
    profile = request.user.profile
    return Response({
        'exists': bool(profile.recovery_code_hash),
        'created_at': (
            profile.recovery_code_created_at.isoformat()
            if profile.recovery_code_created_at else None
        ),
    })


@api_view(['POST'])
@permission_classes([permissions.AllowAny])
def verify_recovery(request):
    """Vérifie identifiant public + code, puis délivre un jeton temporaire."""
    public_id = (request.data.get('public_id') or '').strip().upper()
    code = (request.data.get('recovery_code') or '').strip().upper()
    if not public_id or not code:
        return Response({'error': 'Identifiant et code requis'},
                        status=status.HTTP_400_BAD_REQUEST)

    profile = UserProfile.objects.filter(public_id=public_id).first()
    # Compatibilité : les anciens codes (60 bits, stockés avec séparateurs)
    # restent acceptés jusqu'à leur régénération.
    candidats = {code, _normaliser_code(code)}
    code_valide = bool(profile and profile.recovery_code_hash) and any(
        check_password(candidat, profile.recovery_code_hash)
        for candidat in candidats if candidat
    )
    if not code_valide:
        return Response({'error': 'Identifiant ou code de récupération invalide'},
                        status=status.HTTP_400_BAD_REQUEST)

    token = secrets.token_urlsafe(32)
    AccountRecovery.objects.create(
        profile=profile,
        token_hash=_hash_token(token),
        expires_at=timezone.now() + timedelta(minutes=RECOVERY_TOKEN_MINUTES),
    )
    return Response({
        'recovery_token': token,
        'expires_in_minutes': RECOVERY_TOKEN_MINUTES,
    })


def _recovery_valide(token):
    return AccountRecovery.objects.filter(
        token_hash=_hash_token(token or ''),
        expires_at__gt=timezone.now(),
    ).select_related('profile').first()


@api_view(['POST'])
@permission_classes([permissions.AllowAny])
def recovery_request_otp(request):
    """Envoie un OTP sur le NOUVEAU numéro, après preuve du code."""
    token = request.data.get('recovery_token') or ''
    phone = normalize_phone((request.data.get('phone') or '').strip())
    if not phone:
        return Response({'error': 'Numéro de téléphone requis'},
                        status=status.HTTP_400_BAD_REQUEST)

    recovery = _recovery_valide(token)
    if recovery is None:
        return Response({'error': 'Session de récupération expirée'},
                        status=status.HTTP_400_BAD_REQUEST)

    if _deja_utilise(phone, recovery.profile_id):
        return Response({'error': 'Ce numéro est déjà associé à un autre compte'},
                        status=status.HTTP_409_CONFLICT)

    blocked = enforce_send_otp_limits(request, 'recovery_otp', phone)
    if blocked:
        return blocked

    code = str(secrets.randbelow(900000) + 100000)
    recovery.phone = phone
    recovery.otp_hash = hash_otp(code)
    recovery.otp_expires = timezone.now() + timedelta(minutes=RECOVERY_OTP_MINUTES)
    recovery.attempts = 0
    recovery.save(update_fields=['phone', 'otp_hash', 'otp_expires', 'attempts'])

    envoye = _envoyer_sms(
        phone, code,
        'Bonjour #name#, votre code de récupération Muhtasari+ est : #otp# '
        '(valable 10 minutes).',
    )
    response = {
        'message': 'Code envoyé par SMS' if envoye else 'Envoi SMS indisponible',
        'phone': phone,
    }
    # Même convention que /otp/request/ : le code n'est renvoyé que pour les
    # numéros de test, jamais pour un vrai numéro.
    if is_test_phone(phone):
        response['test_mode'] = True
        response['otp_code'] = code
    return Response(response)


@api_view(['POST'])
@permission_classes([permissions.AllowAny])
def recovery_relink(request):
    """Valide l'OTP du nouveau numéro et rattache le compte à ce numéro."""
    token = request.data.get('recovery_token') or ''
    phone = normalize_phone((request.data.get('phone') or '').strip())
    otp = (request.data.get('otp') or '').strip()

    recovery = _recovery_valide(token)
    if recovery is None:
        return Response({'error': 'Session de récupération expirée'},
                        status=status.HTTP_400_BAD_REQUEST)
    if recovery.phone != phone or not recovery.otp_hash:
        return Response({'error': 'Demandez d’abord un code pour ce numéro'},
                        status=status.HTTP_400_BAD_REQUEST)
    if recovery.otp_expires is None or timezone.now() > recovery.otp_expires:
        return Response({'error': 'Code expiré'}, status=status.HTTP_400_BAD_REQUEST)
    if recovery.attempts >= settings.OTP_MAX_VERIFY_ATTEMPTS:
        return Response({'error': 'Trop de tentatives'},
                        status=status.HTTP_429_TOO_MANY_REQUESTS)

    if hash_otp(otp) != recovery.otp_hash:
        recovery.attempts += 1
        recovery.save(update_fields=['attempts'])
        return Response({'error': 'Code incorrect'},
                        status=status.HTTP_400_BAD_REQUEST)

    if _deja_utilise(phone, recovery.profile_id):
        return Response({'error': 'Ce numéro est déjà associé à un autre compte'},
                        status=status.HTTP_409_CONFLICT)

    profile = recovery.profile
    with transaction.atomic():
        profile.phone = phone
        profile.save(update_fields=['phone'])
        AccountRecovery.objects.filter(profile=profile).delete()

    refresh = RefreshToken.for_user(profile.user)
    return Response({
        'message': 'Compte récupéré',
        'access': str(refresh.access_token),
        'refresh': str(refresh),
        'phone': phone,
        'public_id': profile.public_id,
    })


@api_view(['GET', 'PUT', 'DELETE'])
@permission_classes([permissions.IsAuthenticated])
def encrypted_backup(request):
    """Sauvegarde chiffrée opaque : le serveur ne déchiffre jamais le contenu."""
    if request.method == 'GET':
        sauvegarde = EncryptedBackup.objects.filter(user=request.user).first()
        if sauvegarde is None:
            return Response({'exists': False})
        with sauvegarde.ciphertext.open('rb') as fichier:
            contenu = fichier.read()
        return Response({
            'exists': True,
            'salt': sauvegarde.salt,
            'sha256': sauvegarde.sha256,
            'size': sauvegarde.size,
            'version': sauvegarde.version,
            'updated_at': sauvegarde.updated_at.isoformat(),
            'ciphertext': base64.b64encode(contenu).decode('ascii'),
        })

    if request.method == 'DELETE':
        EncryptedBackup.objects.filter(user=request.user).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)

    salt = (request.data.get('salt') or '').strip()
    sha256_annonce = (request.data.get('sha256') or '').strip().lower()
    version = request.data.get('version', 1)
    try:
        contenu = base64.b64decode(request.data.get('ciphertext') or '', validate=True)
    except Exception:
        return Response({'error': 'ciphertext base64 invalide'},
                        status=status.HTTP_400_BAD_REQUEST)

    if not salt or len(salt) > 64:
        return Response({'error': 'sel invalide'}, status=status.HTTP_400_BAD_REQUEST)
    if len(contenu) == 0 or len(contenu) > MAX_BACKUP_BYTES:
        return Response({'error': 'Sauvegarde vide ou trop volumineuse'},
                        status=status.HTTP_400_BAD_REQUEST)
    sha256_calcule = hashlib.sha256(contenu).hexdigest()
    if sha256_annonce and sha256_annonce != sha256_calcule:
        return Response({'error': 'Empreinte SHA-256 invalide'},
                        status=status.HTTP_400_BAD_REQUEST)

    sauvegarde, _ = EncryptedBackup.objects.get_or_create(user=request.user)
    sauvegarde.salt = salt
    sauvegarde.sha256 = sha256_calcule
    sauvegarde.size = len(contenu)
    sauvegarde.version = int(version)
    sauvegarde.ciphertext.save(
        f'backup_{request.user.id}_{timezone.now().strftime("%Y%m%d%H%M%S")}.bin',
        ContentFile(contenu),
        save=False,
    )
    sauvegarde.save()
    return Response({
        'message': 'Sauvegarde chiffrée enregistrée',
        'sha256': sha256_calcule,
        'size': len(contenu),
        'version': sauvegarde.version,
        'updated_at': sauvegarde.updated_at.isoformat(),
    })
