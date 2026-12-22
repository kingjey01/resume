# Import audio sans vidéo + cache profil par compte (2026-12-22)

## 1. Restriction des importations audio (refus de toute vidéo)

### Flutter
- `record_audio_screen.dart` : `mp4` retiré des extensions proposées par le
  sélecteur (`webm` audio ajouté) ; seuls les formats audio restent proposés.
- Nouveau `lib/services/audio_file_validator.dart` : validation du **contenu
  réel** avant tout import/téléversement :
  - refuse MIME `video/*`, extensions vidéo (MP4, MOV, AVI, MKV, FLV, WMV,
    M4V, 3GP, TS, OGV, MPG…), conteneur AVI (`RIFF…AVI `), piste vidéo dans un
    conteneur ISO BMFF (MP4/MOV/M4A : handler `vide` dans `hdlr`) et piste
    vidéo WebM/MKV (`V_VP`, `V_AV`, `V_MPEG`…) ;
  - accepte MP3, WAV, M4A, OGG/Opus, WebM audio-only, etc. ;
  - un fichier vidéo renommé en `.mp3` est refusé par le contenu ;
  - message exact : « Ce fichier vidéo n'est pas accepté. Veuillez sélectionner
    un fichier audio. » ; aucun brouillon ni téléversement n'est créé.

### Backend
- Nouveau `courses/audio_validation.py` : validation du fichier reçu
  (échantillon début+fin, MIME, extension, signatures AVI/ISO BMFF/EBML,
  handler vidéo, piste vidéo via `ffprobe` si disponible) exécutée **avant**
  création du cours/session, avant quota et avant Celery.
- `upload_audio_session` et `generate_summary_from_audio` renvoient HTTP 400
  `{code: 'video_not_allowed', error: …}` ; aucune session/cours créé, rien
  envoyé à Deepgram ; logs `Upload refusé (video) user=… fichier=…`.
- Formats audio acceptés inchangés (MP3, WAV, M4A, OGG, WebM audio…).
- Tests `courses.test_audio_validation` : **5/5 OK** (MP3/WAV/M4A/WebM audio
  acceptés ; MP4/MOV/AVI/MKV/WebM vidéo refusés ; vidéo renommée `.mp3`
  refusée ; MIME vidéo refusé ; API upload vidéo/renommée → 400
  `video_not_allowed`, 0 session créée).

## 2. Cache du profil utilisateur (validation + ETag + isolation)

### Backend (`users/profile_cache.py`, `users/signals.py`, `users/apps.py`)
- Cache serveur **par utilisateur** (`profile_api_v1_u<id>`, TTL 300 s) du
  sérialiseur profil ; invalidation ciblée par signaux `post_save`/
  `post_delete` sur `UserProfile` et `User` (et après mise à jour du profil).
- **ETag** calculé sur les données ; `If-None-Match` → **304 Not Modified**
  sans re-sérialisation ; en-têtes `Cache-Control: private, no-cache`,
  `Vary: Authorization`.
- `/auth/user/`, `/auth/profile/` utilisent ce cache ; `/auth/profile/update/`
  invalide puis repeuple avec les nouvelles valeurs et renvoie le profil à
  jour.
- Disjoncteur si le cache est indisponible (aucune attente répétée).
- Tests `users.tests.ProfileCacheETagTests` : 200 + ETag, 304 sur
  If-None-Match, ETag différent par compte, invalidation après modification.

### Flutter (`profile_cache_store.dart`, `api_service.dart`, `profile_section.dart`, `edit_profile_screen.dart`)
- `ProfileCacheStore` : cache SharedPreferences **clé par identifiant
  utilisateur** (`profile_cache_v2_u_<id>`), avec ETag et date ; `loadActive`
  pour le compte actif ; jamais utilisé comme identité/autorisation (le
  propriétaire vient du jeton JWT).
- `ApiService.getUserProfile` : envoie `If-None-Match` si ETag en cache,
  accepte `304` (réutilise le cache), enregistre le nouveau profil + ETag sur
  `200`. En cas de panne réseau/5xx : retourne le dernier profil valide du
  compte (jamais sur 401/403). Requête conditionnelle : pas de rechargement
  complet inutile.
- `ProfileSection` : affichage immédiat du cache du compte actif pendant la
  revalidation réseau.
- `edit_profile_screen.dart` : après mise à jour réussie, remplace le cache
  du compte par la réponse API (photo/nom à jour) + `refreshCurrentUser` +
  purge `imageCache`.
- Test `profile_cache_store_test.dart` : isolation A/B, ETag conservé,
  `loadActive` suit le compte actif, suppression ciblée.
- Flutter complet : **191/191 OK**.

## Déploiement nécessaire

- Backend : `users/profile_cache.py`, `users/signals.py`, `users/apps.py`,
  `users/views.py`, `courses/audio_validation.py`, `courses/views.py`.
- PWA **1.1.97+147**.
- Aucune migration.
