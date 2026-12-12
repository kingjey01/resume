# E2EE — étape 3 : blobs chiffrés et synchronisation

Date : 2026-12-12
Statut : **implémentée et testée localement ; non déployée.**

Objectif : stocker et synchroniser des contenus personnels chiffrés sans que le
serveur puisse les lire. Aucune donnée existante, aucun pipeline IA, aucun
paiement et aucune migration de contenu métier.

> Les fichiers `backend/security/*` et `docs/e2ee/*` apparus parallèlement
> n'ont pas été utilisés ni modifiés.

---

## 1. Modèle serveur

`users.EncryptedContent` (migration `users.0019`) :

```
user, content_id (UUID), kind (summary|transcription|exercise|attempt)
format, key_version
nonce, ciphertext, wrapped_cek, wrap_nonce
sha256 (calculé par le serveur sur le chiffré)
size, client_updated_at, deleted
created_at, updated_at
unique(user, content_id)
```

Aucun champ ne contient de texte clair. Le serveur ne détient ni UMK ni KEK.

---

## 2. Endpoints

```
POST /api/auth/e2ee/content/push/       upsert / delete par lot (max 100)
GET  /api/auth/e2ee/content/pull/       blobs modifiés depuis `since`
GET  /api/auth/e2ee/content/<uuid>/     un blob non supprimé
```

### Validations

- propriétaire authentifié, isolation stricte par `user` ;
- `content_id` UUID, `kind` parmi les quatre types autorisés ;
- format exact `muhtasari-e2ee-content-v1` ;
- `key_version` ≥ 1 ;
- `nonce` et `wrap_nonce` base64 de 12 octets ;
- `wrapped_cek` base64 de 48 octets ;
- ciphertext base64 valide, entre 16 octets et **2 Mo** ;
- `sha256` recalculé côté serveur sur le chiffré ;
- aucune tentative de déchiffrement côté serveur.

### Version et conflits

- version inférieure à celle du serveur → `conflict` avec l'état serveur ;
- même version avec un contenu identique → `applied` idempotent ;
- même version avec un contenu différent → `conflict` ;
- version supérieure → remplacement ;
- suppression → tombstone (`deleted=1`, champs chiffrés vidés), propagée au
  prochain `pull`.

---

## 3. Client Flutter

`lib/services/e2ee/e2ee_content_service.dart` :

- `sauvegarder(kind, plaintext)` : exige une UMK déverrouillée, chiffre avec
  une CEK, stocke le blob localement puis synchronise ;
- `lister()` / `lire()` : déchiffrement local uniquement ;
- `supprimer()` : tombstone local + push ;
- `sync()` : push des blobs modifiés, pull depuis le dernier horodatage
  serveur, application des suppressions et des conflits (le serveur gagne et
  l'état serveur est réappliqué).

Stockage local :

```
SQLite mobile : table e2ee_contents
  content_id, kind, key_version, blob (JSON), updated_at, dirty, deleted
Web : même interface, repli SharedPreferences
```

Le serveur ne reçoit jamais les termes de recherche ni le texte.

---

## 4. Preuves de sécurité testées

- **Aucun texte clair en base** : le contenu connu (`« Résumé confidentiel »`)
  n'apparaît dans aucun champ du modèle.
- **Le serveur ne peut pas déchiffrer** : sans UMK, toute tentative de
  déchiffrement lève une erreur.
- **Intégrité** : le `sha256` serveur correspond au chiffré ; altérer le
  ciphertext, la CEK emballée ou l'AAD fait échouer GCM côté client.
- **Isolation** : un second utilisateur ne voit ni ne lit le blob du premier.
- **Idempotence** : rejouer le même push ne crée pas de doublon.
- **Conflits de version** : version inférieure ou contenu différent refusés.
- **Suppression** : le tombstone est propagé et le détail renvoie 404.

---

## 5. Fichiers

Backend :

```
backend/users/models.py                         EncryptedContent
backend/users/e2ee_views.py                     push / pull / detail
backend/users/urls.py                           routes /auth/e2ee/content/*
backend/users/test_e2ee_step3.py                14 tests
backend/users/migrations/0019_encryptedcontent_and_more.py
```

Flutter :

```
lib/services/e2ee/e2ee_content_service.dart
lib/services/api_service.dart                   push/pull/detail
lib/services/local_db/local_db_io.dart          table e2ee_contents
lib/services/local_db/local_db_web.dart
lib/services/local_db/local_db_stub.dart
```

---

## 6. Tests

```
users (complet) ......................... 51/51 OK
  dont EncryptedContentTests ............ 14/14 OK
  dont KeyEnvelopeTests ................. 13/13 OK
Vecteurs Python ......................... 9/9 OK
Vecteurs Dart ........................... 9/9 OK
Flutter (suite complète) ................ 160/160 OK
manage.py check ......................... OK
makemigrations --check .................. aucune modification
```

---

## 7. Limites

1. **Taille** : 2 Mo par blob ; les très longues transcriptions devront être
   découpées en plusieurs blobs.
2. **Rotation de clé** : un blob porte sa `key_version`, mais le ré-emballage
   des CEK existantes après rotation d'UMK reste à automatiser.
3. **Interface** : le service est disponible, mais aucun écran ne l'utilise
   encore ; l'intégration aux résumés/QCM personnels est l'étape 4.
4. **Web** : stockage local de repli, pas encore SQLite/WASM.
5. **Recherche locale** : non encore branchée sur ces blobs.
6. **Aucune migration** des contenus existants en clair.

---

## 8. Arrêt de l'étape 3

Aucun commit, aucun déploiement, aucune donnée modifiée. En attente de
validation pour l'étape 4 (pipeline personnel : génération → canal éphémère →
chiffrement client → blob, et purge des temporaires).
