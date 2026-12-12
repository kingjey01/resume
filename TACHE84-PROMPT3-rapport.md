# Prompt 3 — Espace personnel, SQLite et synchronisation (checkpoint)

Date : 2026-12-12
Branche : `refonte-modele-public`
Statut : **première tranche implémentée et testée localement ; non déployée.**

---

## 1. Périmètre réalisé

### 1.1 Cours personnels (backend)

```
Course.owner   FK User (null pour un cours partagé)
Course.scope   'shared' | 'personal' (indexé)
Course.client_id  UUID unique généré hors-ligne
Summary.scope  'shared' | 'personal' (indexé)
Summary.client_id  UUID unique
```

- Un étudiant crée désormais des cours **personnels**, même sans cohorte.
- Un CP/ADMIN conserve la création **partagée** par cohorte.
- Isolation stricte : un cours personnel n'apparaît que pour son propriétaire ;
  les autres utilisateurs reçoivent 403/404.
- Le cache de la liste des cours est désormais **par utilisateur** : une réponse
  contenant des cours personnels n'est jamais partagée entre membres d'une
  cohorte.
- Les résumés personnels sont consultables immédiatement, **sans validation
  CP**, ne sont pas achetables et n'entrent pas dans les commissions.

### 1.2 Détection de doublons

- Normalisation serveur (`courses/personal.py`) : casse, accents, espaces
  multiples et espaces de bord ignorés.
- Refus à la création d'un cours personnel équivalent.
- Endpoint `GET /api/courses/check-duplicate/?nom=...`.
- Même normalisation côté Flutter avant l'ajout local.

### 1.3 Synchronisation hors-ligne (backend)

Modèle `SyncOperation` : journal idempotent par utilisateur.

```
POST /api/courses/sync/push/   opérations create/update/delete
GET  /api/courses/sync/pull/   cours modifiés + IDs supprimés depuis `since`
```

- Clé `idempotence_key` générée par le client : rejouer une opération ne crée
  pas de doublon.
- `client_id` : un cours créé hors-ligne est reconnu à la synchronisation.
- Conflit si la version serveur est plus récente que `client_updated_at` :
  l'état serveur est renvoyé, le client ne l'écrase pas silencieusement.
- Suppressions propagées par tombstone (`deleted_course_ids`).
- Limite de 100 opérations par requête.

### 1.4 Stockage local Flutter

```
lib/services/local_db/local_db_io.dart    SQLite mobile (sqflite)
lib/services/local_db/local_db_web.dart   repli PWA (SharedPreferences)
lib/services/local_db/local_db_stub.dart  repli tests/desktop
lib/services/personal_course_service.dart orchestrateur local + sync
```

Tables SQLite : `courses`, `sync_queue`, `sync_state`.

- Les cours sont enregistrés localement avant tout appel réseau.
- File d'attente persistante des opérations ; reprise automatique au prochain
  `sync()`.
- Les fichiers audio ne sont **pas** stockés en base : uniquement leurs
  références, comme demandé.
- L'écran « Créez vos premiers cours » utilise ce service : création,
  modification, suppression et détection de doublons fonctionnent hors ligne.

### 1.5 Audio et sessions personnelles

- Le propriétaire d'un cours personnel peut uploader un audio et lancer le
  traitement, sans être CP.
- Les listes et accès directs aux sessions incluent les sessions personnelles
  du propriétaire.
- Le pipeline Soniox/DeepSeek/Celery est inchangé.

---

## 2. Fichiers modifiés / créés

Backend :

```
backend/courses/models.py                 owner, scope, client_id, SyncOperation
backend/courses/personal.py               normalisation + doublon
backend/courses/sync_views.py             push / pull / check-duplicate
backend/courses/views.py                  cours personnels, résumés, sessions, audio
backend/courses/permissions.py            accès propriétaire sans cohorte
backend/courses/serializers.py            scope/client_id, accès résumé personnel
backend/courses/audio_processing.py       résumé personnel auto-consultable
backend/courses/urls.py                   routes de synchronisation
backend/payments/views.py                 achat d'un résumé personnel refusé
backend/courses/migrations/0036_course_client_id_course_owner_course_scope_and_more.py
backend/courses/test_personal_sync.py     9 tests
```

Flutter :

```
lib/services/local_db/local_db_io.dart
lib/services/local_db/local_db_web.dart
lib/services/local_db/local_db_stub.dart
lib/services/personal_course_service.dart
lib/services/api_service.dart             syncPush / syncPull / checkCourseDuplicate
lib/features/upload/screens/create_cours_screen.dart  mode premier lancement local
pubspec.yaml / pubspec.lock               dépendance sqflite
```

---

## 3. Tests

```
Backend : 187/187 OK
  (courses.tests, test_personal_sync, test_archive_filters,
   payments, users, analytics, notifications)

manage.py check : OK
makemigrations --check : aucune modification
Migration courses.0036 appliquée localement : OK

Flutter : 151/151 OK
flutter analyze (fichiers Prompt 3) : 0 erreur
```

Scénarios couverts :

- création personnelle sans cohorte ;
- doublon casse/accents/espaces refusé ;
- isolation entre deux utilisateurs ;
- résumé personnel visible du seul propriétaire ;
- push idempotent (même clé deux fois → un seul cours) ;
- pull + suppression propagée ;
- conflit lorsque le serveur est plus récent.

---

## 4. Limites et travail restant

1. **Sauvegarde distante chiffrée** : non implémentée. Les décisions valident
   un stockage local prioritaire et une sauvegarde chiffrée côté application ;
   le serveur ne doit pas conserver les contenus en clair. Aujourd'hui, le
   serveur stocke encore transcriptions et résumés en clair : **la mise en
   production de cette tranche seule n'est pas conforme à cette décision**.
2. **Code de récupération + e-mail facultatif** : non implémentés. Ils doivent
   être conçus avec le chiffrement (la clé de restauration dépend du code).
3. **SQLite sur PWA** : le repli Web utilise SharedPreferences, pas SQLite.
   Une migration vers SQLite/WASM est nécessaire pour une parité complète.
4. **Synchronisation limitée aux cours** : résumés, transcriptions, QCM et
   tentatives ne sont pas encore mis en file ni tirés hors ligne.
5. **Résolution de conflit** : l'état serveur est renvoyé et conservé, mais
   l'interface ne propose pas encore de choix à l'utilisateur.
6. **Synchronisation en arrière-plan** : déclenchée par les actions de
   l'application, pas par un planificateur périodique.
7. **Quota de génération** : l'upload personnel fonctionne, mais le quota de
   résumés relève du Prompt 4. À ne pas exposer en production avant.
8. **Tests Flutter** : 151/151 OK.

---

## 5. Conclusion

La première tranche du Prompt 3 est fonctionnelle : cours personnels isolés,
doublons détectés localement et côté serveur, stockage SQLite mobile, file
d'opérations idempotente, synchronisation push/pull avec conflits et
suppressions, résumés personnels consultables sans validation CP.

La suite (sauvegarde chiffrée, récupération de compte, cache complet
résumés/QCM, SQLite Web, interface de conflits) doit être traitée avant tout
déploiement, en particulier parce que le serveur conserve encore les contenus
en clair.
