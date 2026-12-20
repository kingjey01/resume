# Paiement #30 bloqué en pending — bug de retry Celery (2026-12-20)

## Cause exacte

Logs production du 20/12 14:20 :
- callback FlexPay reçu pour purchase #30 (user 43, 500 CDF, order
  `77012294243820044887`) ;
- vérification Check API : `http=200 code=0 status=2` (opérateur pas encore
  validé) → `result=pending`, `suivi programmé purchase=30` ;
- puis le worker Celery rejette la tâche :
  `TypeError: suivi_paiement_flexpay_task() got multiple values for argument
  'purchase_id'` → `celery.exceptions.Reject`.

Cause : le retry passait `args=[purchase_id]` (déjà fourni) **et**
`kwargs={'purchase_id': ...}`, d'où l'argument en double. Le suivi ne s'est
jamais relancé ; l'achat est resté `pending` alors que FlexPay a confirmé
ensuite (`status=0`).

## Correction (`payments/tasks.py`)

Les deux `self.retry(...)` passent désormais `args=[purchase_id, tentative+1]`
et `kwargs={}` — plus de doublon. Tests paiement : 41/41 OK.

## À déployer

`payments/tasks.py` + redémarrage worker Celery + vérification/reconciliation
de l'achat #30 (et autres pending) pour créditer les heures dues.
