# Envoi OTP — migration vers l'API Keccel kcl-message (2026-12-19)

## Avant
- URL par défaut `https://sms.keccel.com/api/v2/sms` avec un payload
  `campaignId/routeId/sender/mode/contacts` (ancienne API), dupliqué dans 3
  endroits (OTP connexion, OTP suppression, récupération), aucune validation
  du corps de réponse, message générique `Code OTP envoyé` même en cas
  d'échec, numéro non normalisé de façon fiable.

## Après — nouveau service `users/sms_service.py`
- `POST https://api.keccel.net/kcl-message` (JSON) avec exactement
  `{to, from, message, token}` ; `Content-Type: application/json`.
- `to` normalisé international sans `+` (`2439xxxxxxxx`) à partir de
  `09…`, `9…`, `243…`, `+243…`, `00243…`, espaces/tirets.
- `from` = `settings.SMS_SENDER` (Muhtasari), `token` = `KECCEL_SMS_TOKEN`
  (jamais journalisé ; longueur/absence seulement).
- Réponse considérée envoyée uniquement si HTTP 200 **et**
  `status == "SENT"` ; `messageID` et `description` journalisés et retournés ;
  une réponse `FAILED`/invalide, un timeout ou une erreur réseau sont des
  échecs explicites.
- Logs `[SMS Keccel] vers=243***806 endpoint=… http=… status=SENT
  messageID=… description=…` (numéro masqué, aucun secret).
- Les 3 parcours utilisent ce service unique :
  - `request_otp` : message `Bonjour, votre code OTP est : … (valable 10
    minutes). Ne le partagez avec personne.` ; si l'envoi échoue → **HTTP 503**
    avec message clair (jamais de faux « code envoyé ») ;
  - `request_delete_otp` : idem avec message de suppression ;
  - récupération : même service avec remplacement `#otp#`/`#name#`.
- `resume_backend/settings.py` : `SMS_URL` par défaut
  `https://api.keccel.net/kcl-message`. Le token et l'expéditeur restent
  inchangés.

## DeepSeek
Aucune nouvelle URL/API DeepSeek n'étant fournie dans cette demande, le
service DeepSeek existant (`deepseek_service.py`, `api.deepseek.com`) est
conservé tel quel. Si une nouvelle API DeepSeek doit être alignée, merci de
communiquer ses paramètres comme pour Keccel.

## Tests
- `users.test_sms_service` (4) + `users.tests` (17) : **21/21 OK** — payload
  exact `{to, from, message, token}`, URL officielle, formatage numéro,
  statut `SENT` + `messageID`, réponse non SENT en échec, timeout et token
  absent.

## Déploiement nécessaire
- Fichiers : `users/sms_service.py`, `users/views.py`,
  `users/recovery_views.py`, `resume_backend/settings.py`.
- Production `backend/.env` : mettre `SMS_URL=https://api.keccel.net/kcl-message`
  si une ancienne URL y est définie (le token `KECCEL_SMS_TOKEN` et
  `SMS_SENDER` restent inchangés).

## Déploiement (2026-12-19)

- Backend : `users/sms_service.py`, `users/views.py`, `users/recovery_views.py`,
  `users/serializers.py`, `payments/flexpay_reconciliation.py`,
  `payments/flexpay_integration.py`, `payments/hours_views.py` copiés.
- `backend/settings.py` et `backend/.env` production : `SMS_URL` passée à
  `https://api.keccel.net/kcl-message` (token présent, expéditeur Muhtasari
  inchangés) ; Keccel joignable depuis le VPS (HTTP 200 sur l'endpoint).
- WSGI rechargé, `/api/health/` 200 ; worker Celery redémarré (1 node online).
- PWA **1.1.93+143** live (photo de profil HTTPS + correctifs précédents).
