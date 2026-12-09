# Tâche 79 — Lecture audio fiable et transferts réellement en arrière-plan

Date : 2026-11-13
Périmètre : Flutter Web/PWA, Android et iOS, plus le watchdog de transcription
backend (§8). **PWA et correctif backend déployés sur le VPS le 2026-11-13**
(§§7–8). Aucun test sur appareil réel.

---

## 1. Audit — causes réelles identifiées

### 1.1 Pourquoi l'audio refusait de se lire

Les deux erreurs observées viennent du **même moteur** : sur le Web, la lecture
passait par `audioplayers` et sa source `BytesSource`.

| Constat | Cause |
|---|---|
| `NotSupportedError: The operation is not supported` | `audioplayers_web` crée une source à partir des octets avec le MIME fourni. Un fichier dont l'extension ne correspond pas au contenu (`.aac` contenant du MP4, fichier renommé) était annoncé avec un MIME faux ; le navigateur refuse. |
| `WebAudioError … (Code: 4)` | Code 4 = `MEDIA_ERR_SRC_NOT_SUPPORTED` du `HTMLMediaElement`. Même cause : type MIME/conteneur incompatible avec le décodeur, notamment un AAC brut (`audio/aac`) sur Safari, ou un WebM/Opus sur une version de Safari qui ne le décode pas. |
| Durée `00:00` | La durée était demandée via `tempPlayer.getDuration()` après `setSource(BytesSource(...))`. Sur Safari, les métadonnées ne sont pas toujours disponibles à ce moment : `null` → `_recordDuration = 0`. Le fichier était accepté avec « durée non vérifiable » et affiché `00:00`. |
| Fichiers de 63 Mo | Les octets étaient chargés en mémoire puis confiés d'un bloc au lecteur (décodage WebAudio complet), au lieu d'être streamés. |
| Écran d'enregistrement | Il utilisait **son propre `AudioPlayer`** (`BytesSource` sur Web), sans passer par le service corrigé en tâche 78 : ni durée, ni progression, ni message d'erreur exploitable. |
| Fichier importé | Le MIME était déduit **uniquement de l'extension** (`case 'aac': audio/aac`), jamais de la signature binaire. Un `.m4a`/`.aac` réel contenant du MP4 était donc mal annoncé. |

### 1.2 Pourquoi le transfert iOS était « interrompu par le système »

- `background_downloader` utilise bien `URLSession` d'arrière-plan sur iOS et
  WorkManager sur Android — ce point était correct.
- Mais au retour dans l'application, `ApiService.uploadAudio` faisait
  **`annulerTacheArrierePlan(previousNativeTaskId)` systématiquement** avant de
  créer une nouvelle tâche. Si le transfert `URLSession` tournait encore, il
  était tué par l'application elle-même, puis l'échec était présenté comme une
  interruption système.
- `stallTimeout: 5 min` : sur un fichier de plusieurs dizaines de Mo et un
  réseau mobile, une pause de progression de 5 minutes (suspension de
  l'application) pouvait marquer la tâche en échec.
- Garde-fou de démarrage de **15 s** : trop court sur réseau mobile, il annulait
  la tâche native avant qu'elle ait pu démarrer.
- Les messages annonçaient une « reprise automatique » sans vérifier qu'une
  tâche native existait réellement (faux sur PWA Safari).
- Aucune vérification « le serveur a-t-il déjà reçu cet audio ? » avant de
  relancer un envoi après retour.

---

## 2. Corrections apportées

### 2.1 Nouveau lecteur Web (`lib/services/audio_playback_web.dart`)

- `HTMLAudioElement` + `Blob` + URL `blob:` avec le **type MIME réel**.
- Le fichier est **streamé** (pas de décodage intégral en mémoire).
- Durée lue sur `loadedmetadata` / `durationchange` → plus de `00:00`.
- Position sur `timeupdate`, pause/reprise/arrêt/seek/volume.
- États `waiting`/`stalled`/`play`/`playing` → indicateur de chargement.
- `error.code` traduit explicitement :
  - 3 → fichier corrompu ou codec illisible ;
  - 4 → « Format audio non pris en charge par ce navigateur (MIME). Utilisez
    un fichier M4A (AAC) ou MP3 » ;
  - réseau → erreur réseau ;
  - autoplay bloqué → demande de retoucher « Écouter ».
- `durationOf(bytes, mime)` : lit la durée sans démarrer la lecture, avec délai
  de 20 s ; retourne `null` si les métadonnées sont illisibles — **jamais
  « fichier vide »**.
- Libération des URL `blob:` et des écouteurs à l'arrêt/au remplacement.
- Version de repli `audio_playback_web_stub.dart` : Android/iOS ne compilent
  jamais `package:web`.

### 2.2 Détection du format (`lib/services/audio_mime.dart`)

- `mimeAudioEffectif(octets, mimeDéclaré)` : **la signature binaire prime sur
  l'extension/le MIME déclaré**. Un `.aac` contenant du MP4 est annoncé
  `audio/mp4`.
- `extensionAudioDepuisMime()` : extension correcte pour le fichier temporaire
  remis à AVPlayer.
- Les signatures reconnues : MP4/M4A (`ftyp`), WAV (`RIFF`), WebM (EBML), Ogg,
  FLAC, CAF, AMR, MP3 (ID3/trame MPEG), AAC ADTS.

### 2.3 Service de lecture unifié (`lib/services/audio_file_player_service.dart`)

- Un seul lecteur pour les deux plateformes : `WebAudioPlayback` sur Web,
  `audioplayers` sur Android/iOS.
- Nouvelles méthodes `playBytes` et `playFile` (fichier de cache/import).
- Sur mobile : fichier temporaire **avec extension déduite du contenu**, puis
  `setSource` + `getDuration` (la durée est forcée après ouverture) +
  `resume`.
- État de chargement exposé (`isLoading`, `onLoadingChanged`).
- Nettoyage du fichier temporaire précédent avant chaque nouvelle lecture.
- Arrêt du lecteur précédent avant d'écraser son fichier.
- Erreurs `PlatformException` traduites en message compréhensible.
- Initialisation paresseuse : un appui sur « Écouter » avant la fin de
  l'initialisation fonctionne quand même.

### 2.4 Widget (`lib/widgets/audio_file_player_widget.dart`)

- Indicateur de chargement réel, libellé « Chargement… ».
- Durée et position remontées par le nouveau moteur.
- Le service n'est plus détruit au `dispose` (singleton).

### 2.5 Écran d'enregistrement (`record_audio_screen.dart`)

- Utilise le service commun (plus de `AudioPlayer` local).
- Import : MIME déduit du contenu, durée lue avant acceptation, message
  « durée non vérifiable » conservé, affichage `Durée : inconnue` au lieu de
  `00:00`.
- Lecture : sur mobile, joue directement le fichier enregistré (pas de copie
  de 60 Mo) ; sur Web, les octets.
- Barre de progression + temps écoulé / durée réelle sous les boutons
  « Écouter » (enregistrement courant et enregistrements sauvegardés).
- Bouton « Écouter » : `Chargement…` → `Lecture…`, arrêt possible pendant le
  chargement.
- Message de reprise honnête : vérifie le statut natif du brouillon avant
  d'annoncer une reprise automatique ; sinon « ouvrez le brouillon pour
  relancer ».

### 2.6 Écran de suivi (`audio_sessions_screen.dart`)

- Lit les fichiers serveur avec le service commun (Web : HTML5 + Blob ;
  mobile : fichier en cache + service).
- Plus aucun `BytesSource` sur Web.
- La réconciliation ne déclare un transfert interrompu qu'après vérification
  du statut natif et de la présence côté serveur.

### 2.7 Transferts en arrière-plan (`api_service.dart`, `background_upload_io.dart`)

- **Avant toute reprise** : `sessionByIdempotenceKey` vérifie si le serveur a
  déjà reçu l'audio. Si oui, la session est retournée sans retransférer un
  octet (aucun doublon, même après un arrêt forcé).
- **Adoption de la tâche native active** : si `URLSession`/WorkManager signale
  `running`, `enqueued`, `waitingToRetry`, `paused` ou `complete`, le même
  identifiant de tâche est réutilisé. L'application ne tue plus un transfert
  en cours. Une tâche réellement échouée est annulée puis recréée avec un
  jeton neuf (même clé d'idempotence).
- Web/Background Fetch : comportement inchangé (une nouvelle `fetch` avec le
  même id est impossible) ; repli documenté.
- `stallTimeout` porté de 5 à **30 minutes**.
- Garde-fou de démarrage porté de 15 à **60 secondes**.
- La réconciliation considère une tâche native `complete` comme « à confirmer »
  et non comme perdue.
- Aucune suppression du fichier local ni du brouillon avant confirmation
  serveur.

---

## 3. Fichiers modifiés

```
lib/services/audio_playback_web.dart            (nouveau)
lib/services/audio_playback_web_stub.dart       (nouveau)
lib/services/audio_draft_reconciliation.dart    (nouveau)
lib/services/audio_mime.dart
lib/services/audio_file_player_service.dart
lib/services/api_service.dart
lib/services/background_upload_io.dart
lib/widgets/audio_file_player_widget.dart
lib/features/upload/screens/record_audio_screen.dart
lib/features/upload/screens/audio_sessions_screen.dart
lib/features/app/screens/main_navigation_screen.dart
pubspec.yaml                                    (dépendance directe `web: ^1.1.1`)
test/audio_mime_test.dart                       (nouveau, 12 tests)
test/audio_playback_web_test.dart               (nouveau, navigateur requis)
```

Aucune migration, aucun changement de modèle, aucune modification des règles
métier backend, Deepgram/DeepSeek/Celery, ni des écrans de paiement.

---

## 4. Tests réellement exécutés

| Test | Résultat |
|---|---|
| `flutter analyze` (fichiers modifiés) | **Aucune erreur** ; seuls des avertissements préexistants (champs/imports inutilisés) |
| `flutter test` (suite complète, VM) | **130/130 OK** (118 existants + 12 tests MIME) |
| `flutter build web --release --base-href=/` | **Build réussi** (les interop `package:web` compilent) |
| `flutter test test/audio_playback_web_test.dart --platform chrome` | **Non exécuté** : le lanceur Chrome est resté bloqué sur cette machine (aucun résultat produit). Le fichier de test est fourni et analyse sans erreur, mais il ne compte pas comme validé. |

### Non testé — à faire sur appareils réels

- iPhone : enregistrement récent `.m4a`, import `.aac`, `.mp3`, fichier
  volumineux, import depuis Fichiers iOS ; lecture / pause / reprise / arrêt /
  durée / progression.
- Safari PWA : mêmes fichiers ; vérifier le message explicite pour un codec
  non supporté.
- Android : lecture locale et lecture d'une session serveur.
- Transferts : quitter l'application, verrouiller l'écran, couper/rétablir
  Internet, revenir, fermer puis rouvrir, arrêt forcé — sur Android natif,
  iOS natif et PWA Safari, en vérifiant l'absence de doublon
  (`idempotence_key`) et la conservation du brouillon.

---

## 5. Limites techniques confirmées (§12)

### A. AAC brut ADTS

- Détection **avant** lecture sur Web : `HTMLMediaElement.canPlayType(mime)`.
  Une chaîne vide (Safari et AAC ADTS) affiche immédiatement :
  « Ce format audio n'est pas compatible avec la lecture sur cet appareil.
  Veuillez importer un fichier M4A ou MP3. »
- Si l'échec survient pendant la lecture, `error.code == 4` produit le même
  message. Sur mobile, un `PlatformException` du décodeur produit aussi ce
  message, sans code technique.
- Le message constant est `messageAudioNonCompatible` (`audio_mime.dart`) et
  est affiché comme information, pas comme erreur technique rouge.
- Un `.aac` contenant réellement un conteneur MP4 est annoncé `audio/mp4`
  grâce à la signature `ftyp` et se lit normalement.
- Aucun transcodeur n'a été ajouté (conversion systématique interdite).

### B. PWA Safari — transfert après fermeture

- Aucune reprise automatique n'est promise sur Web.
- Message si une Background Fetch est active (Chrome) : le transfert reste
  pris en charge **tant que l'onglet reste ouvert**.
- Message sinon : transfert interrompu, fichier et brouillon conservés,
  relance explicite depuis le brouillon ; la fermeture de l'onglet empêche
  toute continuité.
- Aucune reprogrammation automatique au retour n'est faite sur Web
  (réappeler l'envoi annulerait une Background Fetch encore active).
- À la réouverture : le brouillon est relu et l'état réel est redemandé au
  serveur (`sessionByIdempotenceKey`) avant toute nouvelle tentative.

### C. Arrêt forcé de l'application

- Nouveau service `AudioDraftReconciliationService.reconcilierAuDemarrage()`,
  appelé après authentification depuis `MainNavigationScreen`.
- Il interroge le serveur par clé d'idempotence ; si l'audio est déjà reçu, le
  brouillon est supprimé (pas de doublon) ; sinon :
  - tâche native encore active → état `uploading` conservé ;
  - tâche terminée/interrompue → état `pending`, reprise proposée ;
  - fichier audio et métadonnées toujours conservés.
- Aucune garantie de poursuite après un arrêt forcé n'est affichée.

---

## 6. Validation §12 — résultats réels

| Scénario | Statut |
|---|---|
| AAC brut ADTS sur Safari iOS | **Non exécuté** (pas d'appareil iOS disponible) |
| AAC dans un conteneur MP4 (fichier `.aac`) | **Non exécuté sur appareil** ; la détection `ftyp → audio/mp4` est testée unitairement |
| M4A et MP3 sur Safari iOS | **Non exécuté** |
| Fermeture PWA pendant un transfert / réouverture | **Non exécuté** |
| Arrêt forcé natif et récupération au redémarrage | **Non exécuté** |
| Détection de contenu (MP4/WAV/MP3/AAC/WebM) | **Testé** : 12 tests `test/audio_mime_test.dart` OK |
| Message AAC ADTS exact et sans code technique | **Testé** unitairement |
| `durationOf` dans un vrai navigateur | **Non exécuté** : `flutter test --platform chrome` reste bloqué sur cette machine (deux tentatives, aucun résultat) |

Ces scénarios ne sont **pas déclarés validés**. Les tests unitaires ne
remplacent pas Safari iOS ni les appareils réels.

---

## 7. Déploiement

### 7.1 PWA — déployée le 2026-11-13

- `flutter build web --release --base-href=/` : build final réussi
  (1.1.23+71, `firebase-config.js` sans placeholder).
- Sauvegarde serveur : `pwa.backup.20261113_214133/`.
- Bundle copié dans `/home/jey/resumecours.gestionhospitaliare.site/pwa/`.
- SHA-256 identiques local/serveur pour `index.html`, `main.dart.js`, `sw.js`,
  `manifest.json`, `version.json`, `flutter_bootstrap.js`,
  `firebase-config.js`, `firebase-messaging-sw.js`.
- Le `main.dart.js` servi est bien le nouveau (`85a4e04d…`, différent du
  précédent `609339…`).
- Vérifications HTTPS : `/` 200 `text/html`, `/sw.js` 200
  `text/javascript`, `/manifest.json` 200, `/version.json` 1.1.23+71,
  **`/api/health/` 200** (backend Android intact).
- Retour arrière : `rm -rf pwa && mv pwa.backup.20261113_214133 pwa`.

### 7.2 Backend

Aucun fichier backend n'était concerné par la partie lecture audio. Le
correctif du watchdog et le lot `upload-token` (§8) ont ensuite été déployés,
avec la migration `0032`. Le redémarrage Celery de la tâche 78 est indépendant.

---

## 8. Correctif du 2026-11-13 (sauvegarde / traitement en arrière-plan)

### 8.1 Preuves serveur

Les journaux Apache du VPS montrent, pour l'`upload-audio` :

- **réussites** : `201`, agent `Dart/3.13 (dart:io)` — application native ;
- **échecs** : `500` avec
  `mod_wsgi: Request data read error … Connection reset by peer`,
  agent **iPhone Safari**, à 18:35, 18:37, 18:40 et 22:01. La connexion est
  coupée par le client **en plein envoi** ; aucune session n'est créée.

Les dernières sessions créées (25, 26, 27) sont toutes `summarized` : le
traitement Celery fonctionne quand l'upload aboutit. En revanche une session
de 87 minutes (session 23) avait été marquée `failed` par le watchdog
« aucune progression depuis 10 minutes » alors que le traitement était long.

### 8.2 Causes identifiées

1. **La route `upload-token` n'existait pas sur le serveur.** Tout le lot
   « jeton d'upload court » de la tâche 78 (modèle `UploadToken`, module
   `upload_token.py`, route, migration `0032`) n'avait jamais été déployé.
   Conséquence : `createUploadToken` recevait un 404, la tâche native
   n'était donc **jamais démarrée**, et **chaque envoi retombait sur Dio** —
   y compris sur iOS où Dio ne survit pas à la suspension. C'est la cause
   principale du « transfert en arrière-plan qui ne marche pas ».
2. **Suspension de Safari pendant un envoi long.** Le fichier de 63 Mo
   (87 minutes, 128 kbps) met plusieurs minutes sur réseau mobile ; si
   l'onglet passe en arrière-plan ou que l'écran se verrouille, Safari coupe
   l'XHR → `Connection reset by peer`. C'est la limite PWA déjà documentée,
   aggravée par la taille du fichier.
3. **Attente infinie de `navigator.serviceWorker.ready`.** La détection du
   moteur Background Fetch pouvait ne jamais se résoudre (première visite,
   service worker en échec) : l'envoi restait sur « Préparation de l'envoi… »
   au lieu de basculer sur l'envoi classique.
4. **Watchdog de transcription fixé à 10 minutes.** Pour un cours de 90
   minutes, la file pouvait marquer `failed` une transcription encore active.

### 8.3 Corrections appliquées

- **Débit d'enregistrement 128 → 48 kbps** (mono, 44,1 kHz) : fichier divisé
  par ~2,5 pour les nouveaux enregistrements, sans changer le format ni la
  compatibilité. Suffisant pour la transcription.
- **Avertissement renforcé sur Web** pour tout fichier ≥ 25 Mo : taille réelle,
  durée d'envoi possible, garder l'écran allumé et l'application au premier
  plan, et **privilégier l'application native sur iPhone** pour les gros
  fichiers. Le brouillon reste conservé en cas d'échec.
- **Timeouts de 3 s** sur `serviceWorker.ready`, `registration.get`,
  `caches.open/match/text` : si le navigateur ne fournit pas Background Fetch,
  l'envoi bascule immédiatement sur le transfert classique au lieu de rester
  bloqué.
- **Watchdog adapté à la durée** (`backend/courses/views.py`) : délai =
  10 minutes + durée de l'audio (borné à 3 h), mesuré sur `updated_at` mis à
  jour à chaque étape par le worker. Une transcription de 90 minutes n'est
  plus déclarée morte au bout de 10 minutes.
- Journalisation de l'exception réelle de la file audio (au lieu d'un simple
  500 muet).

### 8.4 Tests exécutés

- Backend : `manage.py check` OK ;
  `courses.tests_audio_expiration` **5/5 OK** ;
  `courses.tests.AudioSessionsNoNPlusOneTest` **4/4 OK** (non-régression file).
- Flutter : `flutter analyze` sans erreur ; `flutter test` **130/130 OK** ;
  `flutter build web --release` réussi.
- Toujours **non testé** sur appareil réel : coupure Safari, verrouillage,
  reprise, gros fichier importé.

### 8.5 Limites qui restent

- La fermeture/suspension de l'onglet Safari interrompt toujours un envoi en
  cours : aucun code ne peut l'éviter sans Background Fetch (absent sur iOS).
- Un fichier **importé** de 63 Mo reste lourd ; il n'est pas recompressé
  (aucun transcodeur embarqué). L'application native est recommandée pour ces
  fichiers.
- Aucun envoi **par morceaux/resumable** n'a été ajouté : après une coupure en
  plein corps, le fichier est renvoyé en entier (la clé d'idempotence évite
  seulement les doublons si le serveur l'avait déjà reçu).

### 8.6 Déploiement effectué le 2026-11-13

Backend (sauvegarde `courses_backup_20261113_224405/`) :

```
backend/courses/models.py
backend/courses/urls.py
backend/courses/views.py
backend/courses/upload_token.py                 (nouveau)
backend/courses/migrations/0032_uploadtoken_and_more.py
```

- SHA-256 identiques local/serveur ; `manage.py check` OK ;
- migration `courses.0032_uploadtoken_and_more` appliquée ;
- Apache rechargé (`touch backend/backend/wsgi.py`) ;
- vérifications : `POST /api/courses/sessions/upload-token/` → **401**
  (route désormais présente, authentification exigée), `/api/health/` → 200.

PWA (sauvegarde `pwa.backup.20261113_224513/`) :

- bundle final déployé dans `/home/jey/resumecours.gestionhospitaliare.site/pwa/` ;
- SHA-256 identiques pour les 8 fichiers clés ;
- `main.dart.js` servi : `b9d6b924…` (nouveau build) ;
- `/` 200, `/sw.js` 200, `/version.json` 200, `/api/health/` 200.
