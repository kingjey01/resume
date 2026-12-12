# Prompt 3 — tranche 2 : récupération de compte et sauvegarde chiffrée

Date : 2026-12-12
Branche : `refonte-modele-public`
Statut : **implémentée et testée localement ; non déployée.**

---

## 1. Code de récupération personnel

### Backend

```
UserProfile.recovery_code_hash          hash PBKDF2 (jamais le code en clair)
UserProfile.recovery_code_created_at
AccountRecovery                         session temporaire de récupération
```

Endpoints :

```
POST /api/auth/recovery-code/          génère/renouvelle et affiche UNE fois
GET  /api/auth/recovery-code/status/   indique si un code existe
POST /api/auth/recovery/verify/        identifiant public + code → jeton 15 min
POST /api/auth/recovery/request-otp/   OTP sur le NOUVEAU numéro (limitée)
POST /api/auth/recovery/relink/        OTP validé → compte rattaché au numéro
```

Règles :

- code au format `XXXX-XXXX-XXXX`, alphabet sans caractères ambigus ;
- stocké haché avec `make_password` (PBKDF2) ;
- tout nouveau code invalide le précédent ;
- jeton de récupération temporaire, haché en base, expirant après 15 minutes ;
- OTP à 6 chiffres, haché, 10 minutes, 5 tentatives maximum ;
- rate limiting réutilisé (`enforce_send_otp_limits`) ;
- refus si le nouveau numéro appartient déjà à un autre compte (formes
  normalisées `0…`, `+243…`, `243…`) ;
- en mode test uniquement, le code OTP est renvoyé pour les tests automatisés ;
- à la fin, de nouveaux jetons JWT sont délivrés.

### Flutter

- `AccountRecoveryScreen` : identifiant public + code, puis nouveau numéro,
  OTP et récupération ; enregistre les jetons et ouvre l'espace personnel.
- Lien « Récupérer mon compte sur un nouveau téléphone » sur l'écran de
  connexion SMS.

---

## 2. Adresse e-mail facultative

- `POST /api/auth/profile/update/` valide le format et l'unicité de l'e-mail.
- Champ facultatif dans `AccountSecurityScreen` ; une adresse vide est acceptée.
- L'e-mail n'est pas encore un canal d'envoi d'OTP : il est stocké comme
  coordonnée de récupération secondaire, sans modifier le flux SMS.

---

## 3. Sauvegarde chiffrée côté application

### Modèle et endpoints

```
EncryptedBackup : user, salt, ciphertext, sha256, size, version, timestamps
GET/PUT/DELETE /api/auth/backup/
```

- Le serveur reçoit un blob **opaque** : sel, chiffré et empreinte SHA-256.
- Taille maximale : 10 Mo.
- L'empreinte est recalculée côté serveur ; toute incohérence est refusée.
- Un utilisateur ne peut lire que sa propre sauvegarde (OneToOne).
- Aucune clé de déchiffrement n'est transmise au serveur.

### Chiffrement Flutter

`lib/services/backup_service.dart` :

- clé AES-256 dérivée du code de récupération par **PBKDF2-HMAC-SHA256**
  (120 000 itérations) avec un sel aléatoire de 16 octets ;
- chiffrement **AES-GCM** avec nonce aléatoire de 12 octets ;
- paquet = nonce + tag d'authentification + chiffré, encodé en base64 ;
- restauration : vérification du tag GCM, puis réinsertion des cours locaux.

`AccountSecurityScreen` (Settings → Sécurité du compte) :

- identifiant public ;
- e-mail facultatif ;
- génération/affichage unique du code de récupération (copie) ;
- sauvegarde chiffrée et restauration avec le code.

### 3bis. Purge des audios personnels

- Nouveau réglage `PERSONAL_AUDIO_PURGE_AFTER_PROCESSING` (activé par défaut).
- Après génération réussie d'un résumé personnel, le fichier audio de la
  session est supprimé et `Session.audio_purged_at` est renseigné.
- Les cours partagés conservent leur audio (lecture publique).
- Les métadonnées de session et le résumé restent disponibles.

Migration : `courses.0037_session_audio_purged_at`.

---

## 4. Fichiers modifiés / créés

Backend :

```
backend/users/models.py                   recovery_code, AccountRecovery, EncryptedBackup
backend/users/recovery_views.py           code, vérification, OTP, relink, backup
backend/users/urls.py                     routes
backend/users/views.py                    validation e-mail
backend/users/migrations/0017_userprofile_recovery_code_created_at_and_more.py
backend/users/test_recovery_backup.py     8 tests
```

Flutter :

```
lib/services/backup_service.dart
lib/services/api_service.dart             méthodes récupération/backup/profil
lib/features/settings/screens/account_security_screen.dart
lib/features/settings/screens/settings_screen.dart
lib/features/auth/screens/account_recovery_screen.dart
lib/features/auth/screens/phone_login_screen.dart
pubspec.yaml / pubspec.lock               dépendance cryptography
```

---

## 5. Tests

```
Backend : 186/186 OK
  (users, courses.tests, test_personal_sync, payments, analytics, notifications)
  + 12 tests archivage/années académiques (exécutés séparément) : OK

Scénarios récupération :
  - génération et statut du code ;
  - code invalide refusé ;
  - parcours complet nouvelle carte SIM → OTP → relink → JWT ;
  - numéro déjà utilisé refusé (409).

Scénarios sauvegarde :
  - upload/lecture du blob chiffré ;
  - empreinte SHA-256 invalide refusée ;
  - isolation entre utilisateurs ;
  - suppression.

Flutter : 151/151 OK.
flutter analyze (nouveaux fichiers) : 0 erreur.
```

---

## 6. Limites restantes

1. **Contenus serveur en clair** : les transcriptions et résumés sont encore
   stockés en clair dans la base Django. La décision « le serveur ne conserve
   pas ces contenus en clair » n'est donc pas encore satisfaite. Le chiffrement
   actuel couvre la **sauvegarde**, pas le stockage de traitement.
2. **Sauvegarde partielle** : seuls les cours locaux sont sauvegardés. Les
   résumés, transcriptions, QCM et tentatives doivent être ajoutés au format
   de sauvegarde.
3. **Purge des audios** : implémentée pour les cours personnels
   (`PERSONAL_AUDIO_PURGE_AFTER_PROCESSING`) ; la politique de rétention des
   cours partagés reste à définir.
4. **E-mail secondaire** : stocké et validé, mais aucun OTP par e-mail.
5. **SQLite Web** : toujours le repli SharedPreferences.
6. **Interface de conflits** de synchronisation : non développée.
7. **Tests Flutter** : 151/151 OK.

---

## 7. Conclusion

Le parcours de récupération de compte et la sauvegarde chiffrée opaque sont
opérationnels côté backend et disposent d'une interface Flutter. La clé ne
quitte jamais l'appareil ; le serveur ne peut pas lire la sauvegarde.

Avant déploiement, il reste indispensable de traiter le stockage serveur en
clair des transcriptions/résumés et de compléter la sauvegarde avec les
résumés/QCM, conformément aux décisions validées.
