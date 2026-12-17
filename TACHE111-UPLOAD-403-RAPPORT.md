# Upload audio — erreur affichée comme réseau (2026-12-17)

## Cause exacte

Les logs d'accès Apache de production montrent trois requêtes
`POST /api/courses/sessions/upload-audio/` en **403** (et non une panne
réseau) aux heures des tentatives. Le corps de la réponse (784 octets) est le
refus de quota/crédits renvoyé par `reserver_generation` avant création de la
session : l'audio était supprimé et aucune session créée (d'où l'absence de
traitement et de log applicatif — un 403 métier n'était pas journalisé).

Côté Flutter, `ApiService.getErrorMessage` renvoyait d'abord le message brut
Dio pour certaines erreurs, et `uploadAudio` convertissait la `DioException`
403 en `ApiExceptionType.unknown` : le vrai motif (crédits insuffisants /
période d'essai terminée) était masqué et affiché comme une erreur générique
réseau.

## Corrections

- `ApiService.getErrorMessage` : passe systématiquement par
  `ApiException.fromDioException` et, pour un 403 JSON, remonte le message
  métier `error`/`detail`/`message`.
- `uploadAudio` : une `DioException` conserve son type et son message mappés
  (403 = affichage du message serveur, plus « erreur réseau »).
- Backend `summary_quota` : pour les comptes sans solde ni abonnement, message
  explicite « Crédits d'heures insuffisants : achetez un forfait d'heures dans
  Résumé → Forfaits d'heures » (les messages historiques d'essai sont
  conservés).
- Backend `views.py` : tout refus d'upload pour quota/crédits est journalisé
  (`logger.warning` avec utilisateur, raison et message, sans secret).
- Rappel du fonctionnement : chaque nouveau compte reçoit 30 min d'essai ;
  un audio plus long que le solde disponible est refusé (403) jusqu'à l'achat
  d'un forfait ; un fichier reste limité à 3 h.

## Tests

- Flutter : 184/184 OK, analyse sans erreur.
- Backend `payments.test_hours` + `courses.test_summary_quota` : 17/17 OK.

## Déploiement 1.1.83 (2026-12-18)

- Backend : `courses/summary_quota.py`, `courses/views.py` copiés ; WSGI
  rechargé, `/api/health/` 200.
- PWA **1.1.83+133** live (`version.json` vérifié, accueil 200).
