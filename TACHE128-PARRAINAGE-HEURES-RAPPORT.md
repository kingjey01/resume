# Parrainage — attribution automatique du bonus d'heures (2026-12-21)

## Causes identifiées

1. **Code de parrainage ignoré pour un compte déjà existant** : dans
   `request_otp_view`, la validation du code de parrainage était placée
   uniquement dans la branche `UserProfile.DoesNotExist` (création d'un
   nouveau compte). Si le profil existait déjà (première demande OTP sans code,
   puis nouvelle tentative avec code), le code n'était jamais enregistré.
   Vérification en production : **aucun profil n'avait `referred_by`**.
2. **Seuil non cumulatif** : `_crediter_bonus_parrain` exigeait qu'un **seul**
   achat soit ≥ 3 h ; plusieurs achats cumulés (1 h + 2 h, 3 × 1 h) ne
   déclenchaient jamais le bonus.
3. **Rejeu après crédit** : si le forfait était déjà crédité
   (`FLEXPAY_CREDIT_ALREADY_DONE`), le contrôle du bonus n'était pas relancé.
4. **Bonus non rattrapé** lors de l'ajout tardif d'une relation de parrainage
   alors que le filleul avait déjà des achats confirmés.
5. Peu de logs de traçabilité parrainage et champs d'historique incomplets.

## Corrections

- **`users/views.py`** :
  - `request_otp_view` traite `referral_code` pour tout profil (nouveau ou
    existant non encore parrainé) ; un compte déjà parrainé (`referred_by` /
    `referral_locked`) ne peut jamais changer de parrain (code ignoré) ;
    code inconnu/auto-parrainage → 400 (compte temporaire supprimé si nouveau) ;
  - `verify_otp_view` : création définitive de la relation après OTP
    (`referred_by`, `referral_locked=True`), logs `REFERRAL_RELATION_CREATED`
    / `REFERRAL_RELATION_NOT_FOUND`, puis vérification rétroactive du bonus
    (`verifier_bonus_parrainage_heures`).
  - Logs `REFERRAL_CODE_RECEIVED`, `REFERRAL_CODE_VALIDATED` (ok, raison,
    parrain_id).
- **`payments/hours.py` (`verifier_bonus_parrainage_heures`)** :
  - seuil évalué sur la **somme des achats de forfaits `completed`** du
    filleul (`Sum(hour_pack_seconds)`), jamais sur les crédits d'essai/bonus
    ni sur les paiements `pending/failed/refunded` ; la consommation des
    heures n'influe pas ;
  - un seul bonus par filleul (OneToOne + revérification sous transaction +
    `IntegrityError` géré) ;
  - crédit de 60 min (config admin) dans `bonus_seconds` du **parrain**
    uniquement, sans toucher à ses autres buckets ; mouvement
    `referral_bonus` dans l'historique du parrain ;
  - logs `REFERRAL_PURCHASE_DETECTED`, `REFERRAL_RELATION_NOT_FOUND`,
    `REFERRAL_ELIGIBILITY_CHECK`, `REFERRAL_THRESHOLD_REACHED`,
    `REFERRAL_BONUS_ALREADY_GRANTED`, `REFERRAL_BONUS_CREDIT_STARTED`,
    `REFERRAL_BONUS_CREDIT_SUCCESS`, `REFERRAL_BONUS_CREDIT_FAILURE`,
    `REFERRAL_WALLET_UPDATED` (filleul, parrain, seuil, heures éligibles,
    résultat) ;
  - `crediter_forfait_purchase` relance la vérification même si le forfait
    était déjà crédité (rattrapage idempotent).
- **`ReferralPurchaseBonus`** (+ migration `payments.0022`) : `seuil_secondes`,
  `achats_eligibles_secondes`, `statut` en plus de parrain, filleul, achat
  déclencheur, secondes, date ; admin enrichi.
- **Commande** `python manage.py attribuer_bonus_parrainage` : rattrapage des
  bonus dus pour tous les filleuls avec parrain et achats confirmés.

## Cas production actuel (audit)

Aucun profil en production n'a actuellement de `referred_by` : le parrainage
n'avait jamais été persisté pour les comptes existants. Pour le scénario
utilisateur 1 (parrain) / utilisateur 2 (filleul ayant acheté 3 h confirmées) :
1. l'utilisateur 2 ressaisit l'identifiant public du parrain dans le champ
   « Identifiant du parrain » sur l'écran de connexion (désormais accepté
   même pour un compte existant non parrainé) et valide son OTP ;
2. la relation est enregistrée et le bonus rétroactif de 1 h est attribué
   automatiquement au parrain si ses achats `completed` atteignent 3 h ;
3. ou `python manage.py attribuer_bonus_parrainage` côté serveur après
   liaison.

## Tests

- `payments.test_hours` : **19/19 OK**, dont cumul 1 h + 2 h → +3600 s au
  parrain (pas au filleul), rejeu/achat supplémentaire sans double bonus,
  paiement échoué sans bonus, relation ajoutée à un compte existant avec
  bonus rétroactif.
- `payments.test_referrals` (SMS mocké) : **10/10 OK**.
- `users.tests` : **19/19 OK**.
- Flutter : **187/187 OK**.

## Déploiement (2026-12-21)

- Backend : `payments/models.py`, `payments/hours.py`, `payments/admin.py`,
  `users/views.py`, commande `attribuer_bonus_parrainage` copiés ; migration
  `payments.0022_referral_purchase_bonus_details` appliquée ; WSGI rechargé,
  `/api/health/` 200 ; worker Celery redémarré (1 node online).
- Commande de rattrapage exécutée : aucun profil n'ayant encore de
  `referred_by` en production, elle n'attribue rien pour l'instant ; le
  bonus sera attribué automatiquement dès que le filleul aura validé le code
  de son parrain (ou relancer la commande après liaison).
