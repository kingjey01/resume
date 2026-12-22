"""Cache serveur du profil utilisateur (par compte) + validation ETag."""
import copy
import hashlib
import json
import logging

from django.conf import settings as django_settings
from django.core.cache import cache
from django.http import HttpResponseNotModified
from rest_framework.response import Response

from .serializers import UserSerializer

logger = logging.getLogger(__name__)
PROFILE_CACHE_TTL = 300  # secondes
_cache_en_panne = False


def _cle(user_id):
    return f'profile_api_v1_u{user_id}'


def invalider_profil_cache(user_id):
    global _cache_en_panne
    if not user_id or _cache_en_panne:
        return
    try:
        cache.delete(_cle(user_id))
    except Exception:
        # Cache momentanément indisponible (ex. Redis absent en test) : on
        # court-circuite les appels suivants au lieu d'attendre un timeout
        # à chaque sauvegarde de profil.
        _cache_en_panne = True


def profil_serialise(user):
    """Données de profil (sans contexte de requête) mises en cache par compte."""
    global _cache_en_panne
    cle = _cle(user.id)
    data = None
    if not _cache_en_panne:
        try:
            data = cache.get(cle)
        except Exception:
            _cache_en_panne = True
            data = None
    if data is None:
        data = dict(UserSerializer(user).data)
        if not _cache_en_panne:
            try:
                cache.set(cle, data, PROFILE_CACHE_TTL)
            except Exception:
                _cache_en_panne = True
    return data


def _etag(data):
    brut = json.dumps(data, sort_keys=True, default=str, ensure_ascii=False)
    return '"' + hashlib.md5(brut.encode('utf-8')).hexdigest() + '"'


def reponse_profil_cache(request, user):
    """Réponse profil avec ETag / If-None-Match (304) et cache serveur."""
    data = copy.deepcopy(profil_serialise(user))
    etag = _etag(data)
    inm = (request.headers.get('If-None-Match') or '').strip()
    if inm and (inm == etag or inm == f'W/{etag}'):
        reponse = HttpResponseNotModified()
        reponse['ETag'] = etag
        reponse['Cache-Control'] = 'private, no-cache'
        reponse['Vary'] = 'Authorization'
        return reponse

    # URL photo absolue pour le client, sans stocker l'hôte en cache.
    try:
        profil = data.get('profile')
        if isinstance(profil, dict):
            photo = profil.get('profile_picture')
            if photo and str(photo).startswith('/'):
                absolue = request.build_absolute_uri(str(photo))
                if absolue.startswith('http://'):
                    hote_prod = 'resumecours.gestionhospitaliare.site' in absolue
                    if (not django_settings.DEBUG or hote_prod or
                            request.headers.get('X-Forwarded-Proto') == 'https'):
                        absolue = 'https://' + absolue[len('http://'):]
                profil['profile_picture'] = absolue
    except Exception:
        pass

    reponse = Response(data)
    reponse['ETag'] = etag
    reponse['Cache-Control'] = 'private, max-age=0, must-revalidate'
    reponse['Vary'] = 'Authorization'
    return reponse
