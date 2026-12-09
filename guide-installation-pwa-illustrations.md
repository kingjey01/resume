# Guide d'installation PWA — illustrations pédagogiques

Date : 2026-11-23
Version déployée : **1.1.29+79**
Périmètre : uniquement l'aspect visuel du guide iOS du domaine
`app.muhtasari.com`.

---

## 1. Structure conservée

Aucun texte, titre, numéro d'étape, espacement ou comportement responsive n'a
été modifié. Les quatre cartes existantes du guide iOS Safari sont intactes.
Seuls des blocs `.gate-visual` ont été ajoutés à l'intérieur des cartes.

---

## 2. Illustrations ajoutées

| Étape | Illustration |
|---|---|
| 1. Appuyer sur Partager | Barre d'outils Safari avec le bouton Partager entouré d'un anneau bleu et libellé « Partager » |
| 2. Sélectionner « Sur l'écran d'accueil » | Menu de partage iOS : « Ajouter aux favoris », « Sur l'écran d'accueil » surligné, « Ajouter au menu Lecture », flèche et texte « Faites défiler vers le bas » |
| 3. Confirmer l'ajout | Alerte iOS « Ajouter à l'écran d'accueil ? » avec l'icône Muhtasari+, bouton « Ajouter » en bleu et contour pointillé |
| 4. Ouvrir la nouvelle icône | Écran d'accueil iPhone simulé, icône réelle Muhtasari+ entourée, libellé « Ouvrez l'icône entourée » |

Les illustrations sont des SVG inline : aucune dépendance externe, aucun
chargement réseau, rendu net sur tous les écrans. L'icône Muhtasari+ utilise
le fichier précaché `icons/Icon-192.png`.

---

## 3. Responsive

- Largeur des visuels = largeur disponible de la carte, proportions conservées
  (`viewBox` + `width: 100%`).
- Aucun débordement horizontal.
- Testé dans Chrome headless avec l'UA iPhone Safari :

| Largeur | scrollWidth / innerWidth | Visuels |
|---|---|---|
| 390 px | 390 / 390 | 4 SVG, largeur 276 px |
| 320 px | 320 / 320 | 4 SVG, largeur 206 px |

Les titres, descriptions et numéros conservent leur disposition actuelle.

---

## 4. Fichiers modifiés

```
resume/web/index.html
resume/pubspec.yaml
resume/android/app/build.gradle
```

Aucun changement backend, site vitrine, manifeste ou service worker.

---

## 5. Déploiement

- PWA **1.1.29+79** publiée dans
  `/home/jey/resumecours.gestionhospitaliare.site/pwa`
- sauvegarde : `pwa.backup.20261123_181312`
- `https://app.muhtasari.com/` → 200
- `/version.json` → 1.1.29+79
- `index.html` servi identique au build local
  (`709078733e4b…`)
- API inchangée (`/api/health/` → 200)

Fermer complètement la PWA puis la rouvrir pour charger le nouveau guide.
