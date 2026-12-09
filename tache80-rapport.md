# Tâche 80 — Installation PWA et détection des navigateurs

Date : 2026-11-22
Périmètre : `app.muhtasari.com` (PWA) + liens d'installation du site vitrine.
Aucun changement backend/API, aucune modification du manifeste ni des
stratégies de cache (seul le numéro de cache a été incrémenté).

**Version PWA déployée : 1.1.28+78.**

---

## 1. Diagnostic du fonctionnement précédent

- `app.muhtasari.com` chargeait **toujours l'application Flutter**, quel que
  soit l'OS, le navigateur ou le mode d'ouverture.
- Le site vitrine `muhtasari.com` ouvrait une **modale iOS** puis l'ancien
  guide statique `installer-iphone.html`, y compris depuis Safari.
- L'ancien guide était un fichier du site vitrine, pas une vue de la PWA.
- Le serveur ne distinguait pas Safari iOS d'un autre navigateur iOS.
- `navigator.standalone` et `display-mode` n'étaient utilisés que dans le
  guide/diagnostic, jamais pour choisir l'écran d'entrée.
- Aucune redirection automatique vers la fiche Play Store côté PWA Android.

---

## 2. Nouvelle logique de détection

Dans `web/index.html`, avant de charger Flutter :

```
iOS ?
  └─ standalone / display-mode standalone|fullscreen|minimal-ui → Application
  └─ Safari (UA Safari sans CriOS/FxiOS/EdgiOS/OPiOS/…)
       → Guide « Ajouter à l'écran d'accueil » (4 étapes)
  └─ autre navigateur / navigateur intégré
       → « Ouvrez cette page dans Safari » + copie du lien
Android ?
  └─ standalone → Application
  └─ navigateur → écran Play Store officiel
Ordinateur → Application (comportement inchangé)
```

- iOS est détecté aussi pour iPadOS déguisé en Mac :
  `navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1`.
- Safari iOS est distingué des autres navigateurs par leurs jetons UA
  (`CriOS`, `FxiOS`, `EdgiOS`, `OPiOS`, `DuckDuckGo`, `Brave`, `GSA`,
  navigateurs intégrés Facebook/Instagram/WhatsApp/…).
- Le mode installé utilise `navigator.standalone === true` **et**
  `matchMedia('(display-mode: standalone|fullscreen|minimal-ui)')`.
- Le guide est une **vraie vue plein écran** de `app.muhtasari.com` : Flutter
  n'est pas chargé tant que le contexte n'est pas autorisé. Aucun modal
  superposé à l'application.

---

## 3. Comportement par environnement

| Environnement | Écran |
|---|---|
| iOS Safari non installé | Guide Muhtasari+ : Partager → « Sur l'écran d'accueil » → Confirmer → Ouvrir depuis l'icône |
| iOS PWA installée, standalone | Application normale, onboarding/session existants |
| iOS autre navigateur | Invitation à ouvrir dans Safari + bouton de tentative `x-safari-https://` + copie du lien |
| Android navigateur | Écran « Muhtasari+ est disponible sur Android » + bouton Google Play officiel |
| Android PWA/TWA standalone | Application normale |
| Ordinateur | Application Web comme avant |

Le guide iOS est accessible hors ligne depuis le cache du service worker
(`index.html` précaché, logo précaché). Le service worker continue de
s'enregistrer sur l'écran guide.

---

## 4. Site vitrine

- Tous les liens « Installer sur iPhone » / « Guide d'installation » pointent
  désormais vers `https://app.muhtasari.com/`.
- Safari iOS : navigation directe vers la PWA (qui affiche le guide).
- Autre navigateur iOS : indication « Ouvrez cette page dans Safari » +
  copie du lien ; l'ancien modal de guide n'est plus ouvert automatiquement.
- Android : les liens iOS sont masqués, les boutons Google Play restent
  visibles.
- Ordinateur : aucun guide mobile.
- `installer-iphone.html` redirige vers `https://app.muhtasari.com/`
  (`meta refresh` + `location.replace`, `noindex`).
- Cache des assets du site incrémenté (`?v=20261122`).

---

## 5. Fichiers modifiés

```
resume/web/index.html
resume/web/sw.js
resume/pubspec.yaml
resume/android/app/build.gradle
site/index.html
site/confidentialite.html
site/installer-iphone.html
site/assets/site.js
site/README.md
```

---

## 6. Tests réalisés

### PWA — Chrome headless, viewport 390×844

| Scénario | Résultat |
|---|---|
| Ordinateur | Gate masqué, canvas Flutter présent |
| iOS Safari non standalone | Gate iOS Safari affiché, 4 étapes, canvas absent |
| iOS Chrome | Gate « ouvrir dans Safari », canvas absent |
| Android navigateur | Gate Play Store, canvas absent |
| iOS standalone (`navigator.standalone=true`) | Gate masqué, Flutter chargé |
| Android standalone (`display-mode`) | Gate masqué, Flutter chargé |

### Site vitrine — Chrome headless

| Scénario | Résultat |
|---|---|
| iOS Safari, clic « Installer sur iPhone » | navigation vers `https://app.muhtasari.com/` |
| iOS Chrome, clic | modal « Ouvrez cette page dans Safari », lien copiable |
| Android | liens iOS masqués, 4 boutons Play Store visibles |
| Ordinateur | aucun guide mobile |

### Build et déploiement

- `flutter build web --release` : OK
- PWA live `1.1.28+78`, `index.html` local = serveur
  (`6afa5890…`), `sw.js` en `muhtasari-pwa-v3`
- `https://app.muhtasari.com/` → 200, API `/api/health/` → 200
- Site `https://muhtasari.com/` → 200
- `site.js` live identique au local (`d94bd8ba…`)
- `installer-iphone.html` contient bien la redirection vers la PWA
- Sauvegardes :
  - PWA : `pwa.backup.20261122_231450`
  - Site : `/tmp/muhtasari-site-backup-20261122_231600.tar.gz`

---

## 7. Limites iOS

- iOS ne permet pas à un site ouvert dans Chrome/Firefox d'ouvrir Safari de
  façon garantie. Le bouton `x-safari-https://` est une tentative ; le texte
  et la copie du lien restent la solution fiable.
- Safari ne fournit aucun indicateur fiable « PWA déjà installée » lorsqu'on
  ouvre le domaine dans un onglet Safari. Seul le lancement depuis l'icône
  (`standalone`) permet de l'affirmer. Un utilisateur déjà installé qui rouvre
  `app.muhtasari.com` **dans Safari** peut donc revoir le guide ; c'est une
  limite de la plateforme, pas un état stocké côté serveur.
- Aucun iPhone/iPad physique disponible ici : les scénarios standalone ont été
  simulés dans Chrome avec les mêmes signaux (`navigator.standalone`,
  `display-mode`). La validation finale sur appareil reste à faire.

---

## 8. Reste à vérifier sur appareil

1. Ajouter à l'écran d'accueil depuis Safari, puis ouvrir l'icône : application
   normale, sans guide.
2. Fermer/rouvrir l'application installée : le guide ne revient pas.
3. Chrome iOS : invitation Safari + copie du lien.
4. Android : ouverture de `app.muhtasari.com` → Play Store, jamais le guide iOS.
5. Session, onboarding, notifications et lecture audio inchangés.
