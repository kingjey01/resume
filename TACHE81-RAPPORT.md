# Upload audio PWA/Android/iOS — rapport

Date : 2026-12-15

## Cause exacte

- Les logs Apache montrent : `POST /api/courses/sessions/upload-audio/ → 403`
  avec une réponse de **47 octets**, ce qui correspond exactement à
  `{"error":"Vous n'avez pas accès à ce cours."}` (45 caractères + accents UTF-8).
  Ce n'était donc pas une erreur réseau.
- Le cours personnel vit désormais dans SQLite. L'écran d'enregistrement
  envoyait encore `course_id` pour un cours dont `clientId`/`serverId` étaient
  absents en mémoire (brouillon restauré, ancien cours, sélection locale) :
  l'identifiant SQLite local partait comme identifiant Django et ne désignait
  pas un cours possédé par le compte → 403.
- Le message 403 générique était ensuite affiché comme erreur de connexion
  (« Erreur de connexion réseau ») par le mapping d'exception.

## Corrections

- `record_audio_screen.dart` : avant l'envoi, résolution du cours local dans
  SQLite (`local_id`, `server_id` ou nom) ; envoi de
  `local_course_client_id` + `local_course_nom` pour tout cours personnel,
  sans `course_id` local. Même code pour PWA, Android et iOS.
- `courses/views.py` : `local_course_client_id` est prioritaire sur un
  `course_id` éventuel ; le cours temporaire est retrouvé/créé pour le compte
  propriétaire.
- `api_service.dart` : si une réponse HTTP est reçue (403/400/413/5xx), elle
  est convertie avec son vrai statut et son message serveur, plus jamais en
  « Erreur de connexion réseau ».
- `api_exception.dart` : pour 403, le message `error`/`detail` du serveur est
  conservé.
- Progression, brouillons conservés, reprise idempotente et prévention des
  doublons restent inchangés (même clé d'idempotence à chaque tentative).

## Tests

- Backend : **254/254 OK** ; test upload local étendu avec un `course_id`
  invalide (`999999`) pour vérifier la priorité du `local_course_client_id`.
- Flutter : **175/175 OK**, dont 2 tests de mapping d'erreur 403/réseau et
  le test isolation.
- Upload réel avec fichier M4A + transcription Deepgram réelle : non exécuté
  depuis cet environnement (pas de session utilisateur réelle) ; le parcours
  serveur (création session + déclenchement Celery) est couvert par les tests
  et les logs de production à vérifier après nouvel essai.

## Déploiement

- Backend `courses/views.py` + PWA à publier (version 1.1.55+105).
