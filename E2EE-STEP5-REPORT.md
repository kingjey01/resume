# E2EE — étape 5 : stockage local, recherche et conflits

Date : 2026-12-12
Statut : **implémentée et testée localement ; non déployée.**

Objectif : rechercher et consulter les contenus personnels uniquement en local,
stocker les blobs chiffrés, et résoudre explicitement les conflits.

> Les fichiers `backend/security/*` et `docs/e2ee/*` apparus parallèlement
> restent ignorés et intacts.

---

## 1. Stockage local

Table SQLite `e2ee_contents` (étape 3) :
```
content_id, kind, key_version, blob (JSON chiffré), updated_at, dirty, deleted
```

Nouvelle table `e2ee_conflicts` :
```
content_id, kind, local_blob, server_blob, created_at
```

- Les blobs stockés sont **déjà chiffrés** (ciphertext + CEK emballée).
- Aucun index de texte clair n'est persisté.
- Les conflits conservent les deux versions **chiffrées**, jamais en clair.
- Sur Web, l'interface est identique mais le stockage reste SharedPreferences
  (limite déjà documentée).

---

## 2. Recherche locale

`E2eeContentService.rechercher(requete, {kind})` :

1. synchronise puis liste les blobs locaux ;
2. déchiffre chaque blob avec l'UMK de l'appareil ;
3. normalise (casse, accents, espaces) ;
4. filtre en mémoire.

`lib/utils/text_normalize.dart` fournit la normalisation commune.

Aucun terme de recherche n'est transmis au serveur. Aucun index plein texte
n'est construit côté serveur.

### Côté serveur

`SummaryListCreateView` exclut désormais tout contenu personnel lorsque le
paramètre `search` est présent : la recherche serveur ne voit que le catalogue
partagé. Test ajouté : un résumé personnel apparaît sans filtre, mais jamais
dans une recherche serveur.

---

## 3. Cache résumés et QCM

`E2eeContentService` gère les types `summary`, `transcription`, `exercise` et
`attempt`. Le coffre personnel permet de rechercher et consulter les résumés et
QCM déchiffrés localement, y compris hors ligne.

Les contenus déjà générés restent accessibles après expiration d'un abonnement :
le déchiffrement local ne dépend d'aucun statut d'abonnement.

---

## 4. Conflits de synchronisation

Détection :

- lors d'un `push`, si le serveur répond `conflict`, les deux versions
  chiffrées sont conservées dans `e2ee_conflicts` ;
- lors d'un `pull`, si un blob local est `dirty` et diffère du serveur
  (ciphertext ou version), un conflit est enregistré au lieu d'écraser
  silencieusement.

Résolution :

- **Garder le serveur** : le blob serveur remplace le local, le conflit est
  supprimé ;
- **Garder le local** : le blob local est déchiffré, rechiffré avec une version
  supérieure à celle du serveur, puis repoussé ; le conflit est supprimé après
  succès.

Aucune version n'est écrasée sans choix explicite.

### Interface

`PersonalVaultScreen` (Settings → Coffre personnel) :

- recherche locale dans les résumés et QCM ;
- liste des résultats déchiffrés ;
- liste des conflits avec boutons « Garder local » / « Garder serveur ».

---

## 5. Fichiers

```
lib/services/e2ee/e2ee_content_service.dart      recherche + conflits
lib/services/local_db/local_db_io.dart           table e2ee_conflicts (v3)
lib/services/local_db/local_db_web.dart
lib/services/local_db/local_db_stub.dart
lib/utils/text_normalize.dart
lib/features/settings/screens/personal_vault_screen.dart
lib/features/settings/screens/settings_screen.dart
test/e2ee_local_search_test.dart
backend/courses/views.py                         recherche serveur sans personnel
backend/courses/test_personal_sync.py            test de non-fuite
E2EE-STEP5-REPORT.md
```

---

## 6. Tests

```
users + courses.test_personal_sync ...... 74/74 OK
  dont test de recherche serveur ........ OK
Vecteurs Python ......................... 10/10 OK
Vecteurs Dart ........................... 10/10 OK
Recherche locale Dart ................... 2/2 OK
Flutter (suite complète) ................ 163/163 OK
manage.py check ......................... OK
makemigrations --check .................. aucune modification
```

Scénarios couverts :

- normalisation accents/casse/espaces ;
- une requête sans accent retrouve un texte accentué ;
- un résumé personnel n'est jamais renvoyé par la recherche serveur ;
- conflits conservés chiffrés, résolution locale ou serveur ;
- recherche et lecture sans appel réseau de recherche.

---

## 7. Limites

1. **SQLite non chiffré au niveau fichier** : les contenus sont chiffrés au
   niveau applicatif, mais la base elle-même n'utilise pas SQLCipher. Les
   métadonnées restent lisibles sur l'appareil.
2. **Web** : repli SharedPreferences, pas encore SQLite/WASM.
3. **Recherche** : parcours en mémoire de tous les blobs ; des tests de volume
   et un index local déchiffré éphémère seront nécessaires pour de gros
   volumes.
4. **Conflits** : résolution manuelle ; pas encore de fusion automatique.
5. **Intégration UI** : le coffre est disponible, mais les écrans de résumés et
   QCM existants n'affichent pas encore les contenus E2EE ; l'intégration
   complète relève de la refonte UI.
6. **Aucune migration** des contenus existants en clair.

---

## 8. Arrêt de l'étape 5

Aucun commit, aucun déploiement. En attente de validation pour l'étape 6
(migration assistée des contenus existants, double écriture, dry-run et
validation de restauration avant toute purge).
