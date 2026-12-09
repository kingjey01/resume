# MODIFICATION DU SYSTÈME D'INSTALLATION PWA ET DE DÉTECTION DES NAVIGATEURS — MUHTASARI+

## 1. Objectif

Modifier le système actuel de proposition d'installation de Muhtasari+ sur iOS et Android afin d'adopter une logique d'installation et d'ouverture plus intelligente, basée sur la détection du navigateur, du système d'exploitation et du mode d'exécution de la PWA.

Actuellement, lorsqu'un utilisateur se connecte depuis Safari sur iOS et clique sur « Installer l'application », un guide d'installation s'affiche dans l'interface actuelle, puis l'utilisateur est redirigé vers une page ou un guide d'installation.

Cette logique doit être modifiée.

Le domaine PWA officiel de l'application est :

**https://app.muhtasari.com**

Ce domaine doit devenir le point d'entrée central du processus d'installation et d'ouverture de la PWA.

---

# 2. Investigation préalable

Avant toute modification, inspecter le système actuel :

- Le mécanisme de détection iOS et Android.
- La détection actuelle de Safari.
- Le bouton « Installer l'application ».
- Le guide d'installation iOS actuellement affiché.
- Les redirections vers la PWA.
- Le fonctionnement du domaine `app.muhtasari.com`.
- Le Service Worker.
- Le manifeste PWA.
- La configuration `display` du manifeste.
- Les éventuelles pages d'installation existantes.
- Les conditions permettant de déterminer si l'application est déjà installée.
- Le fonctionnement de l'onboarding après ouverture de la PWA.
- Les mécanismes de connexion et de conservation de session.

Identifier les fichiers concernés avant de modifier le code.

Ne pas créer de système parallèle si la logique existante peut être adaptée.

---

# 3. Nouvelle logique de détection

Le comportement doit dépendre de trois éléments :

1. Le système d'exploitation utilisé.
2. Le navigateur utilisé.
3. Le fait que l'application soit déjà ouverte en mode PWA/Standalone ou non.

Utiliser une détection fiable et adaptée aux navigateurs actuels, en tenant compte des particularités iOS, notamment Safari, les navigateurs alternatifs et les appareils iPad.

Ne pas se baser uniquement sur une détection simpliste du User-Agent.

La détection du mode standalone doit notamment tenir compte de :

- `window.navigator.standalone` sur iOS.
- `window.matchMedia('(display-mode: standalone)').matches`
- Les autres indicateurs pertinents si nécessaires.

---

# 4. Comportement sur iOS — Safari non installé

Lorsque l'utilisateur ouvre `app.muhtasari.com` depuis Safari sur iOS et que l'application n'est pas encore installée sur l'écran d'accueil :

Ne pas afficher directement l'application complète.

Afficher à la place un écran d'installation intégré directement au domaine PWA.

Cet écran doit présenter un guide simple, clair et visuellement adapté à Muhtasari+.

### Contenu attendu

Expliquer à l'utilisateur :

**Installez Muhtasari+ sur votre écran d'accueil pour accéder plus facilement à vos cours et résumés.**

Présenter les étapes :

1. Appuyez sur le bouton Partager de Safari.
2. Sélectionnez « Sur l'écran d'accueil » ou « Ajouter à l'écran d'accueil », selon la version d'iOS.
3. Confirmez l'ajout.
4. Ouvrez Muhtasari+ depuis la nouvelle icône créée sur votre écran.

Utiliser des illustrations, icônes ou visuels adaptés à l'interface actuelle, si cela est possible sans dégrader le design.

L'écran doit être suffisamment explicite pour qu'un utilisateur non technique puisse suivre les étapes.

---

# 5. Comportement après installation sur iOS

Lorsque l'utilisateur ajoute Muhtasari+ à son écran d'accueil et ouvre l'application depuis l'icône installée :

Le navigateur doit détecter que l'application est désormais lancée en mode standalone/PWA.

Dans ce cas :

- Ne plus afficher le guide d'installation.
- Afficher directement l'application Muhtasari+ normale.
- Afficher le véritable onboarding existant, si l'utilisateur n'a pas encore terminé son onboarding.
- Permettre à l'utilisateur de se connecter ou de poursuivre sa session.
- Conserver toutes les fonctionnalités existantes.

Le guide d'installation doit donc disparaître automatiquement dès que l'application est réellement lancée depuis son icône PWA.

Il ne doit pas être nécessaire de modifier manuellement un état d'installation dans la base de données.

La détection du mode standalone doit être la source principale de cette décision.

---

# 6. Comportement sur iOS — autres navigateurs

Si l'utilisateur est sur iOS, mais qu'il utilise un navigateur autre que Safari, par exemple Chrome, Firefox ou un autre navigateur :

Ne pas lui proposer directement la procédure d'installation PWA comme si elle était effectuée dans Safari.

Afficher une interface appropriée expliquant :

**Pour installer Muhtasari+ sur votre iPhone ou iPad, ouvrez cette page dans Safari.**

Proposer un bouton permettant de poursuivre vers :

`https://app.muhtasari.com`

Le comportement doit, dans la mesure des possibilités techniques du navigateur, faciliter l'ouverture dans Safari.

Attention : iOS ne permet pas toujours à un site Web de forcer l'ouverture d'une URL dans Safari depuis un navigateur tiers. Ne pas inventer une redirection qui prétendrait fonctionner systématiquement.

Si l'ouverture directe dans Safari n'est pas possible :

- Afficher clairement les instructions.
- Proposer de copier le lien si nécessaire.
- Expliquer à l'utilisateur comment ouvrir le lien dans Safari.

Le bouton ne doit pas afficher un faux succès ou laisser croire que l'installation est possible depuis le navigateur actuel.

---

# 7. Comportement sur Android

Si l'utilisateur utilise Android :

Ne pas afficher le guide spécifique à Safari ou à iOS.

Présenter une interface adaptée lui indiquant que Muhtasari+ est disponible sur Android.

Proposer un bouton :

**Télécharger Muhtasari+ sur Google Play**

Ce bouton doit rediriger vers la véritable fiche Play Store officielle de Muhtasari+.

Utiliser le lien Play Store déjà présent dans le projet, s'il existe.

Ne pas inventer un lien de téléchargement.

Si le navigateur permet une installation directe de la PWA et que cette fonctionnalité existe déjà, analyser son fonctionnement et conserver une logique cohérente avec la priorité donnée à l'application Android officielle sur Play Store.

---

# 8. Comportement du bouton « Installer l'application » dans le site principal

Modifier le fonctionnement du bouton d'installation actuellement présent sur le site principal ou dans les interfaces de connexion.

### Sur iOS Safari

Lorsque l'utilisateur clique sur « Installer l'application » :

Rediriger directement vers :

`https://app.muhtasari.com`

Ne plus afficher l'ancien guide d'installation dans le domaine principal.

Le guide d'installation doit désormais être géré directement par le domaine PWA.

### Sur iOS — navigateur autre que Safari

Ne pas lancer directement l'ancien guide d'installation.

Présenter une indication invitant l'utilisateur à ouvrir la PWA dans Safari.

Le lien de destination reste :

`https://app.muhtasari.com`

### Sur Android

Orienter l'utilisateur vers la fiche officielle Muhtasari+ sur Google Play Store.

---

# 9. Logique générale de la PWA

L'application sur `app.muhtasari.com` doit décider elle-même de l'écran à afficher selon le contexte.

| Environnement | Écran à afficher |
|---|---|
| iOS + Safari + non installé | Guide d'ajout à l'écran d'accueil |
| iOS + PWA installée + standalone | Application Muhtasari+ normale |
| iOS + autre navigateur | Invitation à utiliser Safari |
| Android | Orientation vers Google Play selon la logique définie |
| Ordinateur | Conserver le fonctionnement actuel ou la logique d'accès web appropriée |

Le guide iOS doit être une véritable page ou vue dédiée de la PWA, et non un modal superposé à l'application complète.

---

# 10. Préserver le fonctionnement de la PWA

Cette modification ne doit pas compromettre :

- Le fonctionnement du Service Worker.
- Le cache actuel.
- La mise à jour de la PWA.
- La navigation.
- L'authentification.
- La persistance des sessions.
- Les notifications push.
- La lecture audio.
- Les fonctionnalités des résumés et des cours.
- Le fonctionnement Android existant.
- Les fonctionnalités de la version Web.

Éviter de modifier inutilement le manifeste PWA, les stratégies de cache ou l'architecture du frontend.

Vérifier que la page du guide d'installation est accessible correctement depuis `app.muhtasari.com` et que les ressources nécessaires sont disponibles même après un chargement depuis le cache du Service Worker.

---

# 11. UX et design

Le guide doit utiliser l'identité visuelle actuelle de Muhtasari+.

- Respecter le design existant.
- Utiliser les couleurs, typographies et composants déjà présents.
- Prévoir un écran mobile adapté.
- Rendre les instructions simples et lisibles.
- Éviter une interface trop technique.
- Ne pas afficher simultanément le guide et l'application.
- Prévoir un comportement propre lorsque l'utilisateur revient sur la page.
- Ne pas afficher inutilement les instructions à un utilisateur ayant déjà installé la PWA.

---

# 12. Tests obligatoires

Tester les scénarios suivants :

### iPhone/iPad

1. Ouvrir `app.muhtasari.com` dans Safari sans installation : le guide s'affiche.
2. Ajouter Muhtasari+ à l'écran d'accueil.
3. Ouvrir l'application depuis l'icône : l'application normale s'affiche, sans guide.
4. Fermer et rouvrir l'application installée : le guide ne revient pas.
5. Ouvrir le domaine dans Chrome iOS : invitation à utiliser Safari.
6. Cliquer sur le bouton d'installation depuis le site principal : redirection vers `app.muhtasari.com`.
7. Vérifier la conservation de la session et l'onboarding.

### Android

1. Ouvrir le site depuis Chrome.
2. Cliquer sur le bouton d'installation.
3. Vérifier l'orientation vers le Play Store.
4. Vérifier que le guide iOS ne s'affiche pas.
5. Vérifier que les fonctionnalités Android existantes ne sont pas modifiées.

### Ordinateur

Vérifier que le comportement Web existant est conservé et qu'aucune page d'installation mobile ne s'affiche par erreur.

---

# 13. Rapport final

À la fin, fournir :

- Le diagnostic du fonctionnement actuel.
- Les fichiers modifiés.
- La logique de détection implémentée.
- Le fonctionnement précis de chaque environnement.
- Les tests réalisés.
- Les éventuelles limitations techniques des navigateurs iOS.
- Les éventuels problèmes restant à corriger.

**Priorité : modifier le mécanisme existant proprement, sans casser la PWA, l'application Android, le site principal ou les sessions utilisateur.**