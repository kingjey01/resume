# Diagnostic production — logs structurés et constats (2026-12-20)

## Constats dans les logs production (`/usr/local/apache/logs/error_log`)

- **Paiement #28** (user 46, Forfait 3 heures, 1500 CDF) : callback reçu à
  11:09:07, `[FlexPay][callback] trouvé purchase=28` (merchant_ref, order et
  callback_ref corrects), vérification Check API → `pending` (statut 2),
  `suivi programmé purchase=28` → **purchase #28 `completed`, transaction
  `purchase` +10 800 s (3 h) enregistrée**. Le callback, la vérification et le
  crédit fonctionnent.
- **Achats #24, #26, #27** (user 43) : `failed` sur callback FlexPay
  `code=1` explicite (échec opérateur : « Échec signalé par callback
  FlexPay (code 1) »). Aucun débit, aucun crédit — comportement correct.
- **Photo profil** : dernier `PUT /api/auth/profile/update/` (user 43,
  11:39) → 200, fichier `profile_4USMZ5I.jpg` créé dans
  `media/profile_pictures/` et enregistré en base (profil user 43). Les
  uploads réussissent côté serveur ; le problème d'affichage/sauvegarde
  intermittent doit être tracé par les logs `PROFILE_*`.
- **Logs `PROFILE_*` invisibles** : la configuration LOGGING de production
  avait un handler `console` au niveau `ERROR` et aucun logger `users`/
  `payments` à INFO → les `logger.info` structurés étaient filtrés (seuls les
  `print()` apparaissaient). Corrigé : handler `console` INFO, loggers
  `users` (INFO), `payments` (INFO). Les anchors `PROFILE_API_REQUEST_RECEIVED`,
  `PROFILE_IMAGE_FILE_RECEIVED`, `PROFILE_SERIALIZER_VALIDATION`,
  `PROFILE_MEDIA_SAVE_SUCCESS/FAILURE`, `PROFILE_DATABASE_UPDATE_SUCCESS/FAILURE`,
  `[FlexPay][check]`, `[SMS Keccel]` seront désormais dans
  `/usr/local/apache/logs/error_log`.

## Commandes locales pour superviser

Backend :
```powershell
cd C:\Users\USER\Documents\MUHTHASARI+\resume\backend
.\env\Scripts\python.exe manage.py runserver 127.0.0.1:8000 --noreload
```
Tunnel (nouvelle URL à chaque lancement) :
```powershell
& "$env:USERPROFILE\cloudflared.exe" tunnel --url http://127.0.0.1:8000 --protocol http2 --edge-ip-version 4
```
Web local pointé sur le tunnel (remplacer l'URL) :
```powershell
cd C:\Users\USER\Documents\MUHTHASARI+\resume
flutter run -d web-server --web-hostname 127.0.0.1 --web-port 8080 --dart-define=API_BASE_URL=https://<NOUVELLE-URL>.trycloudflare.com/api
```
Ou build + serveur statique :
```powershell
flutter build web --release --dart-define=API_BASE_URL=https://<NOUVELLE-URL>.trycloudflare.com/api
cd build\web; python -m http.server 8081 --bind 127.0.0.1
```
Les logs du backend local (PROFILE_*, FlexPay, SMS) s'affichent dans le
terminal `runserver`.

## Déploiement LOGGING production (2026-12-20)

- `backend/settings.py` production sauvegardé
  (`settings.py.bak_logging_*`) puis patché : handler `console` niveau `INFO`,
  loggers `users` et `payments` niveau `INFO` (propagate False).
- Vérifié : `PROFILE_LOG_TEST users INFO actif` et
  `[FlexPay][check] LOG_TEST payments INFO actif` émis ; WSGI rechargé,
  `/api/health/` 200.
- Les anchors `PROFILE_*`, `[FlexPay][check]`, `[SMS Keccel]` sont désormais
  écrits dans `/usr/local/apache/logs/error_log`.
