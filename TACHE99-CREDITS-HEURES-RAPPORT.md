# Passage aux crédits d'heures — rapport

Date : 2026-12-17

## 1. Diagnostic de l'architecture existante

- Quotas actuels : `TrialConfig/UserTrial` (essai en nombre de générations),
  `Abonnement` (quota mensuel/journalier de résumés + QCM), bonus parrainage
  historique en générations (`UserProfile.summary_bonus_credits`), réservation
  unique par session dans `SummaryGenerationUsage` (`reserver_generation`,
  `finaliser_generation`, `rembourser_generation`) — donc déjà un point unique
  de débit/remboursement par session (pas de double déduction transcription +
  résumé).
- Paiements : `Service` (abonnements) + `Purchase` (FlexPay/Apple), callback
  FlexPay idempotent qui passe l'achat à `completed`, création d'abonnement
  via `_activer_abonnement_apres_paiement`. Apple IAP validé via
  `apple_iap.py`. `TrialConfig`, `ReferralConfig`, `ReferralBonus` existants.
- Limite audio 3 h déjà appliquée à l'upload (indépendante des crédits).
- Stockage local SQLite/clé par compte conservé tel quel.

## 2. Modèles et services ajoutés

- `payments/models.py` + migration `payments.0019_hour_credits_wallet` :
  - `HourPack` : nom, description, minutes, prix, devise, actif, promo,
    ordre d'affichage, `apple_product_id` (aucun forfait codé en dur).
  - `HourWallet` : solde en **secondes entières** (`trial_seconds`,
    `bonus_seconds`, `purchased_seconds`) — distinction essai / acheté / bonus.
  - `HourCreditTransaction` : registre auditable (opération, secondes signées,
    solde avant/après, statut, source, référence, session, achat, forfait,
    métadonnées, date, index).
  - `ReferralPurchaseBonus` : un seul bonus par filleul.
  - `Purchase` : snapshot commercial figé (`hour_pack`, `hour_pack_name`,
    `hour_pack_minutes`, `hour_pack_seconds`, `amount`, `payment_currency`).
  - `ReferralConfig` : `signup_bonus_minutes` (30), `referral_bonus_minutes`
    (60), `referral_min_eligible_minutes` (180), `referral_bonus_cost_fc`
    (250), `enabled`.
- `payments/hours.py` : service atomique (`select_for_update`) —
  `attribuer_bonus_inscription`, `reserver_heures`, `consommer_reservation`,
  `liberer_reservation`, `crediter_forfait_purchase`,
  `ajuster_admin` (toujours tracé), cache + invalidation.
- `courses/summary_quota.py` + migration `courses.0046` : source `hours`
  ajoutée à `SummaryGenerationUsage` ; réservation/débit/remboursement uniques
  par session ; le solde d'heures est exposé dans `quota_snapshot`.
- `payments/hours_views.py` : `GET /api/hour-packs/`, `GET /api/hour-wallet/`,
  `GET /api/hour-wallet/history/`, `POST /api/hour-packs/<id>/purchase/`.
- `payments/signals.py` : invalidation ciblée du cache à chaque
  enregistrement/suppression de forfait ou de configuration de parrainage.
- `payments/flexpay_integration.py` : callback de paiement confirmé crédite le
  forfait une seule fois (`crediter_forfait_purchase`).
- `users/views.py` : attribution du crédit d'essai unique après validation OTP.
- Admin : `HourPackAdmin` (édition complète), `HourWalletAdmin`,
  `HourCreditTransactionAdmin`, `ReferralPurchaseBonusAdmin` (lecture).

## 3. Règles de gestion implémentées

- Nouveau compte : 30 min d'essai (paramétrable), une seule fois, tracées
  `trial_signup` / `referral_signup`.
- Achat : prix, volume, devise viennent **uniquement** du `HourPack` en base ;
  le client ne peut imposer ni prix ni minutes. Instantané conservé dans
  `Purchase`.
- Débit : durée réelle de la session en secondes, **une seule fois** pour
  transcription + résumé ; réservation atomique, idempotente par session ;
  solde insuffisant → refus avant traitement ; échec/annulation → remboursement
  au bon bucket (essai/bonus/acheté).
- Priorité de consommation : essai → bonus → acheté.
- Abonnements : système, plans, dates, quotas historiques et contenus existants
  conservés ; si un abonnement actif a encore du quota, il reste utilisé.
- Parrainage : +1 h (paramétrable) au parrain uniquement au premier achat
  éligible du filleul (≥ 3 h par défaut), jamais à l'inscription, jamais pour
  un achat < 3 h, jamais deux fois ; coût indicatif 250 FC conservé en config.
- Limite 3 h par fichier inchangée et indépendante du solde.
- Stockage local personnel (SQLite/audio/résumés/QCM) inchangé.

## 4. Cache

- `hour_packs_actifs_v1` et `referral_config_v1`, TTL 300 s, lecture via
  `cache.get/set` tolérante aux pannes, invalidation ciblée post_save/
  post_delete (`HourPack`, `ReferralConfig`).
- Le cache n'est jamais utilisé pour les soldes, réservations, achats ou
  confirmations : tout passe par des transactions avec verrou de ligne.

## 5. Migration et compatibilité

- Migrations additives uniquement (`payments.0019`, `courses.0046`) : aucun
  ancien champ/table supprimé, historiques conservés.
- Les comptes sans portefeuille gardent l'ancien fonctionnement
  essai/abonnement/bonus en générations ; les nouveaux portefeuilles utilisent
  les heures (essai 30 min inclus).
- Flutter : écran « Crédits d'heures » (icône sablier dans Abonnements) —
  solde, détail essai/bonus/acheté, forfaits chargés du serveur, achat Mobile
  Money, historique ; aucun prix ni volume codé en dur. Aucun autre écran
  modifié.

## 6. Tests

- Nouveau `payments.test_hours` (8 tests) : cache/invalidation admin, prix
  client ignoré, crédit unique à la confirmation, déductions 1 h/2 h,
  répétition sans double débit, solde insuffisant, remboursement, bonus
  d'inscription unique et paramétrable, bonus parrain premier achat éligible
  unique, seuil 2 h sans bonus, ajustement admin tracé, API portefeuille.
- Backend complet : **294/294 OK**. Flutter : **184/184 OK**.

## 7. Points restants

- Achat des forfaits via **Apple In-App Purchase** : le modèle
  `HourPack.apple_product_id` et le crédit à la confirmation sont prêts, mais
  la vérification Apple dédiée aux forfaits consommables n'est pas branchée
  (à faire avec les identifiants App Store Connect).
- Réconciliation FlexPay différée : le crédit au callback est branché ; à
  ajouter aussi dans le chemin de réconciliation si un paiement est confirmé
  après coup (sinon il reste en attente).
- Pas encore de tests Flutter widget de l'écran Crédits (analyse statique OK).

## Compléments (2026-12-17)

- **Réconciliation FlexPay** : `flexpay_reconciliation.verifier_purchase_flexpay`
  utilise désormais la devise du forfait d'heures et appelle
  `crediter_forfait_purchase(locked)` sous transaction après passage à
  `completed` — le forfait est crédité une seule fois même si le callback
  arrive après une confirmation par réconciliation (idempotence par achat).
- Test ajouté `ReconciliationForfaitHeuresTest` : confirmation différée →
  +3 h créditées, deuxième passe sans double crédit. `test_hours` +
  `tests_reconciliation` : **29/29 OK**.
- **Écran Flutter Crédits d'heures** (`HourCreditsScreen`, icône sablier dans
  l'en-tête d'Abonnements) : solde en minutes, détail essai/bonus/acheté,
  forfaits chargés depuis `/api/hour-packs/` (aucun prix en dur), achat via
  numéro Mobile Money (`/api/hour-packs/<id>/purchase/`), rafraîchissement
  (bouton + tirer-pour-rafraîchir), gestion d'erreur avec « Réessayer »,
  historique des mouvements. Analyse Flutter sans erreur ; test visuel sur
  appareil après publication (le composant nécessite un compte réel et le
  backend déployé).

## Déploiement production (2026-12-17)

- Backend crédits copié ; migrations `payments.0019` et `courses.0046`
  appliquées ; WSGI rechargé, `/api/health/` 200 ; `/api/hour-packs/` et
  `/api/hour-wallet/` actifs (401 sans jeton).
- Worker Celery redémarré (nouveau PID, `inspect ping` : 1 node online).
- PWA **1.1.78+128** live (`version.json` vérifié, accueil 200).
