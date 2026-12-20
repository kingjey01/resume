"""API des forfaits d'heures, portefeuille et historique."""
import json
import logging
import uuid

import requests
from django.conf import settings
from django.utils import timezone
from rest_framework import permissions, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from .hours import config_parrainage, forfaits_actifs, get_wallet
from .models import HourCreditTransaction, HourPack, Purchase

logger_fp = logging.getLogger(__name__)


def _transaction_dict(t):
    return {
        'id': t.id, 'operation': t.operation, 'seconds': t.seconds,
        'minutes': round(abs(t.seconds) / 60.0, 2),
        'balance_before': t.balance_before, 'balance_after': t.balance_after,
        'status': t.status, 'source': t.source, 'reference': t.reference,
        'session_id': t.session_id, 'purchase_id': t.purchase_id,
        'metadata': t.metadata, 'created_at': t.created_at.isoformat(),
    }


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def hour_packs_view(request):
    packs = [{
        **p, 'price': str(p['price']), 'seconds': int(p['minutes']) * 60,
    } for p in forfaits_actifs()]
    return Response({'packs': packs})


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def hour_wallet_view(request):
    w = get_wallet(request.user)
    tx = HourCreditTransaction.objects.filter(user=request.user).select_related(
        'session', 'purchase')[:200]
    cfg = config_parrainage()
    return Response({
        'solde_secondes': w.available_seconds,
        'solde_minutes': round(w.available_seconds / 60.0, 2),
        'essai_secondes': w.trial_seconds,
        'bonus_secondes': w.bonus_seconds,
        'achete_secondes': w.purchased_seconds,
        'essai_minutes': round(w.trial_seconds / 60.0, 2),
        'bonus_minutes': round(w.bonus_seconds / 60.0, 2),
        'achete_minutes': round(w.purchased_seconds / 60.0, 2),
        'parrainage': {
            'bonus_inscription_minutes': cfg['signup_bonus_minutes'],
            'bonus_parrain_minutes': cfg['referral_bonus_minutes'],
            'seuil_achat_eligible_minutes': cfg['referral_min_eligible_minutes'],
        },
        'transactions': [_transaction_dict(t) for t in tx],
    })


@api_view(['GET'])
@permission_classes([permissions.IsAuthenticated])
def hour_history_view(request):
    tx = HourCreditTransaction.objects.filter(user=request.user).select_related(
        'session', 'purchase')[:200]
    return Response({'transactions': [_transaction_dict(t) for t in tx]})


@api_view(['POST'])
@permission_classes([permissions.IsAuthenticated])
def purchase_hour_pack_view(request, pack_id):
    """Achat d'un forfait : prix, volume et devise viennent de la base."""
    pack = HourPack.objects.filter(pk=pack_id, is_active=True).first()
    if pack is None:
        logger_fp.warning('FLEXPAY_PURCHASE_BLOCKED raison=forfait_indisponible pack_id=%s user=%s', pack_id, request.user.id)
        return Response({'error': "Forfait indisponible."}, status=400)
    logger_fp.info('FLEXPAY_PURCHASE_START user=%s pack_id=%s pack=%s price=%s %s', request.user.id, pack.id, pack.nom, pack.price, pack.currency)
    payment_method = str(request.data.get('payment_method') or 'mobile_money').lower()
    if payment_method not in ('mobile_money', 'card'):
        payment_method = 'mobile_money'
    phone = str(request.data.get('phone_number') or '').strip()
    if payment_method == 'mobile_money' and not phone:
        return Response({'error': 'Numéro de téléphone requis.'}, status=400)
    # Le client ne peut imposer ni prix ni volume : seuls pack.* comptent.
    reference = str(uuid.uuid4())
    purchase = Purchase.objects.create(
        user=request.user, payer=request.user, source='flexpay',
        hour_pack=pack, hour_pack_name=pack.nom,
        hour_pack_minutes=pack.minutes, hour_pack_seconds=pack.seconds,
        amount=pack.price, service_amount=pack.price,
        payment_currency=pack.currency, payment_method=payment_method,
        status='pending', transaction_id=reference,
    )
    try:
        from .flexpay_integration import _flexpay_configuration
        from .beneficiary import normaliser_numero_flexpay
    except Exception:
        _flexpay_configuration = None
        normaliser_numero_flexpay = lambda x: None
    logger_fp.info('FLEXPAY_PURCHASE_METHOD user=%s ref=%s method=%s', request.user.id, reference, payment_method)
    phone_norm = ''
    if payment_method == 'mobile_money':
        phone_norm = normaliser_numero_flexpay(phone) or ''
        if not phone_norm:
            logger_fp.warning('FLEXPAY_PURCHASE_BLOCKED raison=telephone_invalide user=%s ref=%s', request.user.id, reference)
            return Response({
                'error': 'Numéro de téléphone invalide. Formats acceptés : '
                         '0996816806, 996816806, 243996816806, +243996816806.'
            }, status=400)
    url_token = _flexpay_configuration() if _flexpay_configuration else (None, None)
    url, token = url_token if isinstance(url_token, tuple) else (None, None)
    if not token:
        import logging as _l
        _l.getLogger(__name__).warning(
            '[FlexPay][init] ref=%s token_absent endpoint=%s', reference, url)
        print(f'[FlexPay][init] ref={reference} token_absent endpoint={url}', flush=True)
        # Pas de fournisseur configuré (tests/développement) : le paiement
        # reste en attente, jamais crédité sans confirmation.
        return Response({
            'purchase_id': purchase.id, 'transaction_id': reference,
            'status': 'pending', 'amount': str(pack.price),
            'currency': pack.currency, 'minutes': pack.minutes,
            'message': 'Paiement en attente de confirmation fournisseur.',
        }, status=201)
    try:
        import logging as _logging
        import time as _time
        _log = _logging.getLogger(__name__)
        callbacks = getattr(settings, 'URL_CALLBACK', [])
        if getattr(settings, 'DEBUG', False):
            # Environnement local/tunnel : le callback doit revenir vers le
            # serveur qui traite la requête (hôte public du tunnel).
            hote = request.get_host()
            schema = 'https' if ('trycloudflare.com' in hote or
                                 request.headers.get('X-Forwarded-Proto') == 'https'
                                 or request.is_secure()) else request.scheme
            callback_host = f'{schema}://{hote}'
        else:
            callback_host = ('https://resumecours.gestionhospitaliare.site' if 'https://resumecours.gestionhospitaliare.site' in callbacks else (callbacks[0] if callbacks else ''))
        callback_url = f"{callback_host}/api/flexpay-callback/" if callback_host else ''
        retour = getattr(
            settings, 'FLEXPAY_CARD_RETURN_URL',
            'https://app.muhtasari.com/#/paiement')
        payload = {
            'merchant': getattr(settings, 'FLEXPAY_MERCHANT', 'DJANGO'),
            'type': '2' if payment_method == 'card' else '1',
            'reference': reference, 'amount': str(pack.price),
            'currency': pack.currency, 'callback_url': callback_url,
        }
        if payment_method == 'card':
            payload.update({
                'approve_url': f'{retour}/approuve',
                'cancel_url': f'{retour}/annule',
                'decline_url': f'{retour}/refuse',
            })
        else:
            payload['phone'] = phone_norm
        debut = _time.time()
        _log.info('[FlexPay][init] ref=%s endpoint=%s type=%s amount=%s currency=%s',
                  reference, url, payload['type'], pack.price, pack.currency)
        _log.info('FLEXPAY_INIT_REQUEST ref=%s endpoint=%s type=%s amount=%s currency=%s phone_prefix=%s keys=%s',
                  reference, url, payload['type'], pack.price, pack.currency,
                  phone_norm[:5], sorted(payload.keys()))
        print(f'[FlexPay][init] ref={reference} endpoint={url} '
              f'type={payload["type"]} method={payment_method} '
              f'amount={pack.price} currency={pack.currency} '
              f'token_present={bool(token)} keys={sorted(payload.keys())} '
              f'callback_url={callback_url} phone_len={len(phone_norm)} phone_intl={phone_norm.startswith("243")} phone_prefix={phone_norm[:5]}', flush=True)
        resp = requests.post(
            url, headers={'Content-Type': 'application/json',
                          'Authorization': f'Bearer {token}'},
            json=payload, timeout=15)
        duree = round(_time.time() - debut, 3)
        _log.info('[FlexPay][init] ref=%s http=%s duration=%ss',
                  reference, resp.status_code, duree)
        _log.info('FLEXPAY_INIT_RESPONSE ref=%s http=%s duration=%ss', reference, resp.status_code, duree)
        print(f'[FlexPay][init] ref={reference} http={resp.status_code} '
              f'duration={duree}s', flush=True)
        resp.raise_for_status()
        try:
            data = resp.json()
        except ValueError:
            data = {'raw': resp.text[:300]}
        _log.info(
            '[FlexPay][init] ref=%s code=%s message=%s orderNumber=%s url_present=%s',
            reference, data.get('code'), data.get('message'),
            data.get('orderNumber'), bool(data.get('url')))
        _log.info('FLEXPAY_INIT_BODY ref=%s http=%s code=%s message=%s orderNumber=%s url_present=%s raw_len=%s',
                  reference, resp.status_code, data.get('code'),
                  str(data.get('message'))[:200], data.get('orderNumber'),
                  bool(data.get('url') or data.get('paymentUrl')), len(resp.text or ''))
        print(f'[FlexPay][init] ref={reference} code={data.get("code")} '
              f'message={str(data.get("message"))[:200]} '
              f'orderNumber={data.get("orderNumber")} '
              f'url_present={bool(data.get("url") or data.get("paymentUrl"))}',
              flush=True)
        purchase.provider_last_response = data
        if str(data.get('code')) == '0':
            purchase.provider_order_number = (
                data.get('orderNumber') or data.get('order_number') or None)
            purchase.provider_last_response = data
            purchase.save(update_fields=['provider_order_number',
                                         'provider_last_response'])
            payment_url = data.get('url') or data.get('paymentUrl')
            reponse = {
                'purchase_id': purchase.id, 'transaction_id': reference,
                'order_number': purchase.provider_order_number,
                'status': 'pending', 'amount': str(pack.price),
                'currency': pack.currency, 'minutes': pack.minutes,
                'payment_method': payment_method,
            }
            if payment_method == 'card' and payment_url:
                reponse['payment_url'] = payment_url
            _log.info('FLEXPAY_PURCHASE_INITIATED purchase=%s ref=%s order=%s method=%s payment_url_present=%s',
                      purchase.id, reference, purchase.provider_order_number, payment_method, bool(payment_url))
            return Response(reponse, status=201)
        if not data or data.get('code') is None:
            # HTTP 200 sans corps JSON exploitable (réponse vide du
            # fournisseur) : ce n'est PAS un refus explicite. On garde le
            # paiement en attente de vérification plutôt qu'un faux échec.
            purchase.reconciliation_note = (
                'Réponse vide ou inexploitable du fournisseur à l\'initiation.')
            purchase.next_check_at = timezone.now()
            purchase.provider_last_response = data or {'raw': ''}
            purchase.save(update_fields=['reconciliation_note',
                                         'next_check_at',
                                         'provider_last_response'])
            _log.warning('FLEXPAY_INIT_EMPTY_BODY ref=%s http=%s purchase=%s -> pending verifie',
                         reference, resp.status_code, purchase.id)
            return Response({
                'purchase_id': purchase.id, 'transaction_id': reference,
                'status': 'pending', 'provider_unavailable': True,
                'amount': str(pack.price), 'currency': pack.currency,
                'minutes': pack.minutes,
                'message': 'Réponse du fournisseur en cours de vérification.',
            }, status=202)
        purchase.status = 'failed'
        purchase.provider_last_response = data
        purchase.reconciliation_note = (
            f"Refus fournisseur (code {data.get('code')}) : "
            f"{str(data.get('message') or '')[:120]}")
        purchase.save(update_fields=['status', 'provider_last_response',
                                     'reconciliation_note'])
        _log.warning('FLEXPAY_INIT_REJECTED ref=%s code=%s message=%s purchase=%s',
                     reference, data.get('code'), str(data.get('message'))[:200], purchase.id)
        return Response({
            'error': "Paiement refusé par le fournisseur : " +
                     str(data.get('message') or 'motif non précisé')},
            status=400)
    except requests.Timeout as exc:
        logger_fp.warning('FLEXPAY_INIT_TIMEOUT ref=%s endpoint=%s type=%s message=%s',
                          reference, url, type(exc).__name__, str(exc)[:180])
        print(f'[FlexPay][init] ref={reference} TIMEOUT endpoint={url} '
              f'type={type(exc).__name__} message={str(exc)[:180]}', flush=True)
        purchase.reconciliation_note = 'Délai fournisseur dépassé à l\'initiation.'
        purchase.next_check_at = timezone.now()
        purchase.provider_last_response = {'error': 'timeout'}
        purchase.save(update_fields=['reconciliation_note', 'next_check_at',
                                     'provider_last_response'])
        return Response({
            'purchase_id': purchase.id, 'transaction_id': reference,
            'status': 'pending', 'provider_unavailable': True,
            'amount': str(pack.price), 'currency': pack.currency,
            'minutes': pack.minutes,
            'message': 'Le fournisseur répond lentement : paiement en cours de vérification.',
        }, status=202)
    except requests.RequestException as exc:
        import logging
        logging.getLogger(__name__).warning(
            'FlexPay initiation indisponible (%s)', type(exc).__name__)
        logger_fp.warning('FLEXPAY_INIT_NETWORK_ERROR ref=%s endpoint=%s type=%s message=%s',
                          reference, url, type(exc).__name__, str(exc)[:200])
        print(f'[FlexPay][init] ref={reference} ERREUR endpoint={url} '
              f'type={type(exc).__name__} message={str(exc)[:180]}', flush=True)
        purchase.reconciliation_note = 'Fournisseur momentanément indisponible.'
        purchase.next_check_at = timezone.now()
        purchase.provider_last_response = {
            'error': 'request_exception', 'type': type(exc).__name__}
        purchase.save(update_fields=['reconciliation_note', 'next_check_at',
                                     'provider_last_response'])
        return Response({
            'purchase_id': purchase.id, 'transaction_id': reference,
            'status': 'pending', 'provider_unavailable': True,
            'amount': str(pack.price), 'currency': pack.currency,
            'minutes': pack.minutes,
            'message': 'Paiement en attente de vérification : le fournisseur est momentanément indisponible.',
        }, status=202)
    except Exception as exc:
        import logging
        logging.getLogger(__name__).warning(
            'FlexPay initiation erreur (%s)', type(exc).__name__)
        logger_fp.exception('FLEXPAY_INIT_UNEXPECTED_ERROR ref=%s endpoint=%s', reference, url)
        purchase.reconciliation_note = 'Vérification du paiement en cours.'
        purchase.next_check_at = timezone.now()
        purchase.provider_last_response = {
            'error': 'unexpected', 'type': type(exc).__name__}
        purchase.save(update_fields=['reconciliation_note', 'next_check_at',
                                     'provider_last_response'])
        return Response({
            'purchase_id': purchase.id, 'transaction_id': reference,
            'status': 'pending', 'provider_unavailable': True,
            'amount': str(pack.price), 'currency': pack.currency,
            'minutes': pack.minutes,
            'message': 'Paiement en attente de vérification.',
        }, status=202)
