# Tâche 73 — Audit des notifications Push Web / PWA Muhtasari+

Date : 2026-11-11
Périmètre : PWA `https://resumecours.gestionhospitaliare.site/`, projet Firebase
`resumeplus-2d47f`, backend Django. **Aucun fichier de l'application n'a été
modifié** : ce rapport précède la phase de correction.

## 1. Fichiers et composants examinés

### Flutter Web / PWA

```
web/index.html
web/firebase-config.js            (local + version servie en production)
web/firebase-messaging-sw.js
web/sw.js
web/flutter_bootstrap.js
build/web/version.json
build/web/main.dart.js            (marqueurs FCM)
lib/main.dart
lib/services/fcm_service.dart
lib/services/notification_service.dart
lib/services/fcm_web_settings_web.dart
lib/services/fcm_web_settings_stub.dart
lib/features/splash/screens/splash_screen.dart
lib/features/auth/screens/otp_verification_screen.dart
lib/features/auth/providers/auth_provider.dart
lib/features/notifications/screens/notifications_screen.dart
lib/features/settings/screens/settings_screen.dart
tool/generate_firebase_config.dart
DEPLOIEMENT_PWA.md
pubspec.yaml / pubspec.lock
```

### Backend Django

```
backend/notifications/models.py       (UserDevice, DEVICE_TYPES)
backend/notifications/views.py        (devices/register, unregister)
backend/notifications/tasks.py        (Firebase Admin, envoi FCM)
backend/notifications/urls.py
backend/notifications/serializers.py
```

### Serveur (lecture seule)

- vhost Apache du site et répertoire `pwa/` ;
- `pwa/version.json`, `pwa/firebase-config.js`, dates des fichiers ;
- base PostgreSQL : `UserDevice` par type, état des tokens ;
- Celery / journal Django : recherche des traces `[FCM]` ;
- configuration Firebase Admin (présence du fichier de credentials, sans
  afficher son contenu).

## 2. Problème n° 1 — aucune demande d'autorisation

### Cause exacte

Sur Web, `FcmService.initialize()` appelle `_initializeWeb()`
(`lib/services/fcm_service.dart:122`). Cette méthode initialise Firebase et
écoute les messages, mais **ne demande jamais la permission** ; le commentaire
du code l'assume explicitement (`:139-142`) : la demande est reportée à
l'enregistrement du jeton.

La permission n'est demandée que dans `registerCurrentUserToken()`
(`:179-210`, appel de `_requestPermissions()` à `:182`). Or les deux seuls
appels de cette méthode après connexion sont enfermés dans `if (!kIsWeb)` :

| Fichier | Ligne | Effet sur Web |
|---|---|---|
| `lib/features/auth/screens/otp_verification_screen.dart` | 181 | aucun enregistrement après OTP |
| `lib/features/splash/screens/splash_screen.dart` | 98 | aucun ré-enregistrement à l'auto-login |
| `lib/features/auth/providers/auth_provider.dart` | 174 | `deleteToken()` jamais appelé au logout |

Conséquence : sur la PWA, aucun chemin de code n'appelle
`Notification.requestPermission()`. La demande ne peut donc pas s'afficher,
quelles que soient les clés Firebase.

### Preuve secondaire : la configuration servie désactive de toute façon le push

La production sert encore un `firebase-config.js` **placeholder** :

```js
apiKey:  'REMPLACER_API_KEY_WEB'
appId:   'REMPLACER_APP_ID_WEB'
MUHTASARI_VAPID_KEY = 'REMPLACER_CLE_VAPID'
```

`FirebaseWebSettings.read()` renvoie alors `configured = false`,
`_initializeWeb()` s'arrête (`:124-128`) et `_webVapidKey` reste `null`. Même
si `registerCurrentUserToken()` était appelé sur Web, la branche
`kIsWeb && _webVapidKey != null` serait fausse, aucune permission ne serait
demandée et `_getToken()` renverrait `null`.

## 3. Problème n° 2 — les Push ne sont pas reçus

### Chaîne réelle, couche par couche

| Couche | État constaté | Preuve |
|---|---|---|
| API Notification du navigateur | disponible | Chrome headless : `Notification` présent, permission `granted` après octroi CDP |
| Service worker PWA `sw.js` | s'enregistre au scope `/` après l'événement `load` | test navigateur : registration `scope=https://…/`, script `sw.js` |
| Service worker Firebase | s'enregistre au scope `/firebase-cloud-messaging-push-scope` dès que `getToken()` est tenté | test navigateur : registration active, script `firebase-messaging-sw.js` |
| Configuration Web servie | **placeholder `REMPLACER_*`** | fichier live ; test navigateur : `apiKeyPlaceholder=true`, `appIdPlaceholder=true`, `vapidPlaceholder=true`, VAPID longueur 19 |
| Génération du jeton FCM (production) | **échoue** | `PushManager.subscribe` → `code 15`, « The provided applicationServerKey is not valid. » |
| Génération du jeton FCM (config réelle, build local) | **réussit** | jeton de 142 caractères après activation du service worker Firebase |
| Enregistrement du jeton en Django | **jamais effectué** | base : **0 token `web`** (8 `ios`, 6 `android`, 9 actifs) |
| Firebase Admin côté serveur | opérationnel | `_get_fcm_app()` → OK ; Celery 11/11 10:53 : `envoyés: 9, échoués: 0` |
| Envoi aux tokens natifs | opérationnel | même log Celery ; dernier device iOS actif le 11/11 09:31 |

### Cause exacte

1. Le jeton Web ne peut pas être généré en production parce que la PWA servie
   contient la configuration placeholder : la clé VAPID est invalide.
   Le test navigateur le prouve (`code 15`).
2. Aucun jeton Web n'est demandé ni enregistré, car le code Web n'appelle pas
   `registerCurrentUserToken()` (voir § 2).
3. Le backend n'est pas en cause : il accepte `device_type='web'`, le modèle
   `UserDevice` possède le choix `web`, Firebase Admin s'initialise et les
   envois vers les tokens actifs réussissent.

Le backend ne peut donc envoyer vers aucun token Web : il n'en a jamais reçu.

### Causes aggravantes constatées

- **Déploiement PWA obsolète** : les fichiers de
  `/home/jey/…/pwa/` datent du **2026-11-06 20:45** et `version.json` indique
  `1.1.21+68`, alors que le code local est en `1.1.23+71`. La génération de
  `web/firebase-config.js` (réelle) date du 7 novembre, après ce déploiement.
- **Course d'activation du service worker** : sur un profil navigateur neuf,
  le premier `getToken()` échoue avec `code 20` (« no active Service Worker »),
  puis réussit au second essai après activation. Ce cas peut se produire sur
  une première visite si l'enregistrement est déclenché très tôt.
- **Cache PWA** : `web/sw.js` traite `firebase-config.js` en
  stale-while-revalidate (`CACHE_VERSION = muhtasari-pwa-v1`). Après un
  redéploiement, un visiteur déjà passé peut donc charger l'ancien fichier
  placeholder une fois avant de recevoir le nouveau.
- **iOS Safari** : les notifications Web ne sont disponibles qu'à partir
  d'iOS 16.4 et **uniquement pour une PWA installée sur l'écran d'accueil**,
  avec une permission demandée depuis une action utilisateur. Ce n'est pas un
  défaut du code, mais une contrainte à afficher dans l'interface.
- **Procédure de déploiement** : `DEPLOIEMENT_PWA.md` ne mentionne pas
  `dart run tool/generate_firebase_config.dart`. Sur une machine ou une CI
  sans `.env.pwa`, le build produirait un `firebase-config.js` absent ou
  placeholder, et le push Web serait silencieusement désactivé.
- **Foreground Web** : `FirebaseMessaging.onMessage` met à jour le badge mais
  n'affiche aucune notification navigateur quand l'application est ouverte.
  C'est un choix à confirmer, pas la cause de l'échec actuel.

## 4. Tests réellement exécutés

| # | Test | Résultat | Détail |
|---|---|---|---|
| 1 | Le navigateur détecte-t-il les notifications ? | **OUI** | Chrome headless ; API `Notification` et `PushManager` disponibles ; permission octroyée via CDP |
| 2 | Le service worker Firebase est-il enregistré ? | **OUI, à la demande de jeton** | scope `/firebase-cloud-messaging-push-scope`, état `activated` |
| 3 | Le navigateur peut-il demander l'autorisation ? | **API oui, application non** | aucun appel `requestPermission` côté app Web ; preuve de code § 2 |
| 4 | Un token FCM Web peut-il être généré ? | **OUI avec la config réelle ; NON en production** | local : jeton 142 caractères ; production : `code 15` VAPID invalide |
| 5 | Le token peut-il être enregistré dans Django ? | **NON TESTÉ** | nécessite une session authentifiée réelle ; 0 token `web` en base |
| 6 | Le backend peut-il envoyer à un token Web ? | **NON TESTÉ** | Firebase Admin OK et envoi natif 9/9 ; aucun token Web réel à cibler |
| 7 | Notification reçue application ouverte ? | **NON TESTÉ** | nécessite la chaîne 3-5 corrigée et un navigateur réel |
| 8 | Notification reçue en arrière-plan ? | **NON TESTÉ** | idem |

Aucun résultat positif n'est simulé. Les tests 1, 2 et 4 ont été exécutés
dans Chrome headless sur la production et sur un build local avec la vraie
configuration. Les tests 5 à 8 exigent une connexion réelle et une
interaction humaine ; ils sont décrits en § 6.

## 5. Corrections nécessaires, fichier par fichier

### A. Configuration et déploiement

1. **`web/firebase-config.js`** (généré, ignoré par Git) :
   exécuter `dart run tool/generate_firebase_config.dart` avec `.env.pwa`
   avant le build. Le fichier local actuel contient déjà les vraies valeurs
   (test de jeton réussi) ; il ne doit jamais être commité.
2. **`DEPLOIEMENT_PWA.md`** : ajouter l'étape de génération, un contrôle
   « aucune occurrence de `REMPLACER` » et la vérification que le fichier est
   bien copié dans `pwa/`. Mettre à jour `version.json` (aujourd'hui
   `1.1.21+68`).
3. **`web/sw.js`** : traiter `firebase-config.js` en network-first (ou
   incrémenter `CACHE_VERSION` à chaque déploiement) pour éviter de servir le
   placeholder depuis le cache après mise à jour.

### B. Demande d'autorisation et enregistrement du jeton

4. **`lib/services/fcm_service.dart`** :
   - exposer l'état Web (`supported`, `permission`, `hasToken`) et une
     méthode publique `requestWebPushPermissionAndRegister()` ;
   - ne jamais demander la permission implicitement sur Web ; la demande doit
     partir d'une action utilisateur ;
   - enregistrer explicitement `/firebase-messaging-sw.js` et attendre son
     activation (`navigator.serviceWorker.ready`) avant `getToken()` ; en cas
     de `code 20`, réessayer une fois ;
   - conserver `deviceType: 'web'` à l'enregistrement backend ;
   - `deleteToken()` fonctionne déjà sur Web : l'appeler aussi au logout.
5. **`lib/features/splash/screens/splash_screen.dart`** : sur Web, appeler un
   `registerWebTokenIfAlreadyGranted()` (sans prompt) hors du `if (!kIsWeb)`,
   pour rafraîchir le jeton d'un utilisateur qui a déjà accepté.
6. **`lib/features/auth/screens/otp_verification_screen.dart`** : sur Web, ne
   pas déclencher de prompt silencieux après l'OTP ; rafraîchir le jeton
   seulement si la permission est déjà accordée.
7. **`lib/features/auth/providers/auth_provider.dart`** : autoriser
   `FcmService().deleteToken()` sur Web au logout (aujourd'hui bloqué par
   `if (!kIsWeb)`).
8. **Interface** : ajouter un bouton « Activer les notifications » sur Web,
   dans `lib/features/settings/screens/settings_screen.dart` (et/ou en bandeau
   dans `notifications_screen.dart`), avec les états :
   non supporté / refusé / accordé / en attente. Sur iOS Safari, afficher
   l'obligation d'installer la PWA sur l'écran d'accueil (iOS 16.4+).

### C. Service worker de messagerie

9. **`web/firebase-messaging-sw.js`** : aucune correction bloquante. Le
   fichier est correct et identique en production ; il échoue uniquement
   parce que `firebase-config.js` contient `REMPLACER_CLE_VAPID`. Optionnel :
   lire aussi `payload.webpush.notification` en repli.

### D. Backend

10. **Aucun changement backend nécessaire.** `/api/notifications/devices/register/`
    accepte déjà `device_type='web'` et le modèle possède le choix. Aucune
    migration. Optionnel : valider `device_type` contre `DEVICE_TYPES` et
    journaliser explicitement les enregistrements Web.

## 6. Tests de confirmation après correction

1. Générer la configuration, construire
   `flutter build web --release --base-href=/`, vérifier dans `build/web` :
   aucune chaîne `REMPLACER`, VAPID de longueur 87.
2. Déployer dans `/home/jey/…/pwa/` (sauvegarde préalable), recharger deux
   fois (cache/service worker).
3. Sur la production, dans la console du navigateur :
   `Notification.permission`, puis
   `navigator.serviceWorker.getRegistrations()` doit contenir
   `/firebase-cloud-messaging-push-scope` après l'action d'activation.
4. Cliquer « Activer les notifications » : la demande du navigateur doit
   s'afficher, puis `POST /api/notifications/devices/register/` doit répondre
   200/201 et créer un `UserDevice.device_type='web'`.
5. Envoyer une notification de test depuis l'administration : la vérifier
   application ouverte (foreground) puis fermée/arrière-plan.
6. Sur iPhone : installer la PWA sur l'écran d'accueil, ouvrir depuis l'icône,
   activer les notifications, refaire les tests 4-5.
7. Non-régression : push Android/iOS, logout (désactivation du token Web),
   absence de double enregistrement, aucun changement FlexPay/abonnement.

## 7. Contraintes respectées

- Aucun fichier applicatif modifié, aucune correction appliquée.
- Aucun changement Android natif, FlexPay, abonnement ou paiement.
- Aucune clé Firebase supprimée ni affichée.
- Aucune donnée utilisateur modifiée, aucune migration, aucun redémarrage
  Apache, aucune modification de configuration Apache.
- Tests serveur en lecture seule ; les seules écritures locales sont les
  fichiers d'audit `.audit_pwa/` (scripts et copies des fichiers servis).

## 8. Limites de l'audit

- Pas d'accès à la console Firebase : la validité de la clé VAPID et de la
  clé API a été prouvée indirectement par la génération réelle d'un jeton avec
  la configuration locale (même projet `resumeplus-2d47f`), pas par la console.
- Les tokens de test ont été générés sur `http://127.0.0.1:8765`, pas sur le
  domaine de production. Ils ne sont pas enregistrés dans Django.
- Les tests 5 à 8 nécessitent une connexion réelle et une interaction
  utilisateur ; ils ne peuvent pas être automatisés sans créer un compte de
  test et manipuler des données utilisateur, ce que la mission interdit.

## 9. Corrections appliquées (2026-11-11)

Les corrections ciblées ont été appliquées après validation du diagnostic.
Aucun fichier backend, Android, FlexPay, abonnement ou paiement n'a été touché.

### Fichiers modifiés

| Fichier | Correction |
|---|---|
| `lib/services/fcm_service.dart` | Méthodes Web explicites : `registerWebTokenIfAlreadyGranted()` (sans prompt), `requestWebPushPermissionAndRegister()` (depuis un tap), `webNotificationStatus()`, `isWebPushConfigured`. `registerCurrentUserToken()` ne demande plus jamais la permission sur Web par défaut. Enregistrement du jeton factorisé. `onTokenRefresh` Web protégé. |
| `lib/features/splash/screens/splash_screen.dart` | Sur Web (session restaurée), rafraîchit le jeton uniquement si la permission est déjà accordée. Aucun prompt au démarrage. |
| `lib/features/auth/screens/otp_verification_screen.dart` | Sur Web, enregistre le jeton après OTP seulement si la permission est déjà accordée. Aucun prompt silencieux. |
| `lib/features/auth/providers/auth_provider.dart` | `deleteToken()` est appelé au logout sur Web comme sur mobile ; le badge reste natif. |
| `lib/features/settings/widgets/web_push_activation_tile.dart` | **Nouveau** : bouton « Activer les notifications », états accordé/refusé/non demandé, consigne iOS (installation sur l'écran d'accueil). Seul point de déclenchement du prompt. |
| `lib/features/settings/screens/settings_screen.dart` | Section « Notifications » (Web uniquement) contenant ce bouton. |
| `web/sw.js` | `CACHE_VERSION = muhtasari-pwa-v2` ; `firebase-config.js` passe en network-first pour ne pas resservir un ancien placeholder. |
| `DEPLOIEMENT_PWA.md` | Génération obligatoire de `web/firebase-config.js`, contrôle « aucune occurrence de REMPLACER », vérification de `version.json`, note sur le cache. |

### Build et tests

- `dart run tool/generate_firebase_config.dart` → configuration régénérée,
  **0 occurrence de `REMPLACER`**.
- `flutter build web --release --base-href=/` → **build réussi**.
- `build/web/version.json` → `1.1.23+71`.
- `build/web/sw.js` → `muhtasari-pwa-v2`, `firebase-config.js` en network-first.
- `build/web/main.dart.js` contient le libellé « Activer les notifications ».
- Tests Flutter existants : **19/19 OK**.
- `flutter analyze` sur les fichiers modifiés : **aucune erreur** (seuls des
  avertissements préexistants `avoid_print`/`withOpacity`).
- Test navigateur réel sur le nouveau bundle local (Chrome headless) :
  `getToken()` **réussit au premier essai**, jeton FCM de **142 caractères**,
  configuration réelle (API key et VAPID non placeholder, VAPID longueur 87).

### Non encore vérifié

- Déploiement du bundle sur la production : **non effectué** (le build est prêt
  dans `build/web/`).
- Enregistrement réel du token Web dans Django après connexion authentifiée.
- Envoi backend vers le token Web et réception en avant-plan/arrière-plan.
- Comportement sur iPhone Safari (PWA installée sur l'écran d'accueil).
- Ces points nécessitent une connexion réelle et une interaction humaine.

### 12/11 — après le test sur téléphone

Le test sur téléphone ne pouvait pas déclencher la nouvelle demande : la
production sert toujours l'ancien bundle. Vérifications live :

- `version.json` = `1.1.21+68` ;
- `firebase-config.js` contient **4 occurrences de `REMPLACER`** ;
- `sw.js` = `muhtasari-pwa-v1` ;
- `main.dart.js` ne contient pas « Activer les notifications ».

Deux renforcements ont été ajoutés avant redéploiement :

1. **Prompt dans le geste utilisateur** : `fcm_web_permission_web.dart` appelle
   directement `Notification.requestPermission()` au début du tap, **avant
   tout await réseau**. Safari iOS peut perdre le geste utilisateur à travers
   le canal asynchrone de Firebase Messaging ; ce chemin direct évite ce cas.
2. **Second essai différé** : si `getToken()` échoue parce que le service
   worker Firebase n'est pas encore activé (« no active service worker »), un
   nouvel essai est fait après 2 secondes, en plus du retry immédiat du plugin.

Le bouton se trouve dans **Paramètres → Notifications → « Activer les
notifications »**. Sur iPhone, il faut d'abord installer la PWA sur l'écran
d'accueil (iOS 16.4+) et l'ouvrir depuis cette icône ; Safari dans un onglet ne
prend pas en charge le push. Sur Android, ouvrir le site dans Chrome (pas dans
un navigateur intégré à une application).

Le bundle a été reconstruit (`1.1.23+71`, 0 placeholder, `sw.js` v2) mais **n'a
pas été déployé**.

### Déploiement PWA effectué (2026-11-12)

Le bundle `1.1.23+71` a été déployé directement sur le VPS, sans passer par
GitHub :

- sauvegarde de l'ancienne PWA : `pwa.backup.20261112_132429` ;
- nouveau bundle dans `/home/jey/resumecours.gestionhospitaliare.site/pwa/` ;
- `firebase-config.js` : **0 occurrence de `REMPLACER`**, API key et VAPID
  réels (VAPID 87 caractères) ;
- `version.json` : `1.1.23+71` ;
- `sw.js` : `muhtasari-pwa-v2` ;
- `main.dart.js` : taille et SHA-256 identiques au build local ;
- test navigateur contre la production : **jeton FCM de 142 caractères généré**
  après activation du service worker Firebase.

Aucun redémarrage Apache, aucune modification de vhost, aucun fichier backend,
aucune migration, aucun commit/push GitHub.

`.env.pwa` n'a **pas** été déployé : c'est un fichier de build local
(gitignoré). Le runtime de la PWA lit uniquement `firebase-config.js`, généré
à partir de ce fichier et désormais déployé avec les vraies valeurs.

Après déploiement, les clients ayant déjà ouvert la PWA peuvent conserver
l'ancien service worker : fermer puis rouvrir l'application deux fois (ou
réinstaller l'icône) pour activer `muhtasari-pwa-v2` et recharger
`firebase-config.js`.
