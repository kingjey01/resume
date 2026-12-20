# Photo de profil enregistrée mais invisible côté Flutter — cause CORS (2026-12-20)

## Cause exacte

Le backend enregistre bien la photo (`PROFILE_DATABASE_UPDATE_SUCCESS
user_id=43 photo_bdd=profile_pictures/profile_JiYbc7M.jpg`), mais l'URL
renvoyée pointait vers Apache `/media/profile_pictures/...`. Vérification :
`curl -H "Origin: https://app.muhtasari.com" .../media/...` → aucun en-tête
`Access-Control-Allow-Origin`. Flutter Web (CanvasKit) charge les images via
XHR : le navigateur bloquait la photo cross-origin (app.muhtasari.com →
resumecours.gestionhospitaliare.site) sans erreur visible → l'ancienne photo
/ rien ne s'affichait.

## Correction

- Nouvelle route API publique `GET /api/auth/profile-picture/<user_id>/`
  (`users/views.py`, `users/urls.py`) : sert le fichier image avec
  `Content-Type` correct, `Cache-Control` court et les en-têtes CORS ajoutés
  par le middleware Django (l'API est CORS-ouverte pour la PWA).
- `UserProfileSerializer.profile_picture` renvoie désormais l'URL de cette
  route (`/api/auth/profile-picture/<id>/`, absolue HTTPS avec contexte de
  requête, relative sinon) — plus jamais `/media/`.
- Aucun changement Flutter nécessaire : `resolveProfilePictureUrl` accepte
  déjà cette URL absolue HTTPS.
- Log `PROFILE_PICTURE_SERVED user_id=… fichier=…` à chaque affichage.

## Paiement local (rapport utilisateur)

Les logs locaux montrent `callback_url=https://transaction-laundry-dicke-fitting.trycloudflare.com/api/flexpay-callback/`
(le tunnel est bien utilisé) mais FlexPay répond HTTP 200 **corps vide**
(`code=None`, `orderNumber=None`) pour tous les essais locaux #4, #5, #6.
Le token FlexPay local est valide (testé sur Check API : réponse `code=0`
sur une transaction connue). Le champ `phone_prefix` est désormais journalisé
pour identifier le préfixe utilisé ; le corps vide vient du numéro/préfixe
refusé par FlexPay (ex. `098…`), pas du tunnel ni du code.

## Tests

- `users.tests.ProfilePicturePersistenceTest` : **4/4 OK**, dont
  `test_photo_servie_par_api_avec_cors` (URL `/api/auth/profile-picture/`,
  GET 200 `image/png`, en-tête `Access-Control-Allow-Origin` présent).

## Déploiement nécessaire

- `users/views.py`, `users/urls.py`, `users/serializers.py`,
  `payments/hours_views.py` (log préfixe téléphone). Aucune migration.
  Rechargement WSGI.

## Déploiement (2026-12-20)

- Backend : `users/views.py`, `users/urls.py`, `users/serializers.py`,
  `payments/hours_views.py` copiés ; WSGI rechargé, `/api/health/` 200.
- Vérifié en production : `GET /api/auth/profile-picture/43/` avec
  `Origin: https://app.muhtasari.com` → 200, `Content-Type: image/jpeg`,
  `Content-Length: 49301`, `access-control-allow-origin: https://app.muhtasari.com`.
- Backend local redémarré sur 8000 avec le même code.
