# Suivi paiement FlexPay → Django → Flutter : audit et correction (2026-12-20)

## Causes identifiées

1. **Réponse de statut potentiellement mise en cache** : l'endpoint
   `/api/purchases/check-status/<ref>/` ne renvoyait aucun en-tête
   `Cache-Control: no-store` ; les GET répétés du navigateur/PWA pouvaient
   resservir une ancienne réponse `pending` même après crédit côté serveur.
2. **Réponse de statut trop pauvre** : pas d'état normalisé
   (`success/failed/cancelled/pending/verification_unavailable`), ni message,
   ni solde du portefeuille ; Flutter ne distinguait que `completed` /
   `failed` / `refunded`.
3. **Succès bloqué par le rafraîchissement** : dans `PaymentStatusScreen`, le
   passage à l'écran de succès attendait `await onPaymentConfirmed()` (rechargement
   portefeuille/forfaits) avant `setState(success)` ; un ralentissement réseau
   laissait l'écran sur « En attente ».
4. **Aucune persistance du paiement en cours** : après fermeture/actualisation
   de la PWA pendant le paiement, impossible de retrouver la transaction et son
   suivi.
5. **Vérification post-callback lente** : le suivi Celery respectait
   `next_check_at` (60 s) dès le premier retry, d'où ~65 s d'attente alors que
   FlexPay validait en ~1 min.
6. **Erreur réseau silencieuse** : `_checkStatus` avalait l'erreur sans message
   ni log.

## Corrections

- **Backend `payments/views.py` (`check_purchase_status`)** :
  - en-têtes `Cache-Control: no-store, no-cache, must-revalidate, max-age=0`,
    `Pragma: no-cache`, `Expires: 0` ;
  - réponse enrichie : `payment_state` normalisé (`success` si completed,
    `failed`, `cancelled` si refunded, `verification_unavailable` si
    needs_review, `pending` sinon), `message`, `order_number`,
    `hour_pack_name/minutes/seconds`, `amount`, `currency`, `payment_method`,
    `wallet_balance_minutes` (solde réel du portefeuille), `verification_state`,
    `next_check_at` ;
  - log `PAYMENT_STATUS_API_RESPONSE` (ref, user, purchase, statuts, solde) ;
  - toujours limité au propriétaire/payeur (404 pour un autre compte).
- **Backend `payments/tasks.py`** : premières tentatives rapprochées toutes les
  **15 s** (~2 min) pour sortir vite de « En attente », puis backoff normal.
- **Flutter `ApiService.checkPurchaseStatus`** : paramètre anti-cache `_t` +
  en-têtes `Cache-Control: no-cache, no-store`.
- **Flutter `PaymentStatusScreen`** :
  - logs `FLUTTER_PAYMENT_REFERENCE_RECEIVED`, `FLUTTER_PAYMENT_STARTED`,
    `FLUTTER_PAYMENT_STATUS_CHECK`, `FLUTTER_PAYMENT_STATUS_RESPONSE`,
    `FLUTTER_PAYMENT_PENDING`, `FLUTTER_PAYMENT_SUCCESS`,
    `FLUTTER_PAYMENT_FAILURE`, `FLUTTER_WALLET_REFRESH`,
    `FLUTTER_PAYMENT_UI_UPDATED` (ref, statut, HTTP/erreur réseau, solde) ;
  - utilise `payment_state` (success/failed/cancelled/pending/
    verification_unavailable) ;
  - succès affiché **immédiatement** puis rafraîchissement du portefeuille /
    abonnement et du badge (sans bloquer l'écran) ;
  - erreur réseau : message « vérification momentanément impossible », jamais
    transformée en échec ;
  - bouton « Actualiser le statut » : vérification immédiate + relance du
    polling ;
  - efface le paiement en attente dès qu'un état final est atteint.
- **Flutter `PendingPaymentStore` + `HourCreditsScreen`** : la référence du
  paiement en cours est enregistrée localement par compte ; à la réouverture
  de l'onglet Crédits d'heures/Forfaits, une carte « Paiement en cours —
  Suivre » permet de retrouver le suivi et le résultat réel après fermeture ou
  actualisation de la PWA.

## Tests

- Backend `payments.test_hours` + `payments.tests_reconciliation` :
  **42/42 OK**, dont `test_api_statut_paiement_normalise_sans_cache` (pending →
  pending, après crédit → success + `hour_pack_minutes` 30 +
  `wallet_balance_minutes` 30.0, en-tête `no-store`, 404 pour un autre compte,
  `needs_review` → `verification_unavailable`).
- Flutter : **187/187 OK**, analyse sans erreur.
