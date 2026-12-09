# Tâche 78 — Transferts réellement en arrière-plan

Date : 2026-11-13
Périmètre : analyse Android/iOS/PWA, implémentation PWA Background Fetch.
Aucun transfert natif Android/iOS modifié. **Aucun déploiement effectué.**

## 1. Analyse des mécanismes réels

### Android

- `background_downloader` (`lib/services/background_upload_io.dart`) confie
  l'upload à **WorkManager** avec `TransferHint.largeFile` (transfert par
  cycles, reprises) et `retries: 3`.
- `flutter_foreground_task` maintient un **service de premier plan** pendant
  l'enregistrement et l'envoi ; permissions `FOREGROUND_SERVICE`,
  `FOREGROUND_SERVICE_MICROPHONE` et `FOREGROUND_SERVICE_DATA_SYNC` présentes.
- L'audio est envoyé via ce chemin natif depuis `ApiService.uploadAudio`
  (import conditionnel `dart:library.io`), pas via Dio seul.

### iOS

- Même uploader `background_downloader` : il utilise **URLSession
  d'arrière-plan** sur iOS, ce qui poursuit le transfert écran verrouillé ou
  application suspendue.
- `UIBackgroundModes` contient `audio` et `remote-notification`.
- Aucun changement nécessaire : le mécanisme était déjà en place.

### PWA

- Les API navigateur réellement capables de poursuivre un transfert après
  fermeture/masquage de l'onglet sont limitées. **Background Fetch** est la
  seule prévue pour cela ; Safari iOS ne l'implémente pas.
- Une architecture native/hybride reste nécessaire pour iOS si l'exigence
  « application fermée » doit être garantie.

## 2. Implémentation PWA Background Fetch

- Nouveau `lib/services/background_upload_web.dart` :
  - détection de `navigator.serviceWorker` + `backgroundFetch` ;
  - construction d'un `FormData` multipart (`audio_file`, champs,
    `idempotence_key`) et d'un `Request` POST avec `Authorization` ;
  - démarrage de `backgroundFetch.fetch(idempotenceKey, request)` ;
  - progression via `uploaded` / `uploadTotal` ;
  - récupération de la réponse stockée par le service worker ;
  - repli sur l'envoi Dio si l'API est absente (Safari iOS) ou échoue.
- `web/sw.js` :
  - handler `backgroundfetchsuccess` : lit la réponse et la stocke dans le
    cache `muhtasari-upload-results` ;
  - handler `backgroundfetchfail` : stocke un marqueur d'échec ;
  - le cache de résultats n'est plus purgé par l'activation du SW.
- `lib/services/api_service.dart`, `record_audio_screen.dart`, `main.dart` :
  import conditionnel `background_upload_web.dart` sur Web.
- `audio_sessions_screen.dart` : ne marque plus un brouillon « interrompu »
  tant que le transfert Background Fetch/natif est encore `running` ;
  rafraîchissement local pendant un transfert actif.
- La clé d'idempotence existante sert d'identifiant de Background Fetch et de
  clé serveur : une reprise ne crée pas de doublon.
- Aucun fichier local n'est supprimé avant la réponse serveur.

## 3. Proposition pour iOS (à valider)

La PWA seule ne peut pas garantir un transfert après fermeture de l'onglet
sur Safari iOS. Deux architectures sont possibles :

1. **Coque native légère** autour de la PWA (Capacitor/WebView) avec un pont
   d'upload natif `URLSession` (iOS) / `WorkManager` (Android) : la PWA garde
   son interface, mais les envois passent par le natif lorsque l'application
   est fermée.
2. **Application native dédiée pour l'upload** (le reste en PWA) : plus
   coûteux en maintenance.

Aucune de ces architectures n'est implémentée : elle nécessite une décision
d'architecture et une validation explicite.

## 4. Tests réellement exécutés

- `flutter analyze` sur les fichiers modifiés : **aucune erreur**
  (avertissements préexistants).
- `flutter test` timeline audio : **8/8 OK** ; régression IAP : **19/19 OK**.
- `flutter build web --release --base-href=/` : **build réussi**.
- **Test réel Background Fetch dans Chrome** (headless, same-origin) :
  - `isBackgroundFetchSupported()` → `true` ;
  - le POST multipart a bien atteint le serveur de test
    (`POST /diag-upload 315` octets) ;
  - la réponse JSON a été récupérée par le service worker puis par la page :
    `BACKGROUND_FETCH supported=true result=map`.
- Le repli Dio est utilisé si `backgroundFetch` est absent ou si la requête
  échoue.

## 5. Non testé (appareils réels)

- Chrome Android réel : navigation, arrière-plan, écran verrouillé, retour,
  fermeture de l'onglet pendant Background Fetch.
- Safari iOS : transfert après fermeture (impossible avec Background Fetch),
  comportement du repli.
- Reprise après redémarrage du navigateur et expiration du jeton.
- Notifications de progression système.

Ces scénarios ne sont pas déclarés validés. Le test headless prouve
l'intégration API et le stockage de la réponse, pas le comportement du système
mobile.

## 6. Jeton d'upload court (backend + Flutter)

### Flux

1. L'application authentifiée demande `POST /api/courses/sessions/upload-token/`
   avec sa clé d'idempotence (JWT uniquement).
2. Le backend vérifie `IsAuthenticated` + `CanCreateSummary`, génère un jeton
   opaque (`secrets.token_urlsafe`), n'en stocke que l'empreinte SHA-256, avec
   une expiration de **6 h** (réglable par `UPLOAD_TOKEN_LIFETIME_HOURS`).
3. Le moteur natif (WorkManager/URLSession) ou Background Fetch reçoit
   uniquement `X-Upload-Token` dans ses en-têtes — jamais le JWT principal.
4. `UploadTokenAuthentication` authentifie la requête ; la vue d'upload exige
   que la clé d'idempotence de la requête soit **exactement** celle du jeton.
5. Le jeton est unique par `(utilisateur, clé d'idempotence)` ; une nouvelle
   demande pour la même clé remplace l'ancien jeton. Il ne peut pas servir à
   une autre transaction ni authentifier un autre compte.
6. `used_at` et `session` sont renseignés dès que le serveur a créé/retrouvé
   la session (audit). Les reprises idempotentes du même transfert restent
   autorisées ; une clé liée à une autre session est refusée (403).
7. Le repli Dio continue d'utiliser le JWT en mémoire, jamais dans les
   métadonnées persistantes du plugin.

### Fichiers ajoutés/modifiés

Django :
```
backend/courses/models.py                     (UploadToken)
backend/courses/upload_token.py               (génération, auth, vérification)
backend/courses/views.py                      (endpoint + contrôle upload)
backend/courses/urls.py                       (route upload-token)
backend/courses/migrations/0032_uploadtoken_and_more.py
backend/courses/tests_upload_token.py         (8 tests)
```

Flutter :
```
lib/services/api_service.dart                 (createUploadToken + headers)
lib/services/background_upload_stub.dart      (disponibilité)
lib/services/background_upload_io.dart        (disponibilité)
lib/services/background_upload_web.dart       (disponibilité)
```

Aucun changement du stockage audio, du traitement Celery, des règles métier,
des paiements ou des notifications.

### Migration et retour arrière

- Migration : `courses 0032_uploadtoken_and_more`.
- Application : `python manage.py migrate courses`.
- Retour arrière : `python manage.py migrate courses 0031_qcm_quota_pack`
  (supprime la table `UploadToken`). Les anciennes applications continuent avec
  JWT ; les nouvelles, si l'endpoint est absent, retombent sur Dio. Aucune
  donnée audio, session ou résumé n'est touchée.

### Ordre de déploiement

1. Backend (migration + endpoint) en premier : les anciennes applications
   restent compatibles via JWT.
2. Applications Android/iOS et PWA ensuite : si l'endpoint manque, elles
   utilisent Dio, sans exposer le JWT au moteur natif.

### Tests backend réellement exécutés

`manage.py test courses.tests_upload_token courses.tests.AudioSessionsNoNPlusOneTest`
→ **12 tests OK** : émission authentifiée, refus étudiant, empreinte SHA-256,
expiration, clé d'idempotence différente refusée, upload avec jeton, reprise
idempotente sans doublon, JWT toujours accepté, auth par jeton.

### Résultats distincts

- **Backend** : 12 tests OK, `manage.py check` OK, migration générée.
- **PWA** : Background Fetch testé en Chrome headless (POST reçu, réponse
  récupérée). Le chemin avec `X-Upload-Token` est compilé mais l'échange
  complet avec le backend n'a pas été exécuté sur appareil.
- **Android/iOS** : le code utilise le jeton court dans les en-têtes du moteur
  natif ; aucun test sur appareil réel (écran verrouillé, arrière-plan,
  fermeture). Non déclaré validé.

## 7. Limites

- Background Fetch n'est pas universel : Safari iOS ne le fournit pas.
- Le navigateur peut annuler un Background Fetch (batterie, réseau, quota) ;
  le brouillon reste et la reprise est proposée.
- Le jeton d'upload expire après 6 h ; un transfert qui dépasserait cette
  durée serait refusé. Le brouillon est conservé et une nouvelle tentative
  obtient un nouveau jeton.
- Aucune garantie après fermeture de l'application sur iOS sans application
  native.
- Les transferts natifs Android/iOS restent inchangés et déjà opérationnels.
- Aucun déploiement effectué.

## 8. Fichiers PWA/natifs de la première partie

Ajouté :
```
lib/services/background_upload_web.dart
```
Modifiés :
```
web/sw.js
lib/services/api_service.dart
lib/features/upload/screens/record_audio_screen.dart
lib/features/upload/screens/audio_sessions_screen.dart
lib/main.dart
```


## 9. Renouvellement de jeton et reprise des tâches natives (complément)

- `AudioDraft.nativeTaskId` mémorise la tâche native courante (WorkManager,
  URLSession ou Background Fetch). La clé d'idempotence serveur reste
  `idempotence_key` et ne change jamais lors d'un renouvellement.
- Chaque tentative native reçoit un identifiant de tâche **unique**. L'ancienne
  tâche est annulée/effacée avant la nouvelle, pour ne pas réutiliser ses
  anciens en-têtes HTTP.
- Si le moteur renvoie une erreur de jeton (expiration, 401, authentification)
  ou ne renvoie aucune réponse, une seule nouvelle tentative est faite :
  nouveau jeton court, nouvelle tâche native, **même clé d'idempotence**. Une
  erreur métier ou une clé incohérente n'est pas rejouée.
- `annulerTacheArrierePlan()` est implémenté sur Android/iOS
  (`cancelTaskWithId` + suppression du record) et Web (`BackgroundFetch.abort`).
- Le brouillon, le fichier audio, les métadonnées, `idempotenceKey`,
  `nativeTaskId` et l'état d'envoi sont conservés en cas d'échec.
- À la réouverture après arrêt forcé, la réconciliation vérifie d'abord le
  serveur (clé d'idempotence) puis l'état de `nativeTaskId` ; un transfert
  encore actif n'est pas marqué interrompu, un transfert réellement échoué
  propose une reprise. Aucun doublon : le serveur retrouve la session de la
  même clé.
- Safari iOS reste en repli classique ; aucune garantie de transfert après
  suspension/fermeture n'est affichée.
- Nouveau test Flutter `test/upload_token_error_test.dart` : classification
  expiration/jeton vs erreur métier.
- Backend : test supplémentaire de renouvellement (l'ancien jeton devient
  invalide, le nouveau est accepté).

### Résultats complémentaires

- Backend : **9/9 tests** `courses.tests_upload_token`.
- Flutter : **29/29 tests** (classifier, timeline, régression IAP) ; build Web
  réussi.
- Aucune nouvelle migration (toujours `0032_uploadtoken_and_more`).
- Tests sur appareils réels **non exécutés** : expiration réelle pendant un
  transfert, renouvellement et reprise native, verrouillage d'écran, arrêt
  forcé, Safari iOS PWA. Ces scénarios restent à valider sur Android et iOS.
