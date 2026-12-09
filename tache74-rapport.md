# Tâche 74 — Diagnostic Push Web temporaire

Date : 2026-11-12

## 1. Objectif

Instrumenter temporairement la PWA pour obtenir un token FCM Web réel sur
iPhone, avec un rapport détaillé des étapes et des erreurs exactes, sans
toucher au backend, à Android, à FlexPay ni aux abonnements.

## 2. Fichiers ajoutés

```
lib/features/push_diagnostic/push_diagnostic_result.dart
lib/features/push_diagnostic/push_diagnostic_stub.dart
lib/features/push_diagnostic/push_diagnostic_web.dart
lib/features/push_diagnostic/push_diagnostic_screen.dart
lib/features/push_diagnostic/push_diagnostic_button.dart
```

## 3. Fichier modifié

`lib/features/app/screens/main_navigation_screen.dart` :

```dart
floatingActionButton: kIsWeb ? const PushDiagnosticFab() : null,
```

Un seul bouton temporaire, Web/PWA uniquement. Aucun chemin Android modifié.

## 4. Diagnostic exécuté au clic

1. `Notification.permission` ; si `default`, appel direct de
   `Notification.requestPermission()` **dans le geste utilisateur**, avant
   tout await réseau.
2. Contexte : URL, `isSecureContext`, mode d'affichage (`standalone` ou
   `browser`), `navigator.standalone`, user-agent.
3. Disponibilité de `Notification`, `navigator.serviceWorker`, `PushManager`.
4. Liste des service workers : scope, script, état — avant et après la
   tentative de token.
5. Configuration Firebase servie : présence de l'API key, de l'appId et de la
   clé VAPID (longueurs et détection `REMPLACER`, sans afficher les clés).
6. Initialisation Firebase (`Firebase.apps`, projet).
7. Génération du token FCM avec la clé VAPID, second essai après 2 s si le
   service worker n'est pas encore activé.
8. Affichage du rapport complet, du token FCM en clair (sélectionnable) et des
   erreurs exactes. Boutons « Copier le token » et « Copier le rapport ».

Le diagnostic **n'enregistre pas** le token dans Django et ne modifie aucune
donnée.

## 5. Déploiement

- Build Web `1.1.23+71`, `firebase-config.js` sans `REMPLACER`,
  `sw.js` v2, `main.dart.js` 5 286 428 octets.
- Déployé directement sur le VPS, sans GitHub :
  `/home/jey/resumecours.gestionhospitaliare.site/pwa/`.
- Sauvegarde précédente : `pwa.backup.20261112_193113`.
- Vérifications live : `version.json` 1.1.23+71, 0 `REMPLACER`,
  `main.dart.js` de la bonne taille, `firebase-messaging-sw.js` 200.
- Aucun redémarrage Apache, aucune modification de vhost, aucun fichier
  backend, aucune migration.

## 6. Utilisation sur iPhone

1. Fermer complètement la PWA puis la rouvrir (le `main.dart.js` est en
   network-first ; l'ancien cache doit être remplacé).
2. Se connecter.
3. Appuyer sur le bouton flottant **« Tester les notifications »**.
4. Accepter la demande iOS si elle apparaît.
5. Lire le rapport. Si un token est affiché, le copier et l'utiliser dans
   Firebase Console pour l'envoi de test.
6. Si une étape échoue, le rapport contient le message exact
   (`FirebaseException`, `getToken`, service worker, permission).

## 7. Diagnostic iOS 18.5 et correction (12/11)

Le rapport iOS confirme :

- permission `granted`, standalone, API navigateur disponibles ;
- `window.firebase_core` **absent** avant l'initialisation ;
- `trustedTypes` absent (Safari), `document.head` présent ;
- après l'échec : `window.firebase_core`, `window.firebase_messaging` et
  `ff_trigger_firebase_core` **tous absents** ;
- stack minifiée : `gadX` (`main.dart.js:64570`, code
  `firebase_core.getApps()`) puis `bqr` (`Firebase.apps`).

### Cause exacte

`Firebase.apps` était interrogé **avant** `Firebase.initializeApp`. Sur Safari
iOS, le global `firebase_core` n'est pas encore chargé : le getter `apps` du
plugin `firebase_core_web` accède à `firebase_core.getApps()` sur un objet
absent et lève « Null check operator used on a null value ». Comme l'échec
survient avant `initializeApp`, le SDK n'est jamais chargé, `ff_trigger_*`
n'existe pas et le token ne peut pas être généré.

### Correction appliquée

- `lib/services/fcm_service.dart` : plus de `Firebase.apps.isEmpty` avant
  l'initialisation ; appel direct de `Firebase.initializeApp(options:)`, avec
  tolérance de `duplicate-app`.
- `lib/features/push_diagnostic/push_diagnostic_web.dart` : même correction,
  puis `Firebase.apps` n'est lu qu'après l'initialisation.
- Aucun service worker remplacé, aucune clé modifiée, aucun Android/FlexPay/
  backend touché.

### Vérification locale

Le bundle de reproduction (même chemin SDK) donne après correction :
`INIT_OK apps=1`, `project=resumeplus-2d47f`, **token 142 caractères**.

### Déploiement

Build `1.1.23+71` déployé directement sur le VPS ; sauvegarde
`pwa.backup.20261112_232119`. Vérifications live : 0 `REMPLACER`,
`main.dart.js` de la bonne taille.

### Scopes des service workers

- `sw.js` : scope `/` (cache PWA) ;
- `firebase-messaging-sw.js` : scope `/firebase-cloud-messaging-push-scope`,
  enregistré par le SDK lors de `getToken()`.

Les deux scopes sont distincts et compatibles ; aucun remplacement n'est
nécessaire.


## 8. Points d'attention

- Le token FCM est une donnée sensible : ne pas le partager au-delà du test
  Firebase Console.
- Si le bouton « Tester les notifications » n'apparaît pas, la PWA exécute
  encore l'ancien bundle en cache : fermer/rouvrir l'application, ou
  désinstaller/réinstaller l'icône.
- Sur iPhone, le diagnostic doit indiquer `display=standalone` ; dans un
  onglet Safari, le Web Push n'est pas disponible et le rapport le signalera.
- Cette instrumentation est temporaire : elle sera retirée après le test.

## 9. Activation réelle du Push Web (13/11)

### Flux implémenté

- À la première arrivée sur l'écran principal (après connexion), une
  invitation unique « Activer les notifications ? » est affichée.
- Le bouton « Activer » déclenche `Notification.requestPermission()` **dans
  le geste utilisateur**, puis l'initialisation Firebase et l'enregistrement
  du token Web.
- « Plus tard » n'affiche plus l'invitation ; l'écran
  Paramètres → Notifications reste disponible.
- Si la permission est déjà accordée : enregistrement silencieux du token,
  sans prompt. Si elle est refusée : aucun blocage, aucune relance.
- Le token est enregistré via la logique existante
  `/api/notifications/devices/register/` avec `device_type='web'`.
- Renouvellement : `onTokenRefresh` réenregistre le nouveau token.
- Déconnexion : `deleteToken()` désactive le token côté backend et le
  supprime localement ; le changement de compte est géré par
  `update_or_create` côté Django.
- Premier plan : bannière dans l'application (`SnackbarService`) avec le
  titre et le corps de la notification.
- Arrière-plan : `firebase-messaging-sw.js` affiche la notification système
  au scope `/firebase-cloud-messaging-push-scope`.
- `sw.js` reste au scope `/` pour le cache PWA. Les deux scopes sont
  distincts et compatibles.

### Fichiers

- `lib/features/notifications/widgets/web_push_permission_prompt.dart`
  (nouveau) ;
- `lib/features/app/screens/main_navigation_screen.dart` (invitation,
  suppression du bouton de diagnostic) ;
- `lib/services/fcm_service.dart` (bannière au premier plan Web).

Les fichiers du diagnostic restent sur disque (suppression refusée) mais ne
sont plus référencés : ils sont absents du bundle compilé.

### Tests réellement effectués

- `flutter analyze` sur les fichiers modifiés : aucune erreur.
- `flutter test test/apple_iap_pending_summary_test.dart` : 19/19 OK.
- `flutter build web --release --base-href=/` : **build réussi**.
- Bundle : « Activer les notifications ? » présent ; « Tester les
  notifications » et « Diagnostic Push Web » **absents** ; 0 `REMPLACER`.
- Non testés localement (nécessitent un iPhone/PWA réelle et une session) :
  première ouverture avec permission default, acceptation, réception
  avant/arrière-plan, changement de compte. Aucun déploiement effectué :
  validation demandée avant.

### Déploiement final (13/11)

- Build `1.1.23+71` déployé directement sur le VPS, sans GitHub.
- Sauvegarde : `pwa.backup.20261113_073558`.
- Live : `version.json` 1.1.23+71, 0 `REMPLACER`, `main.dart.js` de la bonne
  taille, `sw.js` v2.
- Aucun redémarrage Apache, aucune modification backend.
- Base : un token `web` **actif** est déjà enregistré pour le compte de test
  `etudiants test.test.uni` (user_id 21), dernière mise à jour
  `2026-11-13 06:47:51`. Cela confirme que l'initialisation Firebase corrigée
  et l'enregistrement du token fonctionnent de bout en bout.


