# E2EE — étape 2 : enveloppe de clé et activation

Date : 2026-12-12
Statut : **implémentée et testée localement ; non déployée.**

Périmètre : publication et récupération de l'UMK emballée, activation,
multi-appareils. Aucun pipeline IA, paiement ou donnée existante modifié.

> Les fichiers `backend/security/*` et `docs/e2ee/*` apparus parallèlement dans
> l'arbre de travail n'ont pas été utilisés, modifiés ni commités.

---

## 1. Modèle serveur

`users.UserKeyEnvelope` (migration `users.0018`) :

```
user (OneToOne)
owner_public_id
key_version
format = "muhtasari-e2ee-key-v1"
kdf (JSON : name, memory_kib, iterations, parallelism, salt)
wrapped_umk (base64, 48 octets = 32 + tag GCM)
wrap_nonce (base64, 12 octets)
verifier_hash (SHA-256 hex)
activated_at
created_at / updated_at
```

Le serveur ne stocke **aucune clé en clair** : uniquement l'enveloppe et une
preuve de possession irréversible.

---

## 2. Endpoints

```
GET /api/auth/e2ee/key/   → {exists:false} ou enveloppe complète
PUT /api/auth/e2ee/key/   → publie / met à jour l'enveloppe
```

### Validations serveur

- authentification obligatoire ;
- format exact `muhtasari-e2ee-key-v1` ;
- `owner_public_id` identique à l'identifiant public du compte ;
- `key_version` entier ≥ 1 ;
- KDF : Argon2id uniquement, `memory_kib` 16 384–262 144,
  `iterations` 1–10, `parallelism` 1–8, sel base64 de 16 octets ;
- `wrapped_umk` base64 de 48 octets ;
- `wrap_nonce` base64 de 12 octets ;
- `verifier_hash` SHA-256 hexadécimal de 64 caractères.

### Version et rotation

- version inférieure à celle publiée → **409** ;
- même version avec un contenu différent → **409** ;
- même version avec un contenu identique → **200 idempotent** ;
- version supérieure → remplacement, nouvelle clé active ;
- `activated_at` renseigné à la première publication.

---

## 3. Preuve de possession (verifier)

```
verifier_hash = SHA-256("muhtasari-e2ee-verifier-v1|" + UMK)
```

- Permet à un nouvel appareil de vérifier que le secret dérive bien la bonne
  UMK, sans jamais envoyer l'UMK au serveur.
- L'UMK fait 256 bits : le hash n'est pas inversible et ne permet pas de la
  retrouver.
- Testé de façon identique en Dart et en Python via les vecteurs communs.

---

## 4. Secret de récupération 160 bits

- Génération : 20 octets aléatoires → 32 caractères Base32 → 8 groupes de 4.
- Normalisation serveur : majuscules, suppression des séparateurs.
- Le hash stocké porte sur le code normalisé.
- **Compatibilité** : les anciens codes 60 bits restent acceptés jusqu'à leur
  régénération (double essai : code brut et code normalisé).
- Tests mis à jour : format 8 groupes, code erroné refusé.

---

## 5. Client Flutter

`lib/services/e2ee/e2ee_key_service.dart` :

- `activer(secret)` : génère l'UMK, l'emballe, calcule le verifier, publie,
  stocke l'UMK dans le stockage sécurisé de l'appareil ;
- `deverrouiller(secret)` : récupère l'enveloppe, dérive la KEK, déballe l'UMK,
  vérifie le verifier, stocke localement ;
- `estActiveSurServeur()`, `aUneCleLocale()`, `oublierCleLocale()`.

`StorageService` : ajout de `writeSecure/readSecure/deleteSecure`
(Keychain/Keystore sur mobile, SharedPreferences sur Web — limite documentée).

`AccountSecurityScreen` : nouvelle carte « Chiffrement de bout en bout » avec
état Actif/Inactif, bouton d'activation (utilise le code de récupération) et
bouton de déverrouillage sur un appareil sans clé locale.

### Parcours multi-appareils

1. Nouvel appareil : identifiant public + secret + OTP (étape déjà livrée).
2. `GET /api/auth/e2ee/key/`.
3. Dérivation KEK, déballage UMK, vérification du verifier.
4. UMK stockée dans le stockage sécurisé local.
5. Les futurs blobs peuvent être déchiffrés sur cet appareil.

---

## 6. Fichiers

Backend :

```
backend/users/models.py                              UserKeyEnvelope
backend/users/e2ee_views.py                          endpoints + validations
backend/users/urls.py                                route /auth/e2ee/key/
backend/users/recovery_views.py                      secret 160 bits + verifier
backend/users/test_recovery_backup.py                tests mis à jour
backend/users/test_e2ee_step2.py                     13 tests
backend/users/migrations/0018_userkeyenvelope.py
```

Flutter :

```
lib/services/e2ee/e2ee_key_service.dart
lib/services/storage_service.dart                    stockage sécurisé générique
lib/services/api_service.dart                        get/put enveloppe
lib/features/settings/screens/account_security_screen.dart  activation
test/e2ee_vectors_test.dart                          + verifier
```

Vecteurs :

```
test/fixtures/e2ee_vectors.json                      verifier_hash ajouté
backend/e2ee/generate_vectors.py
backend/e2ee/test_e2ee.py
```

---

## 7. Tests

```
users (complet) ......................... 37/37 OK
  dont KeyEnvelopeTests ................. 13/13 OK
  dont récupération/sauvegarde .......... 8/8 OK
Vecteurs Python ......................... 9/9 OK
Vecteurs Dart ........................... 9/9 OK
Flutter (suite complète) ................ 160/160 OK
manage.py check ......................... OK
makemigrations --check .................. aucune modification
```

Scénarios couverts :

- publication et lecture de l'enveloppe ;
- absence de clé en clair en base ;
- récupération de la même UMK sur un second appareil ;
- mauvais identifiant public, format inconnu, base64/longueurs invalides,
  KDF hors bornes ;
- version inférieure ou contenu différent → 409 ;
- idempotence de la même version ;
- rotation vers une version supérieure ;
- isolation entre utilisateurs ;
- authentification obligatoire ;
- verifier identique Dart/Python.

---

## 8. Limites et points d'attention

1. **Stockage local de l'UMK** : sécurisé sur mobile, mais le repli Web utilise
   SharedPreferences. Une protection Web (WebCrypto non extractible) reste à
   concevoir.
2. **Rotation complète** : l'étape 2 publie une nouvelle enveloppe, mais le
   ré-emballage des CEK existantes appartient à l'étape 3/4.
3. **Révocation d'appareil** : la rotation d'UMK invalidera les anciennes
   enveloppes, mais les jetons JWT et le cache local doivent être purgés côté
   appareil révoqué.
4. **Perte du secret** : toujours irrécupérable ; l'avertissement UI doit être
   renforcé avant activation en masse.
5. **Aucune donnée existante** n'a été migrée ni supprimée.

---

## 9. Arrêt de l'étape 2

Aucun déploiement, aucune migration appliquée en production, aucun commit.
En attente de validation pour l'étape 3 (blobs de contenus chiffrés, sync
push/pull et preuve que le serveur ne peut pas déchiffrer).
