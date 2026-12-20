"""Tâches Celery de réconciliation FlexPay (tâche 78).

Deux tâches :
- ``reconcilier_paiements_flexpay_task`` : balayage périodique (Celery Beat)
  des transactions ``pending`` dont la vérification est due ;
- ``verifier_purchase_flexpay_task`` : vérification ponctuelle d'une ligne,
  utilisée par l'action d'administration et par les reprises manuelles.

Aucune attribution n'est faite ici : toute la logique métier (vérification du
statut officiel, montant, devise, idempotence, verrouillage) vit dans
``payments.flexpay_reconciliation``.
"""

import logging

from celery import shared_task

logger = logging.getLogger(__name__)


@shared_task(name='payments.tasks.reconcilier_paiements_flexpay')
def reconcilier_paiements_flexpay_task(limit=50):
    """Réconcilie les paiements FlexPay en attente dont l'échéance est due."""
    from .flexpay_reconciliation import reconcilier_paiements_flexpay

    try:
        resultats = reconcilier_paiements_flexpay(limit=limit)
    except Exception:
        logger.exception('Échec global de la réconciliation FlexPay')
        raise
    logger.info('Réconciliation FlexPay terminée : %s', resultats)
    return resultats


@shared_task(name='payments.tasks.verifier_purchase_flexpay')
def verifier_purchase_flexpay_task(purchase_id):
    """Interroge FlexPay pour une seule transaction et applique son statut."""
    from .flexpay_reconciliation import verifier_purchase_flexpay

    try:
        resultat = verifier_purchase_flexpay(purchase_id)
    except Exception:
        logger.exception(
            'Échec de la vérification FlexPay du Purchase %s', purchase_id
        )
        raise
    logger.info('Vérification FlexPay Purchase %s : %s', purchase_id, resultat)
    return resultat


@shared_task(bind=True, name='payments.tasks.suivi_paiement_flexpay')
def suivi_paiement_flexpay_task(self, purchase_id, tentative=0):
    """Suivi rapproché d'un paiement après callback (statut encore en attente).

    Indépendant du planificateur Beat : reprogramme la vérification avec un
    délai borné jusqu'à un statut définitif ou un plafond de tentatives.
    """
    from django.utils import timezone
    from .flexpay_reconciliation import verifier_purchase_flexpay
    from .models import Purchase

    if tentative > 40:
        logger.warning('Suivi FlexPay abandonné pour Purchase %s (tentatives=40)',
                       purchase_id)
        return 'abandoned'
    purchase = Purchase.objects.filter(pk=purchase_id).first()
    if purchase is None:
        return 'ignored'
    if purchase.status != 'pending':
        return purchase.status
    if purchase.needs_review:
        return 'needs_review'

    maintenant = timezone.now()
    # Premières tentatives rapprochées (toutes les 15 s pendant ~2 min) pour
    # sortir vite de l'écran « En attente » ; ensuite on respecte le backoff
    # planifié (next_check_at).
    if (tentative > 6 and purchase.next_check_at
            and purchase.next_check_at > maintenant):
        attente = int((purchase.next_check_at - maintenant).total_seconds())
        raise self.retry(countdown=max(5, min(attente, 120)),
                         args=[purchase_id, tentative + 1], kwargs={})

    resultat = verifier_purchase_flexpay(purchase_id)
    logger.info('Suivi FlexPay Purchase %s tentative %s : %s',
                purchase_id, tentative, resultat)
    if resultat in ('completed', 'failed', 'needs_review',
                    'unverifiable', 'ignored'):
        return resultat
    purchase.refresh_from_db()
    if tentative <= 6:
        delai = 15
    else:
        delai = 30
        if purchase.next_check_at and purchase.next_check_at > timezone.now():
            delai = int((purchase.next_check_at - timezone.now()).total_seconds())
    raise self.retry(countdown=max(10, min(delai, 120)),
                     args=[purchase_id, tentative + 1], kwargs={})
