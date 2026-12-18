# Mise à jour intégration FlexPay — nouvelles API officielles

Date : 2026-12-18

## Anciennes URL trouvées
- Init : `https://backend.flexpay.cd/api/rest/v1/paymentService`
  (`flexpay_integration.py`, `flexpay_reconciliation.py`, settings).
- Vérification : construite sur la même base `/check/<order>` (ancien domaine).
- Payload : champ `callbackUrl` ; pas de support carte bancaire.

## Nouvelles URL (testées joignables depuis le VPS : 403 sans jeton / 200)
- Init : `https://corporateapi.flexpay.cd/api/rest/v1/paymentService`
- Vérification : `https://apicheck.flexpaie.com/api/rest/v1/check/{ORDER_NUMBER}`
  (domaine distinct conservé ; `FLEXPAY_CHECK_URL` surcharge possible).
- Clés, token et marchand (`FLEXPAY_API_TOKEN`, `FLEXPAY_MERCHANT`) inchangés,
  jamais loggés ni exposés.

## Fichiers modifiés
- `payments/flexpay_integration.py` : URL par défaut, `callback_url`,
  code `str(code)=='0'`, `provider_order_number` + `provider_last_response`
  enregistrés, logs corrélés (endpoint/type/référence/montant/devise/code/
  message/orderNumber/url carte, aucun secret), callback de succès qui
  **vérifie maintenant via l'API Check** avant toute confirmation (idempotent).
- `payments/flexpay_reconciliation.py` : nouvelle URL Check par défaut,
  vérification `transaction.orderNumber` vs commande locale, gestion des
  statuts `0` succès, `1` échec, `2` attente, `3` remboursement en cours
  (attente, pas de crédit), `4` remboursé, `5` annulé marchand ; contraste
  `code` vs `transaction.status` respecté ; logs sans secret.
- `payments/hours_views.py` : payload officiel `callback_url`, `type=1`
  Mobile Money (téléphone), `type=2` carte (`approve_url`, `cancel_url`,
  `decline_url`, `payment_method: 'card'`), retour `payment_url` issue du champ
  `url`, `orderNumber` enregistré, logs corrélés, code int/str géré.
- `payments/models.py` + migration `0021_purchase_card_method` : choix
  `card` pour `Purchase.payment_method`.
- `resume_backend/settings.py` : nouvelles valeurs par défaut API/Check.

## Non-régression & sécurité
- Crédit forfait/abonnement uniquement après vérification (callback ou
  réconciliation) ; idempotence conservée ; aucune livraison sur statut 2/3/4/5
  ni si référence/orderNumber/montant/devise divergent (revue manuelle).

## Tests
- `test_hours` (URLs officielles + achat carte `type=2` avec URL retour et
  `payment_url`), `payments.tests`, `tests_reconciliation`, `test_referrals`,
  `test_timeout` : **48/48 OK**.
- Tests de non-régression Flutter inchangés (aucune modification Flutter).

## Points restants
- L'écran Flutter d'achat propose Mobile Money ; le backend carte retourne
  `payment_url` (redirection navigateur à brancher si un bouton carte est
  ajouté).
- Vérifier en conditions réelles avec les identifiants de production (aucune
  clé modifiée) que les URLs répondent correctement avec le jeton.

## Ajout paiement par carte côté Flutter (1.1.85)

- `HourCreditsScreen` : le dialogue d'achat propose le choix **Mobile Money**
  (numéro requis) ou **Carte bancaire** (pas de numéro ; ouverture de la page
  de paiement sécurisée FlexPay via `url_launcher`, puis écran de suivi
  centralisé). `ApiService.purchaseHourPack` transmet `payment_method` et
  n'envoie le numéro que pour Mobile Money.
- Le forfait n'est crédité qu'après vérification serveur (callback + Check
  Transaction), comme pour Mobile Money.
- Flutter : 185/185 tests OK.

## Déploiement 1.1.85 (2026-12-18)

- Backend : `flexpay_integration.py`, `flexpay_reconciliation.py`,
  `hours_views.py`, `models.py` copiés ; `backend/settings.py` production :
  valeurs par défaut URL init `corporateapi.flexpay.cd` et
  `FLEXPAY_CHECK_URL` `apicheck.flexpaie.com` (clés/token inchangés).
- Migration `payments.0021_purchase_card_method` appliquée ; WSGI rechargé,
  `/api/health/` 200.
- Worker Celery redémarré (nouveau PID, `inspect ping` : 1 node online).
- PWA **1.1.85+135** live (`version.json` vérifié, accueil 200) avec choix
  Mobile Money / Carte bancaire pour les forfaits d'heures.

## Paiement par carte des abonnements (1.1.86)

- Backend `_process_subscription_payment` : `payment_method: 'card'` accepté
  (numéro non requis), `type=2`, `approve_url`/`cancel_url`/`decline_url`,
  `orderNumber` et réponse enregistrés, `payment_url` retourné, abonnement
  créé uniquement après vérification callback/Check API. Test
  `test_abonnement_par_carte` ajouté.
- Flutter `ServiceCard` (Paramètres → Abonnement) : case « Payer par carte
  bancaire » (hors cadeau), redirection vers la page FlexPay sécurisée puis
  écran de suivi centralisé ; `ApiService.initiateSubscriptionPayment` transmet
  `payment_method`. Flutter 185/185 OK.

## Déploiement 1.1.86 (2026-12-18)

- Backend : `payments/flexpay_integration.py` (abonnements carte `type=2`,
  `payment_url`, vérification avant activation) copié ; WSGI rechargé,
  `/api/health/` 200 ; aucune migration ni redémarrage Celery requis.
- PWA **1.1.86+136** live (`version.json` vérifié, accueil 200) avec l'option
  carte pour les abonnements dans Paramètres → Abonnement.

## Abonnement exercices QCM par carte (1.1.87)

- `exercise_subscription_screen.dart` : case « Payer par carte bancaire » (hors
  achat cadeau et iOS/Apple), champ numéro masqué quand carte, envoi de
  `payment_method: 'card'`, ouverture de la page FlexPay sécurisée puis écran
  de suivi centralisé. Aucune logique métier dupliquée.
- Flutter : 185/185 OK.
