# Format cryptographique E2EE v1 — Muhtasari+

Date : 2026-12-12
Étape : **1 — format, primitives, vecteurs et limites.** Aucune donnée, aucun
modèle métier, aucune migration, aucun paiement et aucun pipeline IA n'a été
modifié.

---

## 1. Décisions validées

| Élément | Valeur |
|---|---|
| Périmètre | Contenus **personnels** uniquement ; catalogue partagé CP hors E2EE |
| Secret de récupération | **160 bits** : 8 groupes de 4 caractères Base32 (32 caractères) |
| Dérivation | **Argon2id**, 64 MiB, 3 itérations, 1 parallélisme, sel 16 octets |
| Chiffrement des contenus | **AES-256-GCM** |
| Emballage des clés | **AES-256-GCM** avec AAD |
| Clés | UMK aléatoire 256 bits ; CEK aléatoire 256 bits par contenu |
| Canal IA (étape ultérieure) | X25519 + HKDF-SHA256 + AES-GCM, clé éphémère, anti-rejeu |
| Bibliothèques | Dart `cryptography` 2.9.0 ; Python `cryptography` 50.0.2 |

Justification :

- AES-GCM est un AEAD standard, authentifié, disponible dans les deux
  bibliothèques et accéléré nativement.
- Argon2id est la recommandation RFC 9106 pour la dérivation de clé à partir
  d'un secret mémorisable ; 64 MiB / 3 passages est un compromis raisonnable,
  à valider sur appareils modestes.
- Une CEK par contenu permet de faire tourner l'UMK sans rechiffrer tous les
  contenus : seules les CEK sont ré-emballées.
- 160 bits de secret rendent l'attaque hors ligne de l'enveloppe UMK
  computationnellement hors de portée, même avec un KDF modéré.

---

## 2. Formats versionnés

Tous les formats portent un champ `format` explicite. Toute évolution
incompatible incrémente `-v2` ; le serveur et le client doivent refuser un
format inconnu.

### 2.1 Enveloppe de clé (`muhtasari-e2ee-key-v1`)

```json
{
  "format": "muhtasari-e2ee-key-v1",
  "owner_public_id": "XS4F2K",
  "key_version": 1,
  "kdf": {
    "name": "argon2id",
    "memory_kib": 65536,
    "iterations": 3,
    "parallelism": 1,
    "salt": "<base64, 16 octets>"
  },
  "wrapped_umk": "<base64>",
  "wrap_nonce": "<base64, 12 octets>"
}
```

AAD d'emballage :

```
muhtasari-e2ee-key-v1|<owner_public_id>|<key_version>
```

### 2.2 Blob de contenu (`muhtasari-e2ee-content-v1`)

```json
{
  "format": "muhtasari-e2ee-content-v1",
  "content_id": "<uuid>",
  "kind": "summary | transcription | exercise | attempt",
  "owner_public_id": "XS4F2K",
  "key_version": 1,
  "nonce": "<base64, 12 octets>",
  "ciphertext": "<base64, ciphertext || tag>",
  "wrapped_cek": "<base64>",
  "wrap_nonce": "<base64, 12 octets>"
}
```

AAD de chiffrement :

```
muhtasari-e2ee-content-v1|<content_id>|<kind>|<key_version>
```

AAD d'emballage de la CEK :

```
muhtasari-e2ee-wrap-v1|<content_id>|<kind>|<key_version>
```

Toute modification de `content_id`, `kind`, `key_version` ou du propriétaire
invalide le déchiffrement. Le serveur stocke ces champs mais ne peut pas
modifier le contenu sans être détecté.

---

## 3. Génération des clés

### 3.1 Secret de récupération

- 20 octets aléatoires (`secrets.token_bytes(20)` / `Random.secure()`).
- Encodage Base32 RFC 4648, sans padding : 32 caractères.
- Affichage par groupes de 4 : `ABCD-EFGH-JKLM-NPQR-STUV-WXYZ-2345-67AB`.
- Normalisation : majuscules, suppression des séparateurs, validation stricte
  de l'alphabet (`A-Z2-7`) et de la longueur (32).
- **160 bits d'entropie.**

L'OTP n'est jamais utilisé comme clé de déchiffrement. Il ne sert qu'à prouver
la possession du nouveau numéro lors de la récupération du compte.

### 3.2 KEK

```
KEK = Argon2id(secret_normalisé, sel, memory=64 MiB, t=3, p=1, len=32)
```

Les paramètres sont stockés dans l'enveloppe et versionnés. Un changement de
paramètres crée une nouvelle enveloppe, sans invalider les anciennes tant que
la migration n'est pas terminée.

### 3.3 UMK et CEK

- UMK : 32 octets aléatoires, générée sur l'appareil, jamais transmise en clair.
- CEK : 32 octets aléatoires par contenu, emballée par l'UMK.
- Nonces : 12 octets aléatoires à chaque chiffrement ; jamais réutilisés avec
  la même clé.

---

## 4. Vecteurs de test communs

Fichier : [`test/fixtures/e2ee_vectors.json`](../test/fixtures/e2ee_vectors.json)

Contenu :

- secret de récupération fixe et sa forme normalisée ;
- sel Argon2id fixe, paramètres, KEK attendue en hexadécimal ;
- UMK fixe et enveloppe attendue ;
- contenu `summary` fixe : CEK, nonces, AAD, ciphertext et CEK emballée ;
- tests négatifs : contenu altéré, mauvaise clé, mauvais secret, AAD modifié.

Ces valeurs sont **publiques** et ne doivent jamais être utilisées en
production. Elles servent à prouver que Dart et Python produisent exactement
les mêmes octets.

### Résultats

```
Python (unittest) : 8/8 OK
Dart (flutter test) : 8/8 OK
```

Les deux implémentations retrouvent la même KEK, la même UMK, le même
ciphertext et la même CEK emballée. Les tests négatifs échouent correctement
avec `E2EEError` / `E2eeException`.

---

## 5. Fichiers livrés à l'étape 1

```
backend/e2ee/__init__.py
backend/e2ee/core.py              primitives Python (référence)
backend/e2ee/generate_vectors.py  génération des vecteurs
backend/e2ee/test_e2ee.py         8 tests Python
lib/services/e2ee/e2ee_core.dart  primitives Dart
test/e2ee_vectors_test.dart       8 tests Dart
test/fixtures/e2ee_vectors.json   vecteurs communs
E2EE-FORMAT-v1.md                 ce document
ARCHITECTURE-E2EE-MUHTASARI.md    architecture générale (entropie corrigée)
```

Aucun de ces fichiers n'est branché sur Django, SQLite, les modèles, les
paiements ou le pipeline audio. Ils sont autonomes et testables isolément.

---

## 6. Limites du modèle de sécurité

1. **Traitement IA** : Soniox, DeepSeek et le worker Celery voient le texte en
   clair pendant le traitement. L'E2EE ne couvre pas cette fenêtre. Le canal
   X25519 éphémère et la purge ne seront implémentés qu'à une étape ultérieure
   et devront être audités.
2. **Perte du secret** : sans secret ni appareil autorisé, les contenus sont
   définitivement illisibles. Aucun administrateur ne peut les récupérer.
3. **Appareil compromis** : un appareil déverrouillé et infecté peut lire les
   contenus déchiffrés et les clés en mémoire.
4. **Métadonnées** : le serveur voit le propriétaire, le type, la taille, les
   dates et les versions de clés. Les titres doivent être chiffrés dans le blob.
5. **Sauvegardes historiques** : les anciennes copies en clair ne peuvent pas
   être réécrites ; leur rétention doit être documentée.
6. **Recherche** : elle devient locale ; le serveur ne doit jamais recevoir les
   termes recherchés ni reconstruire le texte.
7. **Canal éphémère** : l'authentification des clés X25519, la protection
   anti-rejeu et la suppression des clés temporaires restent à spécifier et
   tester avant toute mise en service.
8. **Faible puissance** : Argon2id 64 MiB doit être mesuré sur Android/iOS
   modestes ; les paramètres sont versionnés pour pouvoir être ajustés.

---

## 7. Arrêt de l'étape 1

Conformément à la consigne :

- aucune donnée existante n'a été modifiée ;
- aucun modèle métier, aucune migration, aucun paiement, aucun flux de
  production et aucun pipeline IA n'a été touché ;
- aucun déploiement n'a été effectué.

En attente de validation pour l'étape 2 (enveloppe de clé côté serveur,
activation E2EE et récupération multi-appareils).
