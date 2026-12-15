# Enregistrement audio PWA après verrouillage — rapport

Date : 2026-12-15

## Cause identifiée

- Native Android/iOS : l'enregistrement repose sur le greffon `record` + service
  de premier plan Android (`microphone|dataSync`, `WAKE_LOCK`,
  `stopWithTask=false`) et `UIBackgroundModes=audio` sur iOS.
- PWA : l'enregistrement passait par `record_web` (MediaRecorder encapsulé)
  qui ne renvoie qu'une URL `blob:` **au moment de l'arrêt**.
  - Quand le navigateur suspend/arrête le MediaRecorder au verrouillage de
    l'écran, le blob final peut être vide ou perdu.
  - `stopRecording()` recevait alors `null`/URL illisible et affichait
    « Aucun fichier généré » ou « Impossible de lire l'enregistrement », alors
    que des données avaient déjà été capturées.
  - Aucun chunk n'était conservé côté application avant l'arrêt.

## Correction PWA

Nouveau `web_recording_web.dart` (MediaRecorder direct via `package:web`) :

- `getUserMedia({audio:true})` + MediaRecorder avec choix du MIME supporté
  (webm/opus, webm, mp4, ogg).
- `start(1000)` : un chunk `dataavailable` toutes les secondes, conservés dans
  une liste Dart — les données déjà captées survivent à une suspension.
- Écoute `error` et `stop` ; si MediaRecorder est déjà `inactive` au moment de
  l'arrêt, les chunks reçus sont assemblés quand même en `Blob` puis
  convertis en octets.
- Arrêt : `requestData()` puis `stop()`, attente de l'événement `stop`
  (timeout 5 s), assemblage des chunks, libération des pistes micro.
- Messages d'erreur précis : erreur d'assemblage, erreur MediaRecorder ou
  « aucune donnée audio capturée (N chunks) » — plus de « aucun fichier
  généré » générique.
- Pause/reprise pilotent le MediaRecorder Web ; mobile natif inchangé.

## Fichiers modifiés

```
lib/services/web_recording_web.dart   (nouveau)
lib/services/web_recording_stub.dart  (nouveau, non-Web)
lib/services/mobile_audio_recorder.dart
```

## Tests

- Flutter : **172/172 OK**.
- Build Web : compilé avec succès (JS interop vérifié à la compilation).
- Tests unitaires du cycle pause/reprise/arrêt et de l'assemblage des chunks :
  logique isolée dans le navigateur, non exécutable dans la VM Dart de test.
- Tests réels sur appareil (verrouillage plusieurs minutes, verrouillages
  successifs, arrêt après déverrouillage) : **à effectuer**, non réalisables
  dans l'environnement.

## Limites PWA

- Aucune API web ne garantit que le navigateur mobile continue à capturer le
  micro quand l'écran est verrouillé ou l'onglet suspendu (surtout iOS Safari
  et certains Android). La correction garantit de **ne pas perdre les chunks
  déjà reçus** et de produire un fichier partiel exploitable ; si le système
  coupe réellement le micro, l'utilisateur reçoit un message précis.
- Pour une continuité garantie écran verrouillé, l'application native
  Android/iOS reste la voie recommandée (service de premier plan + mode audio).
