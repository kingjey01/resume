# Onboarding iOS PWA — décalage des zones tactiles

Date : 2026-11-21
Périmètre : coque Web PWA + onboarding. Aucun changement backend/API/métier.
Version déployée : **1.1.26+76**.

---

## 1. Cause exacte

### Le décalage vient de `black-translucent`

`web/index.html` déclarait :

```html
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
```

En mode PWA installée (standalone), WebKit décale alors toute la vue d'environ
**59 px** vers le haut (hauteur de la barre d'état), sans décaler les
coordonnées des événements tactiles. Le canvas Flutter est donc rendu à un
endroit, mais `pointerdown` continue d'être interprété dans l'ancien repère.

Conséquence : un tap au centre visuel du bouton tombe à côté dans le repère
Flutter ; un tap légèrement au-dessus ou en dessous peut, lui, retomber dans
la vraie zone du bouton. C'est exactement le symptôme observé.

### Pourquoi surtout en PWA standalone

- `apple-mobile-web-app-status-bar-style` n'est pris en compte **que** lorsque
  la PWA est lancée depuis l'écran d'accueil. Safari classique réserve déjà la
  barre d'état avec ses propres barres d'outils : pas de décalage.
- En standalone, `black-translucent` demande à WebKit de laisser le contenu
  passer **sous** la barre d'état. Le bug WebKit décale la vue au lieu de
  simplement la laisser déborder.
- Une rotation paysage → portrait force un nouveau calcul de viewport, ce qui
  réaligne temporairement rendu et hit-testing : d'où le « déblocage » par
  rotation.

### Pourquoi les correctifs précédents ne suffisaient pas

- Forcer des `resize` ne supprime pas le décalage constant créé par le mode
  translucent ; il ne fait que recalculer la même géométrie décalée.
- Ajouter du padding déplaçait visuellement les boutons sans corriger la
  correspondance rendu ↔ tactile. Ce padding artificiel a été retiré.
- L'overlay `#pwa-splash` pouvait aggraver le blocage, mais n'était pas la
  cause du décalage lui-même.

---

## 2. Corrections appliquées

### Correction structurelle principale

`web/index.html` :

```html
<meta name="apple-mobile-web-app-status-bar-style" content="black">
```

Mode opaque : iOS réserve la barre d'état, le canvas Flutter et les
coordonnées tactiles partagent le même viewport. Ce n'est ni un délai ni un
déplacement de bouton.

### Corrections complémentaires conservées

- `#pwa-splash` : contrôleur placé avant `flutter_bootstrap.js`, masquage avec
  `visibility: hidden` + `pointer-events: none`, fallback à 8 s, gestion du
  retour bfcache. Un overlay plein écran ne peut plus intercepter les taps.
- `web_viewport_sync` : force quelques `resize` après le premier rendu et
  écoute `visualViewport` / `orientationchange` / `pageshow` pour les
  changements réels de barre d'outils Safari.
- Padding d'onboarding : retour aux seules valeurs système. Plus de minimum
  Web artificiel de 44/20 px ; les boutons ne sont pas déplacés pour
  « compenser ».
- Écriture du flag d'onboarding bornée à 3 s pour ne jamais bloquer
  « Passer »/« Commencer ».

---

## 3. Fichiers concernés

```
web/index.html
lib/main.dart
lib/services/web_viewport_sync_web.dart
lib/services/web_viewport_sync_stub.dart
lib/features/onboarding/onboarding_screen.dart
lib/features/onboarding/general_onboarding_screen.dart
test/onboarding_buttons_test.dart
pubspec.yaml / android/app/build.gradle   (version)
```

---

## 4. Tests effectués

| Test | Résultat |
|---|---|
| `flutter test` suite complète | **146/146 OK** |
| Tests onboarding (Suivant ×2, Commencer, Passer, général) | **4/4 OK** |
| `flutter analyze` | aucune erreur |
| `flutter build web --release` | OK |
| Chrome headless 390×844 sur le build local 1.1.26 | overlay absent ; taps au centre (196, 798) : page 1 → 2 → 3 → « Connexion par SMS » |
| Chrome headless sur `https://app.muhtasari.com/` (1.1.26 déployé) | mêmes taps au centre : page 1 → 2 → 3 → connexion |
| Déploiement | version live **1.1.26+76**, hash `main.dart.js` identique local/serveur |

### Ce qui n'est pas testable ici

Aucun iPhone physique n'est disponible dans cet environnement. La correction
supprime la cause WebKit connue du décalage standalone, mais la validation
finale « Safari + PWA installée sur iPhone » doit être faite sur appareil.
Le test Chrome confirme que la correspondance position visuelle ↔ zone
tactile est correcte sur le build déployé ; il ne reproduit pas le bug WebKit
iOS lui-même.

---

## 5. Déploiement

- PWA **1.1.26+76** déployée dans
  `/home/jey/resumecours.gestionhospitaliare.site/pwa`
- sauvegarde : `pwa.backup.20261121_210439/`
- `https://app.muhtasari.com/` → 200
- `/version.json` → 1.1.26+76
- `/sw.js` → 200
- ancien domaine également à jour
- API inchangée (`/api/health/` → 200)

Sur iPhone, fermer complètement la PWA puis la rouvrir pour charger le
nouveau `index.html` (le service worker est network-first pour le shell).

---

## Sources

- [Correctif iOS standalone : `black-translucent` décale la vue de ~59 px](https://gitea.florianschroedl.com/floscr/xi-agent/commit/7c68a6ec684a09e20ce4f94651a7a39c601986bc.patch)
- [iOS layout and touch recipes — safe areas et standalone](https://raw.githubusercontent.com/SolZeroAI/solstatus/1485e508bae6de5af1dbd2ea7ec4e0f16d6179d8/.agents/skills/apple-web-app/references/layout-and-touch.md)
- [Flutter engine #25895 — taille physique iOS via visualViewport](https://git.surdeus.su/core/flutter/commit/d9c668cf8269bd3bae4a2877797e4cfd325ebcf4?files=engine/src/flutter/lib/web_ui/lib/src/engine/dom_renderer.dart)
- [Flutter #193744 — vue iOS et barre d'outils](https://github.com/flutter/flutter/pull/193744)
