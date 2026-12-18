# Photo de profil persistante + isolation renforcée (2026-12-18)

## 1. Photo de profil

### Causes identifiées
- Le backend enregistrait bien le fichier (`media/profile_pictures`) mais
  renvoyait une URL relative (`/media/...`) dans `/auth/user/` et
  `/auth/profile/update/` (sérialiseur sans contexte de requête), et aucune
  journalisation ne permettait de vérifier le nom du fichier enregistré.
- Après l'enregistrement, le client ne mettait à jour ni le profil en cache
  local ni l'état d'authentification global, et gardait le cache d'images :
  l'écran suivant / la réouverture pouvaient réafficher l'ancienne photo ou
  une URL incohérente. Le nom de fichier envoyé était toujours `profile.jpg`
  même pour un PNG/WebP/HEIC (type MIME absent), pouvant produire une image
  illisible.
- Mise à jour d'un autre champ : le fichier existant est conservé si aucun
  nouveau fichier n'est envoyé (vérifié par test).

### Corrections
- Backend `users/views.py` : sérialisation avec contexte `request` pour
  `/auth/profile/update/`, `/auth/profile/` et `/auth/user/` (URL absolue
  cohérente) ; validation type image (content-type `image/*`) et taille max
  8 Mo ; journaux `Photo de profil mise à jour …` et `Profil … enregistré —
  photo=…` ; `profile.refresh_from_db()` avant réponse.
- Flutter `edit_profile_screen.dart` : nom de fichier + `contentType`
  adaptés (jpg/png/webp/heic), mise à jour du profil en cache
  (`StorageService.cacheUserProfile`), rafraîchissement de l'état
  d'authentification (`refreshCurrentUser`) et purge du cache d'images
  (`imageCache.clear()`) ; erreurs HTTP affichées explicitement au lieu d'un
  échec silencieux.

## 2. Isolation des comptes — imperfections restantes

### Causes
- **Fenêtre de logout** : `logout()` effaçait le compte local mais laissait le
  jeton dans le stockage pendant les appels réseau FCM/serveur (plusieurs
  secondes) ; une requête ou un écran pendant cette fenêtre pouvait encore
  utiliser le compte précédent.
- **Écritures QCM / tentatives / référentiels** : `saveExercise`,
  `saveAttempt` et `saveRef` n'avaient pas de garde de compte (contrairement à
  `saveSummary` et à l'archivage) : une opération asynchrone du compte A
  terminée après connexion B pouvait écrire dans le stockage du compte B.

### Corrections
- `AuthNotifier.logout()` : neutralisation **immédiate** — incrément de
  génération, arrêt du polling notifications, `AccountScope.clear()`,
  `clearSession()` API, suppression des jetons et caches persistants, état
  `null` — avant tout appel réseau (FCM, serveur) effectué au mieux.
- `PersonalContentStore` : capture du compte actif et vérification avant
  écriture pour `saveExercise`, `saveAttempt`, `saveRef` (retour silencieux si
  le compte change entre-temps).

## Tests
- Backend `users.tests` : **17/17 OK**, dont
  `ProfilePicturePersistenceTest` (upload photo → relecture `/auth/user/`
  identique → mise à jour d'un autre champ → photo conservée).
- Flutter : **187/187 OK**, analyse sans erreur.

## Déploiement 1.1.92 (2026-12-18)

- Backend : `users/views.py` (URL absolue photo, validation, logs, conservation)
  copié ; WSGI rechargé, `/api/health/` 200 ; aucune migration ni Celery.
- PWA **1.1.92+142** live (`version.json` vérifié, accueil 200).

## Cause réelle photo « disparue » (2026-12-18 soir)

Les logs montrent que l'upload réussissait bien (200, fichiers créés dans
`media/profile_pictures/`). Le sérialiseur renvoyait une URL **absolue en
`http://`** derrière le reverse proxy Apache ; l'application PWA servie en
HTTPS bloquait l'image comme contenu mixte, **sans message d'erreur ni log**,
et la photo semblait disparue.

Corrections :
- Backend `UserProfileSerializer.profile_picture` : champ SérializerMethodField
  qui renvoie une URL absolue **HTTPS** (site de production / DEBUG=false /
  X-Forwarded-Proto: https) ou relative en dernier recours.
- Flutter `lib/utils/profile_picture_url.dart` : `resolveProfilePictureUrl`
  force `https://`, convertit les URL relatives `/media/...` en URL complète
  HTTPS, utilisé dans Modifier le profil et Paramètres → Profil.
- Test photo backend OK ; Flutter de test complet à vérifier ci-dessous.
