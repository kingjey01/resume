# Tâche 77 — Continuité du transfert audio PWA et avertissements

Date : 2026-11-13
Périmètre : PWA uniquement. Aucun transfert natif Android/iOS modifié.
**Aucun déploiement effectué.**

## 1. Continuité du transfert

Le transfert vit déjà dans `AudioUploadService`, un singleton indépendant du
widget d'enregistrement : quitter l'écran d'enregistrement pour naviguer dans
l'application ne l'arrête pas. La tâche 77 ajoute :

- un **bandeau global** `WebUploadIndicator` visible sur toutes les pages de la
  PWA pendant un envoi, avec progression réelle, pourcentage et accès à la
  file de suivi ;
- un **Wake Lock API** best-effort pendant l'envoi : il demande à l'écran de
  rester allumé (si le navigateur le permet), ce qui réduit les suspensions ;
- un avertissement **`beforeunload`** pendant le transfert : le navigateur
  demande confirmation avant fermeture/rechargement de l'onglet ;
- le brouillon reste dans IndexedDB tant que le serveur n'a pas confirmé ;
  en cas d'interruption, la reprise passe par la clé d'idempotence existante.

### Background Fetch — étude et décision

`Background Fetch` a été étudié. Il n'est **pas utilisé** pour ce flux :

- Safari iOS (cible principale) ne l'implémente pas ;
- le support Chrome/Android n'offre pas de garantie homogène pour un POST
  multipart authentifié de plusieurs dizaines de Mo, avec restitution du
  résultat page fermée ;
- l'ajouter aurait dupliqué le pipeline d'envoi et introduit un risque de
  régression sur un flux déjà fonctionnel.

Le mécanisme retenu est donc : transfert dans l'application (survit à la
navigation interne), Wake Lock, `beforeunload`, suivi global, persistance du
brouillon et reprise idempotente. **Aucune garantie n'est annoncée si l'onglet
est fermé ou si le système suspend le processus** ; le texte affiché le dit
explicitement.

## 2. Avertissements et distinction transfert / traitement

Textes officiels ajoutés dans `audio_upload_messages.dart` :

- **Avant l'envoi** : dialogue « Envoi de l'enregistrement » avec le texte
  demandé, boutons « Plus tard (garder en brouillon) » et « Continuer
  l'envoi ». « Plus tard » conserve le brouillon sans perdre l'audio.
- **Pendant l'envoi** : le même avertissement est affiché sous la barre de
  progression de l'écran d'enregistrement et dans la carte de suivi local.
- **Confirmation serveur** : le dialogue de succès affiche « Votre
  enregistrement a été envoyé avec succès. Vous pouvez maintenant quitter
  l'application. Le traitement se poursuit sur nos serveurs. »
- **Suivi serveur** : les sessions reçues affichent « Le traitement se
  poursuit sur nos serveurs. Vous pouvez maintenant quitter l'application. »

La confirmation n'apparaît qu'après la réponse de l'API d'upload, jamais à la
fin du transfert HTTP seul. Le fichier local n'est supprimé qu'après cette
confirmation.

## 3. Fichiers

Ajoutés :

```
lib/features/upload/models/audio_upload_messages.dart
lib/services/upload_keep_alive_stub.dart
lib/services/upload_keep_alive_web.dart
lib/widgets/web_upload_indicator.dart
```

Modifiés :

```
lib/services/audio_upload_service.dart      (Wake Lock / beforeunload)
lib/features/upload/screens/record_audio_screen.dart
lib/features/upload/screens/audio_sessions_screen.dart
lib/features/app/screens/main_navigation_screen.dart
```

## 4. Tests réellement exécutés

- `flutter analyze` sur les fichiers modifiés : **aucune erreur**
  (avertissements préexistants seulement).
- `flutter test test/audio_tracking_timeline_test.dart` : **8/8 OK**.
- `flutter test test/apple_iap_pending_summary_test.dart` : **19/19 OK**.
- `flutter build web --release --base-href=/` : **build réussi**.
- Bundle vérifié : textes d'avertissement, « gardez Muhtasari+ ouvert »,
  « Continuer l'envoi », « Le traitement se poursuit sur nos serveurs »
  présents ; 0 `REMPLACER`.
- Harnais Web Chrome headless : `UploadKeepAlive.begin()`/`end()` exécutés
  sans exception (`KEEPALIVE_OK`), avec l'API Wake Lock/`beforeunload`
  présente ou dégradée proprement.

## 5. Tests non réalisés (appareils réels)

Non testés sur Safari iOS et Chrome Android :

- navigation vers une autre page pendant l'envoi ;
- passage en arrière-plan, verrouillage de l'écran, retour dans la PWA ;
- comportement réel du Wake Lock et de `beforeunload` selon le navigateur ;
- fermeture de l'onglet/application et reprise.

Aucun Background Fetch n'a été testé puisqu'il n'est pas activé.

## 6. Limites

- Aucun navigateur ne garantit un transfert continu après fermeture de
  l'onglet ou suspension du processus ; le texte le dit et le brouillon est
  conservé.
- Le Wake Lock peut être refusé (onglet masqué, permission, Safari) ; il est
  best-effort.
- `beforeunload` affiche le message générique du navigateur, pas le texte
  complet.
- La reprise est une nouvelle tentative complète avec la même clé
  d'idempotence (pas de reprise octet par octet).
- Le bandeau global n'est visible que lorsque la PWA est ouverte.

## 7. Déploiement effectué (13/11)

- **Backend** : `courses/serializers.py` et `courses/views.py` (champs de suivi
  + prefetch transcriptions) déployés sur le VPS. Sauvegarde locale :
  `backup_deploy_20261113/`. `manage.py check` OK, rechargement mod_wsgi,
  aucune migration. Queue non authentifiée → 401 (route saine), santé → 200.
- **PWA** : build `1.1.23+71` déployé dans `pwa/`, sauvegarde
  `pwa.backup.20261113_133741`. Vérifications : 0 `REMPLACER`,
  `main.dart.js` 5 388 423 octets identique au local, `sw.js` v2,
  `firebase-messaging-sw.js` 200.
- Aucun redémarrage Apache, aucun transfert natif ni Android/iOS modifié.
- Le backend de suivi de la tâche 76 est donc désormais actif : la timeline
  peut afficher validation/publication.

