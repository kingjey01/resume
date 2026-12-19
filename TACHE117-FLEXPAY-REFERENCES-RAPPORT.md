# FlexPay — deux références et confirmation des paiements

Date : 2026-12-19

## Cause exacte

1. **Confusion référence marchand / numéro de commande** :
   `verifier_purchase_flexpay` exigeait que `transaction.reference` soit
   strictement égal à notre référence marchand (`transaction_id`). Or FlexPay
   renvoie parfois son propre `orderNumber` (ex. `61619193244887`) dans le
   champ `reference` → le code marquait `needs_review` (paiement bloqué, jamais
   crédité) alors que le débit avait réussi. Le contrôle `orderNumber` était
   lui aussi strict et ne complétait jamais un `provider_order_number`
   manquant.
2. **Callback introuvable** : le callback cherchait le paiement uniquement par
   `transaction_id = reference`. Si FlexPay envoyait son `orderNumber` dans
   `reference`, le paiement n'était pas trouvé (réponse « Paiement non trouvé »
   sans mise à jour) ; même problème dans la branche d'échec.
3. Absence d'import `Q` dans `flexpay_integration.py` auraient fait échouer
   les nouvelles recherches par orderNumber (corrigé).
4. La vérification de secours (réconciliation Celery) existait déjà pour les
   paiements `pending` avec `orderNumber` et `next_check_at` dû/null.

## Corrections

- `payments/flexpay_reconciliation.py` :
  - distinction explicite `marchand = transaction_id` et
    `commande = provider_order_number` ;
  - `reference` acceptée si égale à la référence marchand **ou** au numéro de
    commande ; si `provider_order_number` manque et que FlexPay fournit son
    numéro de commande (dans `reference` ou `orderNumber`), il est enregistré
    dans `provider_order_number` sans toucher à `transaction_id` ;
  - `orderNumber` accepté s'il correspond à l'un des deux ; s'il est inconnu
    et local absent, enregistré ; une valeur réellement étrangère aux deux
    identifiants reste en revue (jamais marquée échouée) ;
  - réponse sans aucun identifiant → revue, jamais échec ;
  - log `[FlexPay][check] … ref/order/connus` sans secret.
- `payments/flexpay_integration.py` :
  - callback de succès : recherche par `transaction_id`, `provider_order_number`
    ou `orderNumber` du callback ; journalise `merchant_ref`, `order`,
    `callback_ref` ; enregistre `orderNumber` s'il manquait ; vérifie ensuite
    via l'API Check avant toute confirmation (idempotent sur callbacks répétés) ;
  - callback d'échec : même recherche élargie ;
  - initialisation : `provider_order_number` lu depuis `orderNumber` ou
    `order_number`.
- `payments/hours_views.py` : `orderNumber`/`order_number` enregistré.

Aucune modification de l'API FlexPay, des URL, des clés, des tarifs ni des
interfaces Flutter. Aucune migration.

## Tests (`payments.test_hours`, `tests`, `tests_reconciliation`, `test_referrals`)

**64/64 OK**, dont :
- succès avec `reference` = référence marchand ;
- succès avec `reference` = `orderNumber` FlexPay (`ORDER-78`) ;
- numéro de commande renvoyé dans `reference` sans order local → reste
  `pending` (jamais échoué) ;
- callback dont `reference` = `orderNumber` → paiement retrouvé, vérifié,
  complété, abonnement créé une seule fois ;
- référence totalement étrangère → `needs_review`, statut reste `pending` ;
- callbacks répétés idempotents, échec/annulation (statuts 1/5) sans crédit,
  paiement en attente (statut 2), vérification sans callback (réconciliation).
