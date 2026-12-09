# SEO — Site vitrine Muhtasari+

Date : 2026-11-25
Cible : `https://muhtasari.com`
PWA : `https://app.muhtasari.com` (volontairement non indexable)
Backend/API : inchangé.

---

## 1. Fichiers modifiés

```
site/index.html                  title, meta, OG/Twitter, JSON-LD, ALT, texte hero
site/confidentialite.html       robots, OG/Twitter, hreflang
site/robots.txt                 sitemap + page guide exclue
site/sitemap.xml                (nouveau)
site/.htaccess                  (nouveau) www → https://muhtasari.com
site/README.md                  documentation SEO

resume/web/index.html           noindex sur l'application privée
resume/web/robots.txt           (nouveau) Disallow: /
resume/pubspec.yaml             1.1.30+80
resume/android/app/build.gradle 1.1.30+80
```

Aucune modification de la charte, des couleurs, des sections, des animations,
du responsive ou des comportements des boutons.

---

## 2. Optimisations réalisées

### Métadonnées

- **Accueil**
  - Title : `Muhtasari+ | Application de Résumés de Cours Universitaires avec IA`
  - Description : « Muhtasari+ transforme vos cours universitaires en
    transcriptions et résumés clairs et interactifs grâce à l’intelligence
    artificielle. Révisez plus efficacement. »
  - Robots : `index,follow,max-image-preview:large`
  - Canonical : `https://muhtasari.com/`
  - `hreflang="fr"` et `x-default`
  - Open Graph complet (type, site, URL, titre, description, image 256×256,
    dimensions, alt, locale)
  - Twitter Card `summary` avec titre, description, image et alt
- **Confidentialité** : title, description, robots `index,follow`, canonical,
  hreflang, OG/Twitter propres.
- **Guide iPhone** : `noindex, nofollow` + redirection vers la PWA, exclu du
  sitemap et de l'exploration via robots.txt.
- **PWA privée** : `noindex,nofollow,noarchive` + `robots.txt` `Disallow: /`.

### Mots-clés intégrés naturellement

- Muhtasari+, Muhtasari application
- Application de résumé de cours
- Résumé de cours universitaires
- Transcription de cours / transcription audio de cours
- Intelligence artificielle pour étudiants
- Application pour étudiants universitaires
- Révision universitaire, révision des examens
- Synthèse de cours universitaires
- Transformation audio en texte
- Résumés pédagogiques interactifs, apprentissage intelligent

Le texte du hero a été légèrement enrichi (« Application de résumé de cours
universitaires, Muhtasari+ enregistre et transcrit vos cours… ») sans changer
la structure ni le design. Aucun keyword stuffing.

### Hiérarchie et accessibilité

- Un seul `H1` par page.
- `H2`/`H3` conservés pour les sections et cartes.
- ALT des logos remplacés par une description utile :
  « Logo Muhtasari+, application de résumés de cours universitaires ».
- QR code déjà décrit par un ALT explicite.
- Liens internes et ancres conservés.

### Données structurées

Ajout d'un `@graph` JSON-LD :

- `Organization` : nom, URL, logo 256×256, email, contact support.
- `WebSite` : nom, URL, éditeur, langue.
- `SoftwareApplication` : nom, catégorie éducative, OS Android/iOS/Web,
  URL, `installUrl` PWA, `downloadUrl` Play Store, description, offre de
  téléchargement gratuite précisant que certains contenus sont payants.
- `FAQPage` : les 5 questions/réponses visibles dans la FAQ.

Aucune note, aucun avis, aucun `aggregateRating` inventé.

### Sitemap et robots

- `https://muhtasari.com/sitemap.xml` : accueil + confidentialité uniquement.
- `robots.txt` :
  - `Allow: /`
  - `Disallow: /installer-iphone.html`
  - `Sitemap: https://muhtasari.com/sitemap.xml`
- CSS, JavaScript, images et polices restent accessibles.

### Canonicalisation

- Canonical unique : `https://muhtasari.com`.
- `.htaccess` : `www.muhtasari.com` → `https://muhtasari.com` en 301
  (testé : 301 avec `Location: https://muhtasari.com/`).
- HTTPS actif et valide.

---

## 3. État vérifié

| Élément | Résultat |
|---|---|
| `https://muhtasari.com/` | 200 |
| Title / description live | conformes |
| Canonical | `https://muhtasari.com/` |
| `robots.txt` | 200, sitemap déclaré |
| `sitemap.xml` | 200, `application/xml` |
| JSON-LD | `Organization`, `WebSite`, `SoftwareApplication`, `FAQPage` |
| Validateur schema.org | 0 erreur sur SoftwareApplication, WebSite, FAQPage |
| CSS/JS/logo | 200 |
| Confidentialité | 200, métadonnées propres |
| `www` HTTPS | 301 vers `https://muhtasari.com` |
| `app.muhtasari.com` | `noindex`, `robots.txt` `Disallow: /` |
| Responsive | 320, 375, 390, 1440 px : `scrollWidth == innerWidth` |
| PWA | **1.1.30+80** live |

---

## 4. Point bloquant restant — HTTP port 80

`http://muhtasari.com/` renvoie **200** avec la page par défaut
« HTTP Server Test Page powered by CentOS-WebPanel », et non le site.

Cause constatée : le vhost `/usr/local/apache/conf.d/vhosts/muhtasari.conf`
utilise `<VirtualHost *:80>` alors que les autres vhosts du serveur écoutent
sur `180.149.197.29:80`. En local avec `Host: muhtasari.com` sur `127.0.0.1`
la redirection 301 fonctionne, mais l'accès public sur l'IP tombe sur le vhost
par défaut.

**Action manuelle nécessaire (root / panneau CWP)** :

```apache
<VirtualHost 180.149.197.29:80>
```

à la place de `<VirtualHost *:80>` dans `muhtasari.conf`, puis rechargement
Apache. Alternative : forcer la redirection HTTP→HTTPS dans le vhost par
défaut du panneau.

Cette correction n'a pas été appliquée : le fichier appartient à `root` et le
compte de déploiement n'a pas de sudo. Elle ne peut pas être réglée depuis le
contenu du site (`.htaccess` n'est jamais atteint pour cette requête).

---

## 5. Google Search Console — actions manuelles

1. Créer une propriété **Domaine** `muhtasari.com` (validation DNS TXT) ou une
   propriété **URL prefix** `https://muhtasari.com/`.
2. Pour une propriété URL prefix, ajouter la balise de vérification fournie
   par Google dans `<head>` de `site/index.html`, puis redéployer.
3. Soumettre `https://muhtasari.com/sitemap.xml`.
4. Inspecter `https://muhtasari.com/` et demander l'indexation.
5. Vérifier les rapports Pages, Erreurs d'exploration et Core Web Vitals.
6. Si des pages `app.muhtasari.com` ont déjà été indexées, demander leur
   retrait via l'outil « Suppressions » ; le `noindex` prendra le relais.

Non réalisé ici : validation de propriété, soumission Search Console,
Rich Results Test, PageSpeed Insights (API sans clé → 429). Le validateur
schema.org a été exécuté avec succès.

---

## 6. Limites

- L'indexation et le classement ne sont ni immédiats ni garantis.
- Le HTTP public reste à corriger côté serveur (section 4).
- Le site charge Google Fonts ; leur disponibilité peut influencer le rendu
  mais pas l'indexabilité du contenu.
- Aucune donnée de note/avis n'a été ajoutée, faute de source vérifiable.
