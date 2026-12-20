"""Tâche 78 — réconciliation des paiements FlexPay.

Le callback FlexPay n'est pas la seule source de vérité : un paiement peut
être débité sans que le callback arrive. Ce module interroge directement
l'endpoint officiel de consultation (`/api/rest/v1/check/{orderNumber}`) et
applique le résultat avec la même logique d'activation que le callback.
"""

import logging
from datetime import timedelta
from decimal import Decimal, InvalidOperation
from urllib.parse import quote

import requests
from django.conf import settings
from django.db import transaction
from django.db.models import Q
from django.utils import timezone

from .models import Purchase

logger = logging.getLogger(__name__)

CHECK_TIMEOUT_SECONDS = 15
MAX_AGE_BEFORE_REVIEW = timedelta(hours=24)
# Délais progressifs entre deux interrogations (minutes).
BACKOFF_MINUTES = [1, 2, 5, 10, 20, 30, 60]


class FlexPayStatusError(Exception):
    pass


def _configuration():
    url = (
        getattr(settings, 'FLEXPAY_API_URL', '') or
        'https://corporateapi.flexpay.cd/api/rest/v1/paymentService'
    )
    token = (getattr(settings, 'FLEXPAY_API_TOKEN', '') or '').strip()
    return url, token


def _url_check(order_number):
    """Construit l'URL officielle de consultation du statut.

    Par défaut : `<base>/api/rest/v1/paymentService` devient
    `<base>/api/rest/v1/check/<orderNumber>`. Une URL explicite peut être
    fournie par `FLEXPAY_CHECK_URL` (avec `{order_number}`).
    """
    template = (getattr(settings, 'FLEXPAY_CHECK_URL', '') or '').strip()
    order = quote(str(order_number), safe='')
    if template:
        return template.format(order_number=order)
    # Nouveau domaine officiel de vérification (distinct de l'API paiement).
    return f'https://apicheck.flexpaie.com/api/rest/v1/check/{order}'


def _champ(data, *noms):
    if not isinstance(data, dict):
        return None
    for nom in noms:
        if nom in data:
            return data[nom]
    return None


def _montant(valeur):
    try:
        return Decimal(str(valeur))
    except (InvalidOperation, TypeError, ValueError):
        return None


def _reponse_audit(data):
    """Conserve uniquement les champs utiles, jamais les données client."""
    transaction = _champ(data, 'transaction', 'Transaction') or {}
    return {
        'code': _champ(data, 'code', 'Code'),
        'message': _champ(data, 'message', 'Message'),
        'transaction': {
            'reference': _champ(transaction, 'reference', 'Reference'),
            'orderNumber': _champ(
                transaction, 'orderNumber', 'OrderNumber'
            ),
            'status': _champ(transaction, 'status', 'Status'),
            'amount': _champ(transaction, 'amount', 'Amount'),
            'amountCustomer': _champ(
                transaction, 'amountCustomer', 'AmountCustomer'
            ),
            'currency': _champ(transaction, 'currency', 'Currency'),
            'createdAt': _champ(transaction, 'createdAt', 'CreatedAt'),
        },
    }


def _delai_apres_essai(essais):
    index = min(max(essais - 1, 0), len(BACKOFF_MINUTES) - 1)
    return timedelta(minutes=BACKOFF_MINUTES[index])


def _planifier(purchase, note, *, reponse=None, reessayer=True):
    """Enregistre une vérification non concluante et planifie la suivante."""
    maintenant = timezone.now()
    purchase.check_attempts = (purchase.check_attempts or 0) + 1
    purchase.last_checked_at = maintenant
    purchase.provider_last_response = reponse
    acheve = purchase.created_at and (
        maintenant - purchase.created_at
    ) > MAX_AGE_BEFORE_REVIEW

    if acheve:
        purchase.needs_review = True
        purchase.next_check_at = None
        purchase.reconciliation_note = (
            f'{note} — indéterminé après 24 h, investigation requise.'
        )
    elif reessayer:
        purchase.needs_review = False
        purchase.next_check_at = maintenant + _delai_apres_essai(
            purchase.check_attempts
        )
        purchase.reconciliation_note = note
    else:
        purchase.needs_review = True
        purchase.next_check_at = None
        purchase.reconciliation_note = note

    purchase.save(update_fields=[
        'check_attempts', 'last_checked_at', 'next_check_at',
        'needs_review', 'reconciliation_note', 'provider_last_response',
    ])


def _marquer_review(purchase, note, *, reponse=None):
    _planifier(purchase, note, reponse=reponse, reessayer=False)


def verifier_purchase_flexpay(purchase_id):
    """Interroge FlexPay et applique le statut officiel.

    Retourne : 'completed', 'failed', 'pending', 'needs_review',
    'unverifiable', 'ignored' ou 'error'.
    """
    _logv = logging.getLogger(__name__)
    try:
        purchase = Purchase.objects.select_related(
            'user', 'service', 'summary', 'payer'
        ).get(pk=purchase_id)
    except Purchase.DoesNotExist:
        _logv.warning('FLEXPAY_VERIFY_NOT_FOUND purchase=%s', purchase_id)
        return 'ignored'

    _logv.info('FLEXPAY_VERIFY_START purchase=%s user=%s status=%s order=%s method=%s amount=%s',
               purchase.id, purchase.user_id, purchase.status,
               purchase.provider_order_number, purchase.payment_method, purchase.amount)
    if purchase.source != 'flexpay':
        _logv.info('FLEXPAY_VERIFY_RESULT purchase=%s result=ignored raison=source_non_flexpay', purchase.id)
        return 'ignored'
    if purchase.status in ('completed', 'failed', 'refunded'):
        _logv.info('FLEXPAY_VERIFY_RESULT purchase=%s result=%s raison=deja_termine', purchase.id, purchase.status)
        return purchase.status

    if not purchase.provider_order_number:
        _marquer_review(
            purchase,
            "orderNumber FlexPay absent : transaction non interrogeable.",
        )
        _logv.warning('FLEXPAY_VERIFY_RESULT purchase=%s result=unverifiable raison=order_number_absent', purchase.id)
        return 'unverifiable'

    url, token = _configuration()
    if not token:
        _planifier(
            purchase,
            "Jeton FlexPay non configuré : vérification impossible.",
        )
        _logv.warning('FLEXPAY_VERIFY_RESULT purchase=%s result=error raison=token_absent', purchase.id)
        return 'error'

    try:
        response = requests.get(
            _url_check(purchase.provider_order_number),
            headers={
                'Authorization': f'Bearer {token}',
                'Accept': 'application/json',
            },
            timeout=CHECK_TIMEOUT_SECONDS,
        )
        response.raise_for_status()
        data = response.json()
    except (requests.RequestException, ValueError) as exc:
        _logv.warning('FLEXPAY_VERIFY_HTTP_ERROR purchase=%s url=%s type=%s message=%s',
                      purchase.id, _url_check(purchase.provider_order_number),
                      type(exc).__name__, str(exc)[:200])
        _planifier(
            purchase,
            f'API FlexPay indisponible : {type(exc).__name__}. '
            'Nouvelle vérification planifiée.',
        )
        return 'error'

    audit = _reponse_audit(data)
    _logv.info('FLEXPAY_VERIFY_RESPONSE purchase=%s order=%s http=%s code=%s status=%s ref=%s amount=%s currency=%s',
               purchase.id, purchase.provider_order_number,
               getattr(response, 'status_code', '?'),
               _champ(data, 'code', 'Code'),
               _champ((_champ(data, 'transaction', 'Transaction') or {}),
                      'status', 'Status'),
               _champ((_champ(data, 'transaction', 'Transaction') or {}),
                      'reference', 'Reference'),
               _champ((_champ(data, 'transaction', 'Transaction') or {}),
                      'amount', 'Amount'),
               _champ((_champ(data, 'transaction', 'Transaction') or {}),
                      'currency', 'Currency'))
    import logging as _logging
    _log = _logging.getLogger(__name__)
    _log.info(
        '[FlexPay][check] purchase=%s order=%s url=%s http=%s code=%s status=%s',
        purchase.id, purchase.provider_order_number,
        _url_check(purchase.provider_order_number),
        getattr(response, 'status_code', '?'),
        _champ(data, 'code', 'Code'),
        _champ((_champ(data, 'transaction', 'Transaction') or {}),
               'status', 'Status'))
    code = str(_champ(data, 'code', 'Code') or '')
    # Attention : ne pas nommer cette variable `transaction`, qui masquerait
    # `django.db.transaction` utilisé plus bas pour le verrouillage.
    transaction_flexpay = _champ(data, 'transaction', 'Transaction') or {}
    statut_flexpay = str(
        _champ(transaction_flexpay, 'status', 'Status') or ''
    )

    # Une réponse HTTP positive ne prouve rien : exigence du code 0 ET d'un
    # objet transaction.
    if code != '0' or not transaction_flexpay:
        _planifier(
            purchase,
            f'FlexPay ne confirme pas encore la transaction '
            f'(code={code or "absent"}).',
            reponse=audit,
        )
        return 'pending'

    if statut_flexpay == '0':
        # Deux identifiants distincts : référence marchand (notre
        # `transaction_id`) et numéro de commande FlexPay
        # (`provider_order_number`). Selon les canaux, FlexPay place l'un ou
        # l'autre dans `reference` / `orderNumber` : on accepte qu'un champ
        # corresponde à L'UN des deux identifiants connus, jamais une simple
        # différence de champ comme échec.
        ref_recue = str(
            _champ(transaction_flexpay, 'reference', 'Reference') or ''
        ).strip()
        order_recu = str(_champ(
            transaction_flexpay, 'orderNumber', 'OrderNumber',
            'order_number', 'order_number_flexpay') or '').strip()
        marchand = str(purchase.transaction_id)
        commande = str(purchase.provider_order_number or '')

        def _est_connu(v):
            return bool(v) and (v == marchand or (commande and v == commande))

        # 1) Le champ `reference` peut contenir notre référence marchand OU
        #    (selon le canal) le numéro de commande FlexPay.
        if ref_recue:
            if ref_recue == marchand:
                pass
            elif commande and ref_recue == commande:
                pass
            elif not commande and not order_recu:
                # Numéro de commande renvoyé dans `reference`, absent en base.
                purchase.provider_order_number = ref_recue
                commande = ref_recue
                purchase.save(update_fields=['provider_order_number'])
            elif not commande and order_recu == marchand:
                purchase.provider_order_number = ref_recue
                commande = ref_recue
                purchase.save(update_fields=['provider_order_number'])
            else:
                _marquer_review(
                    purchase,
                    f'Référence FlexPay ({ref_recue}) différente de la '
                    f'référence marchand ({marchand}) et du numéro de commande '
                    f'({commande or "absent"}).',
                    reponse=audit,
                )
                return 'needs_review'

        if order_recu:
            if order_recu == marchand or (commande and order_recu == commande):
                pass
            elif not commande:
                purchase.provider_order_number = order_recu
                commande = order_recu
                purchase.save(update_fields=['provider_order_number'])
            elif order_recu != commande:
                _marquer_review(
                    purchase,
                    f'orderNumber FlexPay ({order_recu}) différent de la '
                    f'commande locale ({commande}).',
                    reponse=audit,
                )
                return 'needs_review'

        if not ref_recue and not order_recu and not commande:
            _marquer_review(
                purchase,
                'Réponse FlexPay sans référence ni numéro de commande.',
                reponse=audit,
            )
            return 'needs_review'

        # Montant et devise officiels.
        montant = _montant(_champ(transaction_flexpay, 'amount', 'Amount'))
        if montant is None or montant != purchase.amount:
            _marquer_review(
                purchase,
                f'Montant FlexPay ({montant}) différent du montant local '
                f'({purchase.amount}).',
                reponse=audit,
            )
            return 'needs_review'

        devise_attendue = (
            purchase.service.currency
            if purchase.service_id and purchase.service
            else (purchase.hour_pack.currency if purchase.hour_pack_id and purchase.hour_pack else 'CDF')
        )
        devise_flexpay = str(
            _champ(transaction_flexpay, 'currency', 'Currency') or ''
        ).strip().upper()
        if devise_flexpay and devise_flexpay != str(devise_attendue).upper():
            _marquer_review(
                purchase,
                f'Devise FlexPay ({devise_flexpay}) différente de '
                f'({devise_attendue}).',
                reponse=audit,
            )
            return 'needs_review'

        # Activation sous verrou : le callback et la réconciliation ne peuvent
        # pas créditer deux fois.
        with transaction.atomic():
            # PostgreSQL refuse FOR UPDATE sur le côté nullable d'un OUTER
            # JOIN (service/summary/payer/hour_pack sont nullables) :
            # verrouiller uniquement la ligne Purchase elle-même, puis lire
            # les relations nécessaires par requêtes séparées.
            locked = Purchase.objects.select_for_update().get(pk=purchase.pk)
            if locked.status == 'completed':
                return 'completed'
            if locked.status != 'pending':
                _marquer_review(
                    locked,
                    f'Statut local {locked.status} mais FlexPay indique un '
                    'succès : investigation requise.',
                    reponse=audit,
                )
                return 'needs_review'

            maintenant = timezone.now()
            locked.status = 'completed'
            locked.completed_at = maintenant
            locked.last_checked_at = maintenant
            locked.check_attempts = (locked.check_attempts or 0) + 1
            locked.next_check_at = None
            locked.needs_review = False
            locked.reconciliation_note = 'Confirmé par FlexPay.'
            locked.provider_last_response = audit
            locked.save(update_fields=[
                'status', 'completed_at', 'last_checked_at',
                'check_attempts', 'next_check_at', 'needs_review',
                'reconciliation_note', 'provider_last_response',
            ])

            if locked.hour_pack_id:
                from .hours import crediter_forfait_purchase
                crediter_forfait_purchase(locked)
            from .flexpay_integration import _activer_abonnement_apres_paiement
            _activer_abonnement_apres_paiement(locked)
            _logv.info('FLEXPAY_VERIFY_RESULT purchase=%s result=completed order=%s',
                       purchase.id, purchase.provider_order_number)

        return 'completed'

    if statut_flexpay == '1':
        with transaction.atomic():
            locked = Purchase.objects.select_for_update().get(pk=purchase.pk)
            if locked.status == 'completed':
                # Callback/statut tardif : ne jamais écraser un succès final.
                return 'completed'
            if locked.status != 'pending':
                return locked.status

            maintenant = timezone.now()
            locked.status = 'failed'
            _logv.warning('FLEXPAY_VERIFY_RESULT purchase=%s result=failed statut_flexpay=1', purchase.id)
            locked.last_checked_at = maintenant
            locked.check_attempts = (locked.check_attempts or 0) + 1
            locked.next_check_at = None
            locked.needs_review = False
            locked.reconciliation_note = 'FlexPay signale un échec.'
            locked.provider_last_response = audit
            locked.save(update_fields=[
                'status', 'last_checked_at', 'check_attempts',
                'next_check_at', 'needs_review', 'reconciliation_note',
                'provider_last_response',
            ])
        return 'failed'

    if statut_flexpay == '2':
        _planifier(purchase, 'Paiement FlexPay en attente (statut 2).',
                   reponse=audit)
        return 'pending'
    if statut_flexpay == '3':
        _planifier(purchase, 'Remboursement FlexPay en cours (statut 3).',
                   reponse=audit)
        return 'pending'
    if statut_flexpay in ('4', '5'):
        with transaction.atomic():
            locked = Purchase.objects.select_for_update().get(pk=purchase.pk)
            if locked.status == 'completed':
                return 'completed'
            if locked.status == 'pending':
                locked.status = 'refunded' if statut_flexpay == '4' else 'failed'
                locked.last_checked_at = timezone.now()
                locked.next_check_at = None
                locked.needs_review = False
                locked.reconciliation_note = (
                    'Paiement remboursé (statut 4).' if statut_flexpay == '4'
                    else 'Transaction annulée par le marchand (statut 5).')
                locked.provider_last_response = audit
                locked.save(update_fields=[
                    'status', 'last_checked_at', 'next_check_at',
                    'needs_review', 'reconciliation_note',
                    'provider_last_response'])
        return 'failed'

    _planifier(
        purchase,
        f'Statut FlexPay inconnu ({statut_flexpay or "absent"}).',
        reponse=audit,
    )
    return 'pending'


def reconcilier_paiements_flexpay(limit=50):
    """Réconcilie les paiements FlexPay en attente dont l'échéance est due."""
    maintenant = timezone.now()

    # Transactions historiques sans orderNumber : impossibles à interroger,
    # on les rend visibles à l'administrateur au lieu de les laisser dormir.
    Purchase.objects.filter(
        source='flexpay',
        status='pending',
        needs_review=False,
        provider_order_number__isnull=True,
        created_at__lt=maintenant - timedelta(hours=1),
    ).update(
        needs_review=True,
        next_check_at=None,
        last_checked_at=maintenant,
        reconciliation_note=(
            "orderNumber FlexPay absent : investigation requise."
        ),
    )

    candidats = (
        Purchase.objects.filter(
            source='flexpay',
            status='pending',
            needs_review=False,
        )
        .exclude(Q(provider_order_number__isnull=True))
        .exclude(provider_order_number='')
        .filter(
            Q(next_check_at__isnull=True) |
            Q(next_check_at__lte=maintenant)
        )
        .order_by('created_at')[:limit]
    )

    resultats = {}
    for purchase in candidats:
        try:
            resultat = verifier_purchase_flexpay(purchase.id)
        except Exception:
            logger.exception(
                'Erreur de réconciliation FlexPay pour Purchase %s',
                purchase.id,
            )
            resultat = 'error'
        resultats[resultat] = resultats.get(resultat, 0) + 1

    return resultats
