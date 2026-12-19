# Audit complet mise à jour photo de profil (2026-12-19)

## Constat de l'audit (production)

- Les requêtes `PUT /api/auth/profile/update/` arrivent bien (HTTP 200) et les
  fichiers sont créés dans `backend/media/profile_pictures/` (ex.
  `profile_ZVVhhoh.jpg` le 19/12 à 15:20, taille 49 301 o) ; la base pointe
  bien sur ce dernier fichier pour `user 43`. Le stockage et la BDD étaient
  donc mis à jour, mais :
  1. les anciennes photos n'étaient jamais supprimées (accumulation de
     fichiers identiques/anciens) ;
  2. l'URL renvoyée pouvait être en `http://` (contenu mixte bloqué en PWA,
     corrigé précédemment par HTTPS) ;
  3. aucun log structuré ne permettait de suivre le parcours ;
  4. aucune validation du contenu réel de l'image (seul le MIME déclaré était
     vérifié), ni gestion explicite des erreurs de stockage/BDD.

## Corrections backend (`users/views.py`)

- Points d'ancrage de journalisation structurés (sans binaire, token ni
  chemin physique sensible) :
  `PROFILE_API_REQUEST_RECEIVED`, `PROFILE_IMAGE_FILE_RECEIVED`,
  `PROFILE_SERIALIZER_VALIDATION`, `PROFILE_SERIALIZER_SAVE_START`,
  `PROFILE_MEDIA_SAVE_SUCCESS`, `PROFILE_MEDIA_SAVE_FAILURE`,
  `PROFILE_DATABASE_UPDATE_SUCCESS`, `PROFILE_DATABASE_UPDATE_FAILURE`,
  `PROFILE_API_RESPONSE`, avec user_id, méthode, endpoint, nom champ, nom
  fichier, MIME, taille, résultat validation, chemin MEDIA relatif, URL
  retournée, HTTP, erreur/trace.
- Distinction explicite : fichier absent (mise à jour sans photo), mauvais nom
  de champ (`profile_picture` attendu, `request.FILES` non vide → 400),
  MIME non image → 400, fichier vide → 400, taille > 8 Mo → 400, contenu réel
  invalide vérifié par Pillow (`Image.verify`) → 400, échec sauvegarde
  stockage/BDD → 500 avec code `image_save_failed`, réponse explicite.
- Vérification après sauvegarde que le fichier existe dans le stockage et
  taille > 0 (`PROFILE_MEDIA_SAVE_SUCCESS`), sinon 500.
- Ancienne photo supprimée proprement **uniquement si aucun autre profil ne la
  référence**.
- Réponse : `UserSerializer` avec contexte `request` (URL HTTPS).
- Mise à jour uniquement du compte authentifié (`request.user`), jamais d'un
  autre utilisateur (testé).

## Corrections Flutter (`edit_profile_screen.dart`)

- Logs `PROFILE_UPDATE_START`, `PROFILE_IMAGE_SELECTED`,
  `PROFILE_IMAGE_VALIDATED`, `PROFILE_IMAGE_UPLOAD_START`,
  `PROFILE_UPDATE_API_RESPONSE`, `PROFILE_UPDATE_SUCCESS`,
  `PROFILE_UPDATE_FAILURE` (type Dio, statut, corps, message).
- Validation avant envoi (extension jpg/jpeg/png/webp/heic, taille > 0 et
  ≤ 8 Mo), timeout d'envoi/réception 2 min.
- Après succès : profil en cache mis à jour avec la réponse, rafraîchissement
  global (`refreshCurrentUser`), purge `imageCache`, URL retournée par le
  backend utilisée partout (résolution HTTPS via `resolveProfilePictureUrl`).

## Tests

- Backend `users.tests` : **19/19 OK** — photo réelle PNG : 200, fichier dans
  MEDIA, `/auth/user/` renvoie la même URL, mise à jour d'un autre champ
  conserve la photo ; image factice → 400 `image_invalide` sans écraser la
  photo ; mauvais champ `avatar` → 400 ; un autre compte ne modifie pas la
  photo d'un premier compte.
- Flutter : 187 tests OK (à rejouer ci-dessous).
