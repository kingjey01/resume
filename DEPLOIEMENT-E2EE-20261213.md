# Déploiement E2EE — 2026-12-13

## Sauvegardes préalables (VPS)

| Élément | Fichier | Taille |
|---|---|---|
| Base PostgreSQL | `backend/backups/db_pre_e2ee_20261213_081605.dump` (+ `.sha256`) | 440 K |
| Code backend (ciblé) | `backend/backups/backend_pre_e2ee_20261213_081605.tar.gz` | 1,4 M |
| Code backend complet | `backend/backups/backend_full_pre_e2ee_20261213_082332.tar.gz` (+ `.sha256`) | 24 M |
| Ancienne PWA | `pwa_pre_e2ee_20261213_082332.tar.gz` (+ `.sha256`) | 17 M |

`pg_restore --list` validé sur le dump avant migration.

## Backend déployé

- Modules E2EE : `backend/e2ee/`, `users/e2ee_*.py`, `users/recovery_views.py`, `users/management/commands/e2ee_*`.
- Cours personnels/synchronisation : `courses/sync_views.py`, `courses/personal.py`, modèles, vues, tâches, serializers, URLs.
- Paiements : garde « résumé personnel non achetable ».
- Réglages production `backend/backend/settings.py` :
  - `E2EE_ENABLED=False` (désactivé) ;
  - `PERSONAL_AUDIO_PURGE_AFTER_PROCESSING=True`.

Migrations appliquées :

```
courses.0036, courses.0037
users.0015 → users.0023
```

Vérifications :

```
manage.py check ......................... OK
/api/health/ ............................ 200
/api/courses/universites/ ............... 200
/api/auth/e2ee/key/ (anonyme) ........... 401
E2EE_ENABLED ............................ False
profils sans public_id .................. 0
enveloppes / blobs / jobs ............... 0 / 0 / 0
Audit production (e2ee_audit) ........... 0 résumé/transcription personnel en clair
```

Empreintes MD5 des modules E2EE vérifiées entre local et serveur.

## PWA

- Version **1.1.36+86** construite et déployée sur `app.muhtasari.com`.
- `version.json` live : `1.1.36` / `86`.
- `index.html` : 200.
- Sauvegarde de l'ancienne PWA effectuée avant déploiement.

## AAB

- Build `1.1.36 (86)` : OK, `app-release.aab` (71,4 Mo), signature vérifiée.
- SHA-256 : `dcc3d6fdf09d13acdb3caf8e51d04ecd4550ce47d276219b8394e6fa74a65cf0`.
- Reste à téléverser dans la Google Play Console.

## Non effectué

- Aucune purge de contenu.
- Aucune activation E2EE (`E2EE_ENABLED=False`).
- Aucune migration de contenus existants.


## Notifications push

- Firebase production configuré (`FIREBASE_CREDENTIALS_PATH` présent), 15
  appareils enregistrés dont 13 actifs.
- Le service systemd `celery.service` était **inactif et désactivé** : aucun
  worker ne traitait les tâches (notifications, audio, réconciliation).
- Un worker a été démarré manuellement en tant que `deploy`
  (`celery -A backend worker --concurrency=2`), journal
  `backend/celery_worker.log`. Il traite la file.
- ⚠️ Le service systemd restant désactivé, le worker ne survivra pas à un
  redémarrage du serveur : exécuter en root
  `systemctl enable --now celery.service`.
- Les notifications de résumés **personnels** ont été assainies : corps
  générique, sans titre personnel, avant envoi FCM (worker rechargé).

---

## Deuxième déploiement — refonte du parcours public (2026-12-13)

### Sauvegardes préalables
- `backend/backups/db_pre_e2ee_20261213_125018.dump` (+ `.sha256`)
- `backend/backups/backend_pre_e2ee_20261213_125018.tar.gz`
- `pwa_pre_refonte2_20261213_125022.tar.gz` (+ `.sha256`)

### Backend
- Modules : cours personnels (permissions ouvertes), quotas de résumés,
  conversion FC/USD, notifications personnelles génériques.
- Migrations appliquées : `payments.0012`, `payments.0013`, `courses.0038`.
- `manage.py check` : OK ; WSGI rechargé ; `/api/health/` 200.
- `/api/summary-quota/` (anonyme) : 401.
- `SummaryQuotaConfig` initialisé : **3 générations gratuites**.
- Services existants : `Abonnement QCM` (500 CDF) avec quota résumés 0.
- Aucun taux de change configuré : les paiements USD seront refusés tant que
  l'administrateur n'ajoute pas un `ExchangeRate` USD→CDF.

### À configurer dans l'admin
1. Formule d'abonnement : quota de résumés (ex. 5), prix, durée, devise.
2. Taux de change USD→CDF si paiement en USD.
3. Vérifier le quota gratuit (3 par défaut).

### PWA
- PWA **1.1.37+87** déployée ; `version.json` live = 1.1.37 / 87, index 200.
- AAB 1.1.37 (87) en cours de construction.
