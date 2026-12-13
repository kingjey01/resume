# Période d'essai, accueil et paramètres — rapport

Date : 2026-12-13

## 1. Audit et causes

- Aucune entité « période d'essai » n'existait. Le seul mécanisme gratuit était
  un quota forfaitaire (`SummaryQuotaConfig`) sans dates ni limite
  journalière.
- L'upload audio personnel n'était pas bloqué avant traitement : un utilisateur
  sans abonnement pouvait envoyer un audio et le faire traiter.
- La bannière « Devenez Chef de Promotion » restait affichée sur l'accueil
  pour les étudiants.
- Les cartes Paramètres Sécurité/Coffre n'avaient pas d'espacement dédié.
- Les notifications et le modal de bienvenue n'existaient pas pour l'essai.

## 2. Modèles et configuration

Nouveaux modèles `payments.TrialConfig` et `payments.UserTrial`.

`UserTrial` enregistre : début, fin, statut, durée, limite quotidienne, limite
totale, total consommé, date/consommation du jour.

`TrialConfig` (administrable) : activation, durée (3 jours par défaut), quota
quotidien (2), quota total (6). Une configuration par défaut est créée par
migration ; sa modification s'applique aux nouveaux essais, sans réinitialiser
les essais existants.

L'essai est attribué une seule fois à la fin de la complétion du profil
(`complete_profile_view`) : reconnexion, réinstallation ou nouvelle OTP ne le
réinitialisent pas. Une notification interne de bienvenue est créée une seule
fois.

## 3. Quotas

`courses/summary_quota.py` gère désormais :

- l'essai actif, la limite quotidienne et la limite totale ;
- la consommation atomique sous `select_for_update` sur `UserTrial` ;
- le remboursement en cas d'échec ;
- l'idempotence par session ;
- le repli sur un abonnement `allow_summary_generation` après l'essai.

L'upload personnel est refusé avant création de session si l'utilisateur n'a
ni essai actif avec quota ni abonnement résumés valide. Le lancement manuel du
traitement et les relances appliquent la même règle. Les brouillons locaux ne
sont pas supprimés.

Le QCM reste inchangé : l'essai ne donne aucun droit QCM, qui dépend toujours
d'un abonnement `allow_qcm_generation`.

## 4. Notifications et modal

- Notification interne unique à l'attribution de l'essai.
- Modal de bienvenue affiché une seule fois par utilisateur
  (`trial_modal_seen_<userId>`), avec durée et quotas dynamiques reçus du
  serveur.
- Message de blocage explicite lorsque la limite quotidienne, totale ou
  l'expiration est atteinte.

## 5. Accueil et paramètres

- Bannière « Devenez Chef de Promotion » supprimée de l'accueil ; plus aucun
  bouton ou redirection associé n'est affiché.
- Espacements ajoutés entre les cartes Sécurité et Coffre ; titres et profil
  protégés contre les chevauchements ; rôles traduits en français.

## 6. Fichiers

Backend :

```
backend/payments/models.py            TrialConfig, UserTrial
backend/payments/trials.py            attribution, snapshot
backend/payments/admin.py             admin des essais
backend/payments/migrations/0015_trialconfig_usertrial.py
backend/payments/migrations/0016_seed_trial_config.py
backend/courses/models.py             source trial + FK
backend/courses/summary_quota.py      quotas essai + abonnement
backend/courses/views.py              blocage upload/process/retry
backend/courses/tasks.py              finalisation/remboursement
backend/courses/migrations/0039_…py
backend/users/views.py                attribution à la complétion
backend/users/serializers.py          trial exposé au client
```

Flutter :

```
lib/features/home/screens/home_screen.dart          bannière CP retirée
lib/features/app/screens/main_navigation_screen.dart modal d'essai
lib/features/settings/screens/settings_screen.dart   espacements
lib/features/settings/screens/account_security_screen.dart
lib/features/settings/widgets/profile_section.dart
```

## 7. Tests

- Backend : **232/232 OK**, dont `payments.test_trials` (6 tests) et
  `courses.test_summary_quota` (6 tests).
- Flutter : **168/168 OK**.
- `manage.py check` et `makemigrations --check` : OK.

## 8. Déploiement

- Sauvegardes : `db_pre_e2ee_20261213_224130.dump`,
  `backend_pre_e2ee_20261213_224130.tar.gz`,
  `pwa_pre_trial_20261213_224134.tar.gz`.
- Migrations appliquées : `payments.0015`, `payments.0016`,
  `courses.0039`.
- `TrialConfig` production : actif, 3 jours, 2/jour, 6 au total.
- **0 essai rétroactif** : les comptes existants ne reçoivent pas d'essai.
- PWA **1.1.39+89** live.
- AAB 1.1.39 (89) : construit, signature vérifiée.
  SHA-256 : `9ce7396ca51ca02f2130acfa3c47f42ad1e28e73adb938de0030e1250bc99107`.

## 9. Reste

- Tests réels sur appareil : modal, quota jour par jour, expiration,
  restauration.
- Téléverser l'AAB 1.1.39 dans la Play Console.
- Vérifier sur appareil que le modal ne s'affiche qu'une fois par compte.
