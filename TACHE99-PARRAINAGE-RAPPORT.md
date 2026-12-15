# Système de parrainage — rapport

Date : 2026-12-15

## Modèles et migrations

- `UserProfile` (users/0026) :
  - `referred_by` (FK self, SET_NULL) : parrain définitif ;
  - `referral_pending_code` : code saisi avant validation OTP ;
  - `referral_locked` : parrainage figé après OTP ;
  - `summary_bonus_credits` : générations de résumés gagnées.
- `users/0027_reformat_public_ids` : remplacement des anciens identifiants
  `XSxxxx`/vides par des identifiants courts de 5 caractères alphanumériques
  majuscules uniques (ex. `0001A`, `00DB`), sans modifier les IDs internes.
- `Service.referral_bonus_generations` (payments/0017) : bonus configurable par
  formule (0 = non éligible).
- `ReferralConfig` (payments/0017 + seed 0018) : activation/désactivation
  globale du programme, éditable dans l'admin.
- `ReferralBonus` : historique (parrain, filleul, abonnement OneToOne,
  générations, date, note) — unicité garantie par abonnement.
- `SummaryGenerationUsage.source` accepte `referral_bonus` (courses/0044).

## Règles d'attribution

1. À la demande OTP d'un nouveau numéro, `referral_code`/`parrain_id` est
   validé (identifiant public existant, différent du compte) ; un code
   inconnu renvoie 400 et supprime le compte temporaire. Le code est conservé
   dans `referral_pending_code` uniquement.
2. À la validation OTP réussie, le parrain est associé définitivement
   (`referred_by`, `referral_locked=True`) puis le code en attente est effacé.
   Un compte existant ne peut pas changer de parrain.
3. Aucun bonus à la création du compte.
4. Au passage d'un `Abonnement` au statut `active` (signal `post_save`), si le
   programme est activé et la formule a
   `referral_bonus_generations > 0` + `allow_summary_generation=True` et que le
   filleul a un parrain : création transactionnelle de `ReferralBonus`
   (`get_or_create` sur l'abonnement) et incrément atomique de
   `summary_bonus_credits` du parrain. Webhooks/Celery rejoués = aucun doublon.
5. Quotas : le bonus s'ajoute aux quotas d'abonnement/essai. La réservation
   consomme d'abord l'essai, puis l'abonnement, puis un crédit bonus
   (`source='referral_bonus'`) ; un remboursement restitue le crédit.
   `quota_snapshot` expose `bonus_remaining` et `peut_generer`.

## Interface

- Écran de connexion : champ facultatif « Identifiant du parrain » transmis à
  `/api/auth/otp/request/` (`referral_code`).
- Accueil : texte informatif discret au-dessus de la recherche.
- Profil : `referral_code` (= public_id), `referred_by_code`,
  `summary_bonus_credits` exposés par l'API ; l'identifiant public est déjà
  affiché (accueil, compte, sécurité).

## Administration

- `ServiceAdmin` : `referral_bonus_generations` éditable par formule.
- `ReferralConfigAdmin` : interrupteur global.
- `ReferralBonusAdmin` : historique en lecture (parrain, filleul, abonnement,
  générations).

## Tests

- `payments.test_referrals` : **10/10 OK** (identifiant court unique, OTP avec
  parrain valide → association après vérification, identifiant inexistant
  refusé, auto-parrainage refusé, bonus une seule fois par abonnement,
  configuration par formule, programme désactivé, aucun bonus à la création,
  bonus utilisable à quota zéro + remboursement, bonus ajouté au quota
  existant).
- Backend complet : **276/276 OK** (test public_id mis à jour au format 5
  caractères).
- Flutter : **177/177 OK**.
- Tests PWA/Android/iOS réels : à dérouler sur appareils.


## Déploiement production

- Sauvegardes : `backend_pre_e2ee_20261215_212557.tar.gz`,
  `db_pre_e2ee_20261215_212557.dump`.
- Migrations appliquées : `courses.0044`, `payments.0017`, `payments.0018`,
  `users.0026`, `users.0027` ; WSGI rechargé, `/api/health/` 200.
- `ReferralConfig` actif ; identifiants publics existants migrés
  (`3U95G`, `U2Q93`, `E3G6D`, `CR4ML`).
- PWA **1.1.64+114** live.
- Les bonus par formule sont à 0 par défaut (`Service.referral_bonus_generations`)
  : à renseigner dans l'admin Django pour chaque formule éligible.
- Redémarrer `celery.service` pour charger le nouveau code du signal dans le
  worker.
