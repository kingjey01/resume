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
