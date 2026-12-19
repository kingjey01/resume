"""Envoi des SMS OTP via l'API Keccel kcl-message.

API officielle :
POST https://api.keccel.net/kcl-message
Corps JSON : {to, from, message, token}
Réponse 200 : {"status":"SENT","messageID":"…","description":"…"}
Le token n'est jamais journalisé.
"""
import json
import logging
import re

import requests
from django.conf import settings

logger = logging.getLogger(__name__)

KECCEL_DEFAULT_URL = 'https://api.keccel.net/kcl-message'


def formater_destinataire_sms(phone):
    """Normalise le numéro pour Keccel (international sans +, ex. 243996816806)."""
    brut = str(phone or '').strip()
    chiffres = re.sub(r'[\s\-\.\(\)]', '', brut)
    if chiffres.startswith('+'):
        chiffres = chiffres[1:]
    if chiffres.startswith('00'):
        chiffres = chiffres[2:]
    if not chiffres.isdigit():
        return chiffres
    if chiffres.startswith('243') and len(chiffres) == 12:
        return chiffres
    if len(chiffres) == 10 and chiffres.startswith('0'):
        return '243' + chiffres[1:]
    if len(chiffres) == 9:
        return '243' + chiffres
    return chiffres


def _masquer(phone):
    dest = str(phone or '')
    if len(dest) <= 4:
        return '***'
    return dest[:3] + '***' + dest[-3:]


def envoyer_sms_keccel(to, message, *,
                       from_sender=None, token=None, url=None):
    """Envoie un SMS via l'API Keccel. Retourne un dict exploitable."""
    url = (url or getattr(settings, 'SMS_URL', '') or
           KECCEL_DEFAULT_URL).strip()
    token = (token if token is not None
             else (getattr(settings, 'KECCEL_SMS_TOKEN', '') or '')).strip()
    sender = (from_sender or getattr(settings, 'SMS_SENDER', '')
              or 'Muhtasari').strip()
    destinataire = formater_destinataire_sms(to)

    if not token:
        logger.warning('[SMS Keccel] token absent — envoi impossible')
        return {'sent': False, 'error': 'Service SMS non configuré.',
                'status_code': None, 'status': None, 'message_id': None}
    if not destinataire or not message:
        return {'sent': False, 'error': 'Destinataire ou message invalide.',
                'status_code': None, 'status': None, 'message_id': None}

    payload = {'to': destinataire, 'from': sender,
               'message': message, 'token': token}
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json'}
    try:
        response = requests.post(
            url, data=json.dumps(payload), headers=headers, timeout=15)
    except requests.Timeout:
        logger.warning('[SMS Keccel] timeout vers=%s endpoint=%s',
                       _masquer(destinataire), url)
        return {'sent': False, 'error': 'Délai SMS dépassé.',
                'status_code': None, 'status': None, 'message_id': None}
    except requests.RequestException as exc:
        logger.warning('[SMS Keccel] erreur réseau vers=%s type=%s',
                       _masquer(destinataire), type(exc).__name__)
        return {'sent': False, 'error': 'Connexion au service SMS impossible.',
                'status_code': None, 'status': None, 'message_id': None}

    try:
        data = response.json()
    except ValueError:
        data = {}
    statut = data.get('status') if isinstance(data, dict) else None
    message_id = data.get('messageID') if isinstance(data, dict) else None
    description = (data.get('description') or data.get('message')
                   if isinstance(data, dict) else None)
    logger.info(
        '[SMS Keccel] vers=%s endpoint=%s http=%s status=%s messageID=%s '
        'description=%s',
        _masquer(destinataire), url, response.status_code, statut,
        message_id, str(description or '')[:160])
    envoye = (response.status_code == 200 and
              str(statut or '').upper() == 'SENT')
    if not envoye:
        erreur = description or f'Réponse SMS invalide (HTTP {response.status_code}).'
        return {'sent': False, 'error': str(erreur),
                'status_code': response.status_code, 'status': statut,
                'message_id': message_id}
    return {'sent': True, 'error': None, 'status_code': 200,
            'status': statut, 'message_id': message_id,
            'description': description}
