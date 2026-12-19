# Paiement débité sans crédit — cause et correction (2026-12-19)

## Cause exacte (logs + base production)

- Achat #25 (`ref=2ba78510-25bc-41f1-a324-93f2034860cf`,
  `orderNumber=72878358243820044887`, 500 CDF) : initialisation OK
  (`code=0`), **callback reçu et paiement retrouvé** (merchant_ref et
  orderNumber corrects).
- Au moment du callback (15:27:16, ~20 s après l'envoi), la vérification
  immédiate via Check API a renvoyé `transaction.status = "2"` (paiement en
  attente de validation opérateur) → paiement laissé `pending` et
  prochaine vérification planifiée à 15:28:16.
- **Celery Beat ne s'est plus déclenché** après 15:02 (le service
  `celery-beat` est resté bloqué ; dernier `last_run_at` 15:02 alors que le
  rendez-vous était à 15:28). Aucune nouvelle vérification n'a donc eu lieu ;
  pourtant la Check API renvoie maintenant `status=0` (paiement réussi,
  montant 500 CDF, devise CDF).
- Aucun crédit d'heures n'a été créé (`HourCreditTransaction` vide pour #25).
- Le second essai (15:29) a reçu un callback `code=1` pour une autre
  transaction (échec opérateur), normal.

## Correction

- Nouvelle tâche Celery `payments.tasks.suivi_paiement_flexpay` (auto-relance
  bornée, délais 10–120 s, max 40 tentatives) : après un callback dont la
  vérification donne `pending`/`error` (statut 2 ou API momentanément
  indisponible), le callback programme cette tâche (20 s) **sans dépendre de
  Celery Beat**. Elle interroge la Check API, respecte `next_check_at`, puis
  confirme et crédite dès que `status=0` (idempotent par achat via
  `crediter_forfait_purchase`).
- La réconciliation Beat reste en secours.
- Logs ajoutés : `[FlexPay][callback] verification purchase=… result=…` et
  `[FlexPay][callback] suivi programmé purchase=…`.

## Tests

- `payments.tests_reconciliation` + `payments.test_hours` : **41/41 OK**,
  dont callback en attente → tâche de suivi programmée ; tâche de suivi →
  vérification confirmée ; références marchand/orderNumber, callbacks répétés,
  statuts 1/2/5.
- Point d'exploitation : le service systemd `celery-beat.service` (root) est
  bloqué ; un redémarrage par un administrateur est recommandé, mais le
  nouveau suivi rapproché ne dépend plus de lui pour ce cas.

## Cause secondaire découverte lors du crédit (PostgreSQL)

`verifier_purchase_flexpay` (verrouillage) et `crediter_forfait_purchase`
faisaient `select_for_update().select_related('hour_pack' / 'service' /
'summary' / 'payer')` : ces FK sont nullables, PostgreSQL refuse
`FOR UPDATE ... OUTER JOIN` (`NotSupportedError`). Le crédit échouait donc
même avec `status=0` (SQLite des tests ne reproduisait pas l'erreur).
Corrigé : verrouillage de la seule ligne `Purchase` (`select_for_update().get`),
relations lues séparément.
