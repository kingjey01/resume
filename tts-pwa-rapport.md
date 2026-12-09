# Lecteur audio des résumés PWA — vitesse et lecture continue

Date : 2026-11-21
Périmètre : lecteur TTS Web + enchaînement des pages du résumé.
Version déployée : **1.1.27+77**.
Aucun changement backend/API, aucun changement du lecteur natif Android/iOS.

---

## 1. Cause exacte de la vitesse anormalement lente

L'écran de détail passe `rate: 0.5` au lecteur.

- Dans l'échelle **FlutterTts**, 0.5 est la vitesse **normale** : Android la
  multiplie par 2 en interne (`setSpeechRate(rate * 2)`), iOS utilise 0.5 comme
  vitesse par défaut d'`AVSpeechUtterance`.
- Dans l'échelle **SpeechSynthesis Web**, 1.0 est la vitesse normale.

Le service Web appliquait directement `utterance.rate = 0.5`, soit **la moitié
de la vitesse normale**. La PWA était donc deux fois plus lente que le natif.

### Correction

`toWebSpeechRate(rate) = rate × 2` (borné 0.1–10). La valeur 0.5 du détail
devient 1.0 côté navigateur, exactement la vitesse normale d'Android/iOS. La
conversion est centralisée dans `lib/services/web_tts_chunking.dart` et testée.

---

## 2. Cause exacte de la répétition et de l'arrêt

Deux défauts Safari/iOS se cumulaient :

1. **Un seul énorme utterance.** Le service Web envoyait tout le texte restant
   (toutes les pages) dans une seule `SpeechSynthesisUtterance`. Safari
   tronque les longs textes, répète parfois un fragment et n'émet plus
   `onend` de façon fiable.
2. **`cancel()` immédiatement suivi de `speak()`.** `AudioService.speak()`
   appelait `_stopInternal()` — donc `speechSynthesis.cancel()` — juste avant
   de parler. Sur WebKit (bug #238189), l'utterance suivante perd ses
   événements ; l'ancienne peut continuer ou être relancée.

### Correction

`WebAudioService` a été réécrit :

- découpage en segments de **220 caractères maximum**, aux espaces et aux
  ponctuations de fin de phrase ;
- enchaînement par `onend`, **sans `cancel()` entre les segments** ;
- jeton par segment + génération globale : un `onend`/`onerror` tardif ne peut
  plus relancer deux fois le même segment ;
- délai de 180 ms après un `cancel()` si une lecture était déjà active ;
- **aucun `cancel()` avant le premier `speak()`**, pour conserver le geste
  utilisateur Safari ;
- filet de sécurité : si `onend` n'arrive jamais, un watchdog vérifie
  `speechSynthesis.speaking/pending` et passe au segment suivant sans répéter ;
- `onComplete` n'est appelé qu'après le **dernier** segment.

Côté `AudioService`, le chemin Web ne passe plus par `_stopInternal()` avant
`speak()`. Le chemin natif garde exactement son ordre et son découpage.

---

## 3. Pages du résumé

Le texte envoyé au lecteur est déjà la concaténation des pages, de la page
affichée jusqu'à la fin. La lecture répétée/s'arrêtant sur la première page
était une conséquence du point 2.

En plus du découpage interne, le lecteur Web reçoit maintenant les pages comme
segments successifs :

- chaque page est lue entièrement avant la suivante ;
- `AiContentView` reçoit la page en cours et **suit la lecture** ;
- changer manuellement de page arrête l'ancienne lecture (nouvelle instance
  `AudioPlayerWidget`) et repart du contenu affiché ;
- lorsque la dernière page est terminée, `onComplete` arrête proprement.

Sur Android/iOS, `segments` reste `null` et `AiContentView.page` reste `null` :
le lecteur natif et sa pagination ne sont pas modifiés.

---

## 4. Fichiers modifiés

```
lib/services/web_audio_service.dart              (réécrit)
lib/services/web_tts_chunking.dart               (nouveau)
lib/services/audio_service.dart                  (ordre Web/natif)
lib/widgets/audio_player_widget.dart             (enchaînement des pages Web)
lib/widgets/ai_content_view.dart                 (page pilotée par le parent)
lib/features/summary_details/screens/summary_details_screen.dart
test/web_tts_chunking_test.dart                  (nouveau)
pubspec.yaml / android/app/build.gradle          (version)
```

---

## 5. Tests

| Test | Résultat |
|---|---|
| `flutter test` suite complète | **151/151 OK** |
| Conversion de vitesse (0.5 → 1.0, 0.8 → 1.6, bornes) | OK |
| Découpage : ordre, aucune perte, aucun doublon, segments ≤ 220 | OK |
| Texte vide | OK |
| `flutter analyze` sur les fichiers modifiés | aucune erreur |
| `flutter build web --release` | OK |
| Déploiement | version live 1.1.27+77, hash `main.dart.js` identique |

### Non testé ici

Aucun iPhone ni Android physique disponible dans cet environnement. La
validation auditive réelle (vitesse perçue, enchaînement des pages, pause/
reprise) doit être faite sur appareil. Les tests couvrent la logique de
conversion, de découpage, d'ordre et d'absence de doublon ; le build Web
compile et se charge.

---

## 6. Déploiement

- PWA **1.1.27+77** publiée dans
  `/home/jey/resumecours.gestionhospitaliare.site/pwa`
- sauvegarde : `pwa.backup.20261121_223454/`
- `https://app.muhtasari.com/` → 200
- `/version.json` → 1.1.27+77
- `/sw.js` → 200
- ancien domaine également à jour
- API inchangée (`/api/health/` → 200)

Fermer complètement la PWA puis la rouvrir pour charger le nouveau bundle.

---

## Sources

- [WebKit #238189 — utterances après cancel sans événements](https://www2.webkit.org/show_bug.cgi?id=238189)
- [Chunking TTS aux frontières de phrases (Hermes WebUI #3555)](https://github.com/nesquena/hermes-webui/pull/3555/commits/73652d78d51d2140e5ffe8d10cae9114488884c8)
- [SpeechSynthesis et textes longs sur Safari](https://stackoverflow.com/questions/79047499/speechsynthesis-dont-speak-the-hole-sentence)
- [Web Speech API bugs iOS 15.1+](https://developer.apple.com/forums/thread/694847)
