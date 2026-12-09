"""Jeton d'upload court pour le moteur de transfert natif (tâche 78).

Le jeton d'accès principal ne doit jamais être persisté dans la base du plugin
`background_downloader` (Android WorkManager / iOS URLSession) ni dans une
requête Background Fetch. On délivre donc un jeton opaque, lié au compte et à
la clé d'idempotence, à durée courte, et on n'en stocke que l'empreinte.
"""

import hashlib
import secrets
from datetime import timedelta

from django.conf import settings
from django.utils import timezone
from rest_framework.authentication import BaseAuthentication
from rest_framework.exceptions import AuthenticationFailed, PermissionDenied

from .models import UploadToken


def _duree_validite():
    heures = getattr(settings, 'UPLOAD_TOKEN_LIFETIME_HOURS', 6)
    try:
        heures = int(heures)
    except (TypeError, ValueError):
        heures = 6
    if heures <= 0:
        heures = 6
    return timedelta(hours=heures)


def hacher_jeton(jeton):
    return hashlib.sha256(str(jeton).encode('utf-8')).hexdigest()


def generer_jeton_upload(user, idempotence_key):
    """Crée/remplace le jeton d'upload d'un transfert et retourne le clair.

    Le clair n'est retourné qu'une fois ; la base ne contient que son empreinte.
    Le jeton d'un même (compte, clé) est remplacé : l'ancien devient invalide.
    """
    maintenant = timezone.now()
    expires_at = maintenant + _duree_validite()

    # Nettoyage opportuniste : les jetons expirés de ce compte ne servent plus.
    UploadToken.objects.filter(
        user=user, expires_at__lte=maintenant
    ).delete()

    clair = secrets.token_urlsafe(32)
    UploadToken.objects.update_or_create(
        user=user,
        idempotence_key=str(idempotence_key),
        defaults={
            'token_hash': hacher_jeton(clair),
            'expires_at': expires_at,
            'used_at': None,
            'session': None,
        },
    )
    return clair, expires_at


class UploadTokenAuthentication(BaseAuthentication):
    """Authentifie le moteur natif via l'en-tête `X-Upload-Token`.

    L'absence de l'en-tête laisse les autres authentifications (JWT) faire
    leur travail : les clients de repli et l'interface continuent d'utiliser
    le jeton d'accès principal, sans métadonnées persistantes de plugin.
    """

    def authenticate(self, request):
        clair = request.headers.get('X-Upload-Token') or request.META.get(
            'HTTP_X_UPLOAD_TOKEN'
        )
        if not clair:
            return None

        try:
            token = UploadToken.objects.select_related('user').get(
                token_hash=hacher_jeton(clair)
            )
        except UploadToken.DoesNotExist:
            raise AuthenticationFailed("Jeton d'upload invalide.")

        if not token.est_valide():
            raise AuthenticationFailed("Jeton d'upload expiré.")
        if not token.user.is_active:
            raise AuthenticationFailed("Compte inactif.")

        # request.auth devient le modèle UploadToken : la vue peut vérifier
        # la clé d'idempotence qui lui est liée.
        return (token.user, token)


def verifier_jeton_pour_transfert(request, idempotence_key):
    """Contrôle que le jeton d'upload appartient bien à cette transaction.

    Retourne `None` pour une requête JWT classique. Lève 403 si un jeton
    d'upload est utilisé avec une autre clé d'idempotence.
    """
    token = request.auth
    if not isinstance(token, UploadToken):
        return None

    if str(idempotence_key) != token.idempotence_key:
        raise PermissionDenied(
            "Ce jeton d'upload ne correspond pas à cette transaction."
        )
    if not token.est_valide():
        raise AuthenticationFailed("Jeton d'upload expiré.")
    return token


def marquer_jeton_utilise(token, session=None):
    """Audit : le transfert a une session serveur (créée ou reprise)."""
    if not isinstance(token, UploadToken):
        return
    champs = []
    if token.used_at is None:
        token.used_at = timezone.now()
        champs.append('used_at')
    if session is not None and token.session_id != session.id:
        token.session = session
        champs.append('session')
    if champs:
        token.save(update_fields=champs)
