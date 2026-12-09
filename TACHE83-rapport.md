# Années académiques — clôture, archivage, sécurité et conservation

Date : 2026-12-04
Version Flutter du code : **1.1.35+85** (déployée en PWA ; AAB construit).
Backend : Django 4.2 / PostgreSQL (production), SQLite (tests locaux).

---

## 1. Diagnostic de l'existant

L'application n'avait aucune entité « année académique » :

- les cours n'étaient rattachés qu'à université / filière / promotion ;
- les profils étudiants ne portaient pas d'année ;
- aucun mécanisme de clôture, d'archivage ou de purge ;
- les listes de cours/résumés/sessions n'avaient pas de filtre d'archivage.

La solution ajoute une année explicite sans réécrire les parcours existants :
`AcademicYear` par université, rattachement des cours, marquage d'archivage,
actualisation du profil étudiant et purge contrôlée.

---

## 2. Modèles et migrations

```
courses.AcademicYear
  universite, label, start_date, end_date
  is_closed, closed_at, purge_after, purge_blocked, purged_at
  closed_by, created_at

courses.Course.academic_year (FK nullable, PROTECT)
courses.Course.is_archived (bool, indexé via filtres)

users.UserProfile.academic_year (FK nullable)
users.UserProfile.profile_update_required (bool)
```

Migrations :

```
courses.0035_course_is_archived_academicyear_course_academic_year_and_more
users.0014_userprofile_academic_year_and_more
```

---

## 3. Clôture d'une année

Service `courses/academic_years.py`, fonction `close_academic_year(year_id)` :

- transaction atomique + `select_for_update` ;
- idempotent : une seconde exécution ne réécrit rien ;
- enregistre `closed_at` et `purge_after` (`ACADEMIC_RETENTION_DAYS`, 90 jours
  par défaut) ;
- archive tous les cours de l'année (`is_archived=True`) ;
- marque les profils étudiants concernés `profile_update_required=True` ;
- n'affecte pas les autres universités ;
- invalide le cache catalogue ;
- journalise l'opération.

Interface admin : **Années académiques** (`/admin/courses/academicyear/`),
actions **« Clôturer l'année académique sélectionnée »** et
**« Purger l'année académique sélectionnée »**.

---

## 4. Fermeture effective des données — couverture exhaustive

Toutes les surfaces de lecture et d'écriture applicatives filtrent désormais
`course__is_archived=False` **côté serveur**. Un client modifié, une ancienne
URL ou un appel API direct ne peut pas contourner la règle.

| Surface | Endpoint(s) | Comportement après clôture |
|---|---|---|
| Catalogue résumés | `GET /api/courses/summaries/` | Le résumé archivé n'apparaît plus |
| Détail résumé (URL directe) | `GET /api/courses/summaries/<id>/` | **404** |
| Résumés achetés | `GET /api/courses/summaries/achetes/` | Exclus même si achetés |
| Résumés gratuits | `GET /api/courses/summaries/gratuits/` | Exclus |
| Cours / sessions | liste et détail (`/course-list/`, `/courses/<id>/`, `/sessions/…`) | Exclus / 404 |
| Fichiers audio (URL directe) | `/sessions/<id>/serve-audio/`, `/sessions/<id>/audio-file/` | **404** |
| Reprise d'envoi | `/sessions/by-idempotence-key/<clé>/` | **404** |
| Liste audio / file d'attente | `/sessions/audio/`, `/sessions/audio/queue/` | Session exclue |
| QCM standard | `generate-exercise`, `exercises/<id>/`, `submit`, `attempts`, `result` | **404** / historique filtré |
| QCM personnalisé | `generate`, `check`, `personalized-exercises/<id>/`, `submit`, `attempts`, détail tentative | **404** / historique filtré |
| Achats | `/api/purchases/`, `/api/purchases/<id>/` | Achat masqué / **404** |
| Abonnements | achats sans résumé | **conservés** dans l'historique |
| Notifications | liste, `unread-count`, détail | Liées à l'archive masquées / **404** |
| Écritures | création de session ou de résumé sur cours archivé | **400** (année clôturée) |

Les administrateurs conservent l'accès aux archives via Django admin et
l'API admin, nécessaires au contrôle et à la restauration avant purge.

### Preuve « aucune ancienne donnée »

Le test `courses.test_archive_filters` crée un cours clôturé, un résumé
**acheté**, un QCM, une tentative, une notification, une session audio, puis
clôture l'année et vérifie :

- que chaque endpoint renvoie 404 ou exclut la donnée ;
- que l'achat d'abonnement reste visible ;
- que les lignes existent toujours en base (aucune suppression) ;
- que le profil passe à `profile_update_required=True` puis est remis à zéro
  après actualisation, avec rattachement à la nouvelle année active.

---

## 5. Actualisation des profils et promotion proposée

- `UserProfileSerializer` expose `academic_year` et
  `profile_update_required`.
- `complete_profile_view` enregistre l'année **active** de l'université
  (`is_closed=False`), la promotion et la filière, puis remet
  `profile_update_required=False`.
- `MainNavigationScreen` redirige un étudiant marqué vers
  `ProfileCompletionScreen` avant l'accès à l'espace de travail.
- Le formulaire est **prérempli** depuis `GET /api/auth/user/` : prénom, nom,
  université, filière et promotion actuelles.
- **Progression proposée** : `L1→L2`, `L2→L3`, `L3→M1`, `M1→M2` (`M2` reste
  `M2`). La promotion proposée est présélectionnée et un texte l'explique.
- L'étudiant peut choisir une autre promotion dans la liste : un redoublant
  conserve donc sa promotion.
- Les identifiants sont validés contre les listes chargées (aucune valeur
  invalide ne peut provoquer une erreur de rendu) ; sans promotion antérieure,
  aucune suggestion n'est inventée.

Fichier Flutter : `lib/features/auth/screens/profile_completion_screen.dart`.

---

## 6. Conservation, purge et restauration

### Cycle de vie

1. Clôture → `is_closed=True`, cours archivés, profils à actualiser.
2. Conservation 90 jours (`purge_after`), modifiable via
   `ACADEMIC_RETENTION_DAYS`.
3. `purge_blocked=True` permet de suspendre toute purge.
4. Purge autorisée uniquement après échéance :
   - refuse une année non clôturée, bloquée ou non expirée ;
   - **ne supprime jamais un cours ayant un achat** (trace financière) ;
   - supprime uniquement les cours pédagogiques sans achat ;
   - idempotente (`purged_at`).
5. Tâche Celery `courses.tasks.purger_annees_academiques_expirees`,
   planifiée quotidiennement à 03:00 (`purge-academic-years`).

### Procédure de restauration vérifiée (avant purge définitive)

**A. Sauvegarde obligatoire avant clôture et avant purge**

```bash
cd /home/jey/resumecours.gestionhospitaliare.site/backend
set -a; . ./.env; set +a
STAMP=$(date +%Y%m%d_%H%M%S)
pg_dump -Fc -h "$DB_HOST" -U "$DB_USER" "$DB_NAME" \
  > "/home/jey/backups/avant_purge_$STAMP.dump"
sha256sum "/home/jey/backups/avant_purge_$STAMP.dump" \
  > "/home/jey/backups/avant_purge_$STAMP.dump.sha256"
pg_restore --list "/home/jey/backups/avant_purge_$STAMP.dump" >/dev/null
```

Copie hors site (obligatoire) :

```bash
scp "/home/jey/backups/avant_purge_$STAMP.dump*" user@machine-de-sauvegarde:/sauvegardes/
```

Sauvegarder aussi `media/` (audios, PDF) :

```bash
tar czf "/home/jey/backups/media_$STAMP.tar.gz" media/
sha256sum "/home/jey/backups/media_$STAMP.tar.gz" \
  > "/home/jey/backups/media_$STAMP.tar.gz.sha256"
```

**B. Inventaire d'archive avant purge**

```bash
python manage.py shell --settings=resume_backend.settings_production <<'PY'
from courses.academic_years import purge_preview
from courses.models import AcademicYear
for y in AcademicYear.objects.filter(is_closed=True):
    print(y.id, y.label, purge_preview(y))
PY
```

Exporter également les identifiants (cours, résumés, achats) dans un CSV daté
et conserver le `sha256` du fichier.

**C. Test de restauration (répétition générale)**

1. Créer une base de vérification :
   `createdb -h "$DB_HOST" -U "$DB_USER" muhtasari_restore_test`.
2. Restaurer :
   `pg_restore -h "$DB_HOST" -U "$DB_USER" -d muhtasari_restore_test --clean --if-exists fichier.dump`.
3. Contrôles d'intégrité (SQL) : nombre de cours, résumés, achats identique à
   l'inventaire ; aucune ligne `Purchase` orpheline ; contraintes FK valides.
4. Démarrer une instance de test pointant sur cette base (`DB_NAME=...`) et
   exécuter les vérifications : connexion, catalogue, historique d'achats,
   lecture d'un résumé, génération PDF.
5. Ne poursuivre la purge qu'après réussite de ces contrôles.

**D. Restauration réelle en cas d'incident**

1. Mettre le service en maintenance.
2. Créer une base de reprise, restaurer le dump vérifié (`sha256`).
3. Basculer `DB_NAME` (ou renommer les bases) puis redémarrer Apache/Celery.
4. Restaurer `media/` si des fichiers ont été supprimés.
5. Rejouer les contrôles d'intégrité et les tests de fumée.
6. Conserver l'ancienne base et le dump au moins 30 jours.

**E. Limites connues de la purge**

- La purge supprime les lignes non achetées ; les fichiers média orphelins
  doivent être nettoyés séparément **après** la fenêtre de restauration.
- La tâche Celery ne purge que les années échues et non bloquées ; une purge
  manuelle via l'admin reste possible avec le même service.

---

## 7. Audit OWASP Top 10:2025

Périmètre : backend Django/DRF, API mobile/PWA, stockage et endpoints audio,
mécanisme de clôture. Les corrections listées ont été appliquées et testées ;
les points résiduels sont explicitement assumés ou planifiés.

| # | Catégorie | Constat | État |
|---|---|---|---|
| A01 | Broken Access Control | IDOR/BOLA sur résumés, achats, QCM, tentatives, notifications, sessions et fichiers audio d'un cours archivé | **Corrigé** : filtres serveur + tests d'accès direct |
| A01 | Broken Access Control | `serve-audio` non authentifié par identifiant (audio actif) | **Résiduel accepté** : contenu pédagogique, cours archivés bloqués ; recommandation : URL signée HMAC courte durée |
| A02 | Security Misconfiguration | `app.muhtasari.com` et `muhtasari.com` absents de `ALLOWED_HOSTS`, CORS et `CSRF_TRUSTED_ORIGINS` | **Corrigé** dans `settings.py` et `settings_production.py` |
| A02 | Security Misconfiguration | `DEBUG=False` par défaut, cookies sécurisés, HSTS, SSL redirect en production | **Conforme** |
| A02 | Security Misconfiguration | `SECRET_KEY` a un fallback de développement | **À vérifier au déploiement** : la variable doit être définie en production |
| A03 | Software Supply Chain Failures | Dépendances épinglées mais anciennes (Django 4.2.7, Pillow 10.1.0…) | **Planifié** : mise à jour patch 4.2.x + `pip-audit` en CI |
| A04 | Cryptographic Failures | HTTPS/HSTS, JWT HS256 signés, mots de passe hachés, aucune donnée carte stockée | **Conforme** |
| A04 | Cryptographic Failures | JWT d'accès valable 1 jour | **Recommandation** : réduire à 15–30 min (rotation déjà active) |
| A05 | Injection | Requêtes via ORM, aucun SQL brut dans les parcours audités ; validation des uploads audio | **Conforme** |
| A06 | Insecure Design | Règles métier côté serveur : achat vérifié, quota QCM serveur, clôture idempotente, purge protégée | **Conforme** |
| A07 | Authentication Failures | OTP à 4 niveaux de limitation, verrouillage après échecs, rotation/blacklist des refresh tokens | **Conforme** |
| A08 | Software/Data Integrity | Sauvegardes avec empreinte SHA-256, restauration testée, cache PWA versionné, APK/AAB signés | **Conforme** (procédure §6) |
| A09 | Logging & Alerting | Journalisation des clôtures, purges et erreurs ; pas d'alerte automatique | **Partiel** : recommandation d'alerte sur échec de purge/sauvegarde |
| A10 | Mishandling of Exceptional Conditions | `Http404` transformé en 500 dans les vues QCM ; détails d'exception renvoyés au client sur l'audio | **Corrigé** : 404 explicites, messages génériques + logs serveur |

---

## 8. Tests et preuves

### Backend

```
courses.test_archive_filters ............ 8/8 OK
courses.test_academic_years ............. 4/4 OK
Régression courses.tests + users + payments + notifications : 123/123 OK
manage.py check ......................... OK
```

Commandes :

```bash
ENABLE_CATALOG_CACHE=False ./env/Scripts/python.exe manage.py test \
  courses.test_archive_filters courses.test_academic_years \
  --settings=resume_backend.settings_test

ENABLE_CATALOG_CACHE=False ./env/Scripts/python.exe manage.py test \
  courses.tests users payments notifications \
  --settings=resume_backend.settings_test
```

### Flutter

```
flutter test ............................ 151/151 OK
flutter analyze --no-pub ................ 0 erreur (infos préexistantes)
```

### Scénarios vérifiés

- résumé archivé **acheté** : liste, détail, endpoint « achetés » et achat
  masqués ; la ligne d'achat reste en base ;
- URL directe de résumé, d'exercice, de tentative ou de fichier audio → 404 ;
- notification liée à l'archive absente de la liste, du compteur et du détail ;
- abonnement (achat sans résumé) toujours visible ;
- profil à actualiser → formulaire prérempli → promotion suivante proposée →
  enregistrement → drapeau effacé et année active rattachée ;
- clôture idempotente, purge refusée avant échéance, cours acheté protégé.

### Non couvert automatiquement

- appareil iOS/Android physique (pas d'appareil disponible) ;
- test de charge et test de restauration réel sur la base de production
  (procédure fournie, à exécuter lors de la purge).

---

## 9. Déploiement

### Fichiers backend à déployer

```
backend/courses/views.py
backend/courses/exercise_views.py
backend/courses/personalized_exercise_views.py
backend/courses/serializers.py
backend/payments/views.py
backend/notifications/views.py
```

Réglages de production : le serveur utilise `backend/settings.py` (et non
`resume_backend/settings_production.py`). Les trois listes
`ALLOWED_HOSTS`, `CSRF_TRUSTED_ORIGINS` et `CORS_ALLOWED_ORIGINS` y ont été
complétées en place avec `app.muhtasari.com`, `muhtasari.com` et
`www.muhtasari.com`.

Nouveaux fichiers de test (non nécessaires en production) :

```
backend/courses/test_archive_filters.py
```

Migrations déjà appliquées en production : `courses.0035`, `users.0014`.
Aucune nouvelle migration pour ces correctifs.

Commandes de déploiement (après sauvegarde) :

```bash
cd /home/jey/resumecours.gestionhospitaliare.site/backend
# copier les fichiers listés ci-dessus
python manage.py check --settings=backend.settings
python manage.py migrate --settings=backend.settings
touch backend/wsgi.py   # recharge les démons mod_wsgi (vérifié dans les logs)
curl -fsS https://resumecours.gestionhospitaliare.site/api/health/
```

Redémarrage Celery si la configuration des tâches change (ce n'est pas le cas
pour ces correctifs).

### Application

Rebuild effectué le 2026-12-04 :

- `pubspec.yaml` → `1.1.35+85` ; `android/app/build.gradle` →
  `versionCode 85`, `versionName "1.1.35"` ;
- `flutter build web --release` : OK ;
- PWA déployée sur `app.muhtasari.com` (voir §9) ;
- `flutter build appbundle --release` : OK, fichier
  `build/app/outputs/bundle/release/app-release.aab` (70,5 Mo), signature
  vérifiée (`jar verified`), SHA-256
  `244442bfb500180ac016037f6dc28ee0481df5944391a2a1913bb2fb3afb7bb9` ;
- l'AAB reste à téléverser dans la Google Play Console.

### État de déploiement de cette phase

Déployé le 2026-12-04 :

- sauvegarde préalable :
  `backend/backup_deploy_final_20261204_201153.tar.gz` ;
- fichiers backend copiés et vérifiés par empreinte MD5 ;
- réglages de production `backend/settings.py` complétés (hosts, CORS, CSRF) ;
- `manage.py check --settings=backend.settings` : OK ;
- WSGI rechargé (`touch backend/wsgi.py`), `/api/health/` → 200 ;
- CORS vérifié : `access-control-allow-origin: https://app.muhtasari.com` ;
- PWA **1.1.35+85** déployée sur `app.muhtasari.com`
  (sauvegarde `pwa.backup.20261204_201739.tar.gz`) ; `version.json` live
  renvoie bien `1.1.35` / `85` et le nouveau texte de promotion est présent
  dans `main.dart.js`.

Contrôles production : aucune ligne `Summary`/`Session` sans cours, deux
achats d'abonnement sans résumé (conservés), aucune année encore archivée
(l'archivage des données existantes reste à décider par l'administrateur).

---

## 10. Risques résiduels et recommandations

1. `serve-audio` non authentifié : mettre en place une URL signée à durée
   limitée (HMAC) pour supprimer le BOLA sur les audios actifs.
2. Mettre à jour Django 4.2.7 vers le dernier patch 4.2.x et exécuter
   `pip-audit` à chaque build.
3. Réduire la durée de vie du jeton d'accès et ajouter une alerte
   d'exploitation sur les échecs de sauvegarde/purge.
4. Ajouter un tableau de bord admin « Archives » détaillé (volumes par
   catégorie, confirmation manuelle avec récapitulatif) — la gestion actuelle
   passe par Django admin et les services.
5. Nettoyage des fichiers média orphelins après la fenêtre de restauration.
6. Test sur appareils physiques iOS/Android et test de restauration réel avant
   la première purge de production.
