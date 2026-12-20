# Journalisation complète du parcours FlexPay (2026-12-20)

Ancrages ajoutés (logger INFO payments + print, visibles dans
`/usr/local/apache/logs/error_log` et les logs du worker Celery) :

- Achat forfait : `FLEXPAY_PURCHASE_START`, `FLEXPAY_PURCHASE_METHOD`,
  `FLEXPAY_PURCHASE_BLOCKED` (forfait indisponible / téléphone invalide),
  `FLEXPAY_INIT_REQUEST` (endpoint, type, montant, devise, phone_prefix,
  clés payload), `FLEXPAY_INIT_RESPONSE` (http, durée),
  `FLEXPAY_INIT_BODY` (code, message, orderNumber, url_present, taille
  corps), `FLEXPAY_PURCHASE_INITIATED`, `FLEXPAY_INIT_EMPTY_BODY`,
  `FLEXPAY_INIT_REJECTED`, `FLEXPAY_INIT_TIMEOUT`,
  `FLEXPAY_INIT_NETWORK_ERROR`, `FLEXPAY_INIT_UNEXPECTED_ERROR` (trace).
- Callback : `FLEXPAY_CALLBACK_RECEIVED` (reference, orderNumber, code,
  montant, devise, canal, provider_reference), `FLEXPAY_CALLBACK_MATCHED`,
  `FLEXPAY_CALLBACK_NOT_FOUND`, `FLEXPAY_CALLBACK_VERIFY_RESULT`,
  `FLEXPAY_CALLBACK_ERROR` (trace).
- Vérification Check API : `FLEXPAY_VERIFY_START`, `FLEXPAY_VERIFY_RESPONSE`
  (http, code, transaction.status, ref, amount, currency),
  `FLEXPAY_VERIFY_HTTP_ERROR`, `FLEXPAY_VERIFY_RESULT`
  (completed/failed/pending/needs_review/unverifiable + raison),
  `FLEXPAY_VERIFY_NOT_FOUND`.
- Crédit : `FLEXPAY_CREDIT_START`, `FLEXPAY_CREDIT_SKIPPED`,
  `FLEXPAY_CREDIT_ALREADY_DONE`, `FLEXPAY_CREDIT_SUCCESS` (secondes +
  solde après).

Aucun secret loggé (token, Authorization, contenu binaire ou numéro complet).

Tests : `payments.test_hours`, `payments.tests`, `tests_reconciliation` :
56/56 OK.

## Déploiement (2026-12-20)

- `payments/hours_views.py`, `flexpay_reconciliation.py`,
  `flexpay_integration.py`, `hours.py` copiés ; WSGI rechargé,
  `/api/health/` 200 ; worker Celery redémarré (1 node online).
- Commande de suivi production :
  `ssh vps "grep -E 'FLEXPAY_|PROFILE_' /usr/local/apache/logs/error_log | tail -80"`
