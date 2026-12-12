# Architecture E2EE — contenus personnels de Muhtasari+

Date : 2026-12-12
Statut : **proposition d'architecture, aucun code modifié.**
Décision validée : chiffrement de bout en bout des contenus personnels.

---

## 1. Objectif et modèle de menace

Objectif : le serveur Django, un administrateur base de données ou un
sauvegarde volée ne doivent jamais pouvoir lire en clair :

- les transcriptions personnelles ;
- les résumés intelligents personnels ;
- les questions, réponses, explications et corrections des QCM personnels ;
- les tentatives et réponses personnelles ;
- les sauvegardes et les blobs de synchronisation.

Le serveur peut toujours voir : identifiants techniques, propriétaire, type de
contenu, dates, tailles, versions de clés, statut d'abonnement et données de
paiement. Ces métadonnées sont nécessaires au fonctionnement et ne contiennent
aucun texte pédagogique.

### Ce que l'E2EE protège

- Vol de la base Django ou d'une sauvegarde serveur.
- Accès administrateur non autorisé au contenu.
- Interception d'un blob de synchronisation ou de sauvegarde.

### Ce que l'E2EE ne protège pas

- Un appareil déverrouillé et compromis (malware, accès physique).
- La phase de traitement IA : Soniox et DeepSeek reçoivent le texte en clair
  (voir §5). **On ne doit jamais présenter cette phase comme E2EE.**
- La perte du code de récupération : sans lui, les contenus sont définitivement
  illisibles.
- Les métadonnées (dates, volumes, propriétaire).

---

## 2. Périmètre exact

| Contenu | Traitement |
|---|---|
| Résumés et transcriptions **personnels** (`scope='personal'`) | Chiffrés E2EE |
| QCM et tentatives **personnels** | Chiffrés E2EE |
| Sauvegardes et synchronisations personnelles | Chiffrées E2EE |
| Catalogue **partagé** validé par les CP | **Hors E2EE** : contenu public, achetable, lisible par tous |
| Paiements, abonnements, commissions | En clair (données financières nécessaires) |
| Comptes, téléphone, e-mail, identifiant public | En clair (nécessaires à l'authentification) |

Le catalogue partagé ne peut pas être E2EE : il est public par conception et
plusieurs étudiants doivent le lire. La décision « contenus personnels » est
donc interprétée strictement : l'E2EE couvre l'espace personnel, pas le
catalogue CP.

---

## 3. Format cryptographique

### 3.1 Hiérarchie des clés

```
Code de récupération (secret utilisateur, 160 bits)
        │  Argon2id(salt, m=64 MiB, t=3, p=1)
        ▼
KEK (Key Encryption Key, 256 bits)
        │  AES-256-GCM (wrap)
        ▼
UMK (User Master Key, 256 bits, aléatoire, versionnée)
        │  AES-256-GCM (wrap)
        ▼
CEK (Content Encryption Key, 256 bits, aléatoire, une par contenu)
        │  AES-256-GCM (chiffrement du contenu)
        ▼
Blob chiffré (nonce + ciphertext + tag)
```

- **Aucune clé en clair en base.** Le serveur ne stocke que la KEK-wrap de
  l'UMK, les CEK emballées et les blobs.
- **UMK** : générée sur le premier appareil, jamais transmise en clair.
- **CEK** : une clé aléatoire par contenu ; la rotation de l'UMK ne demande
  que de ré-emballer les CEK, pas de rechiffrer les contenus.
- **AAD** (données authentifiées) : identifiant du contenu, type, version de
  clé, propriétaire. Toute modification des métadonnées invalide le
  déchiffrement.

### 3.2 Enveloppe de clé (stockée côté serveur)

```json
{
  "format": "muhtasari-e2ee-key-v1",
  "owner_public_id": "XS4F2K",
  "key_version": 1,
  "kdf": {
    "name": "argon2id",
    "salt": "<base64 16 octets>",
    "memory_kib": 65536,
    "iterations": 3,
    "parallelism": 1
  },
  "wrapped_umk": "<base64>",
  "wrap_nonce": "<base64 12 octets>"
}
```

### 3.3 Blob de contenu

```json
{
  "format": "muhtasari-e2ee-content-v1",
  "content_id": "<uuid>",
  "kind": "summary|transcription|exercise|attempt|backup",
  "owner_public_id": "XS4F2K",
  "key_version": 1,
  "nonce": "<base64 12 octets>",
  "wrapped_cek": "<base64>",
  "wrap_nonce": "<base64 12 octets>",
  "ciphertext": "<base64>",
  "sha256": "<hex>",
  "size": 12345,
  "created_at": "…",
  "updated_at": "…"
}
```

Le serveur ne stocke que ce JSON (ou son équivalent en base) : il ne peut pas
déballer la CEK sans l'UMK, ni l'UMK sans la KEK dérivée du code.

### 3.4 Algorithmes et bibliothèques

- **AES-256-GCM** : chiffrement authentifié standard.
- **HKDF-SHA256** : dérivation des clés secondaires si nécessaire.
- **Argon2id** : dérivation de la KEK à partir du code de récupération.
- **X25519 + HKDF + AES-GCM** : canal éphémère de retour IA (§5).
- Flutter : bibliothèque `cryptography` (déjà présente).
- Python : bibliothèque `cryptography` pour le canal éphémère uniquement.
- Aucun algorithme maison, aucun mode ECB, aucun stockage de nonce réutilisé.

### 3.5 Entropie du code de récupération

Le code actuel `XXXX-XXXX-XXXX` (alphabet de 32 caractères) offre environ
**60 bits**, insuffisant pour résister à une attaque hors ligne sur l'enveloppe
UMK.

**Décision validée** : secret de récupération de **160 bits**, affiché sous la
forme de 8 groupes de 4 caractères Base32 (`XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX`),
soit 32 caractères utiles. Les codes
existants devront être régénérés avant l'activation E2EE ; l'ancien code reste
utilisable pour la récupération de compte (non cryptographique) jusqu'à
migration.

---

## 4. Cycle de vie des clés

### 4.1 Première activation

1. L'utilisateur ouvre « Sécurité du compte » et génère un secret de
   récupération 160 bits (affiché une fois).
2. L'application génère l'UMK aléatoire et la CEK de test.
3. Elle dérive la KEK (Argon2id), emballe l'UMK, envoie l'enveloppe au serveur.
4. Elle chiffre un contenu de vérification et vérifie le déchiffrement local.
5. L'E2EE est marqué actif pour le compte.

Tant que l'E2EE n'est pas activé, aucun contenu personnel chiffré n'est créé.

### 4.2 Nouvel appareil

1. Identifiant public + secret de récupération (+ OTP sur le nouveau numéro,
   déjà implémenté).
2. Téléchargement de l'enveloppe UMK.
3. Dérivation KEK, déballage UMK en mémoire.
4. Téléchargement des blobs, déchiffrement local.
5. La clé ne quitte jamais l'appareil.

### 4.3 Rotation

- **Rotation UMK** : l'appareil autorisé génère UMK2, déballer les CEK avec
  UMK1, les ré-emballer avec UMK2, incrémente `key_version`, puis l'ancienne
  enveloppe est supprimée après vérification.
- **Rotation du code de récupération** : re-dériver une KEK et ré-emballer
  l'UMK ; l'ancien code est invalidé.
- **Révocation d'appareil** : rotation UMK + révocation des jetons JWT ;
  un appareil révoqué ne peut plus déballer les nouvelles CEK.
- Les blobs conservent leur `key_version` : le serveur peut servir plusieurs
  versions pendant la transition.

### 4.4 Perte de clé

- Si le secret de récupération est perdu **et** qu'aucun appareil autorisé ne
  subsiste : les contenus personnels sont **irrécupérables**. C'est une
  propriété de l'E2EE, pas un bug.
- L'interface doit afficher un avertissement explicite et proposer un export
  chiffré local ou une impression du code.
- L'administrateur ne peut pas récupérer les contenus ; il peut seulement
  réinitialiser le compte (en perdant les contenus chiffrés).

---

## 5. Traitement IA : exception strictement encadrée

Le pipeline actuel (audio → Soniox → DeepSeek) a besoin de texte en clair.

### 5.1 Canal de retour éphémère

1. Le client génère une paire **X25519 éphémère** par génération et envoie la
   clé publique avec la demande de traitement.
2. Le serveur traite l'audio et obtient le texte en clair **en mémoire**.
3. Il chiffre immédiatement le résultat pour la clé publique éphémère
   (X25519 + HKDF-SHA256 + AES-256-GCM) et stocke **uniquement le chiffré**
   dans la file de résultats, avec une durée de vie courte (ex. 15 minutes).
4. Le client récupère le chiffré, le déchiffre avec sa clé privée éphémère,
   puis le rechiffre avec une CEK et pousse le blob E2EE.
5. Le serveur supprime le résultat éphémère et le fichier audio temporaire.

Ainsi, même la file d'attente/cache serveur ne contient pas de texte clair.

### 5.2 Règles

- Aucune écriture durable de `texte_resume`, transcription ou question en
  clair pour un contenu personnel.
- Fichiers audio temporaires supprimés après traitement
  (`PERSONAL_AUDIO_PURGE_AFTER_PROCESSING` déjà en place).
- Logs : jamais de texte de résumé, de transcription ni de question ; seulement
  des identifiants, tailles, durées et statuts.
- Vérifier les politiques de rétention de Soniox et DeepSeek avant de
  communiquer sur la confidentialité.
- Ne jamais affirmer que la génération IA est E2EE.

---

## 6. Migration des données existantes

### 6.1 Inventaire

Champs et emplacements à traiter :

```
courses.Summary.texte_resume
courses.Transcription.texte (et champs dérivés)
courses.ExerciseQuestion : question_text, option_a..d, correct_answer, explanation, code_block
courses.UserPersonalizedQuestion : mêmes champs
courses.ExerciseAttempt.answers
courses.UserPersonalizedAttempt.answers
notifications.AppNotification.body (peut contenir un titre de résumé personnel)
logs applicatifs et exports CSV/PDF
sauvegardes PostgreSQL et fichiers media
caches Redis (résultats de génération, files Celery)
```

### 6.2 Principe

Le serveur ne peut pas chiffrer pour le client : la migration est
**assistée par le client**.

1. Le serveur marque les contenus personnels existants comme
   `migration_e2ee='pending'`.
2. Au prochain accès d'un appareil autorisé, le client télécharge le contenu
   en clair sur TLS, le chiffre localement, pousse le blob et confirme.
3. Le serveur vérifie l'empreinte du blob, marque `migrated`, puis supprime le
   champ en clair dans une transaction séparée.
4. Les originaux restent dans une archive chiffrée de transition jusqu'à
   validation d'un échantillon et d'un test de restauration.
5. Après validation : purge des champs en clair, des exports et des caches.
6. Les sauvegardes historiques ne peuvent pas être réécrites : documenter
   qu'elles contiennent encore du clair et fixer leur durée de conservation.

### 6.3 Contenus partagés

Les résumés du catalogue partagé restent en clair côté serveur (contenu
public). Aucune migration E2EE ne s'y applique.

### 6.4 Recherche

- La recherche des contenus personnels devient **locale**, après déchiffrement
  dans SQLite. Le serveur ne reçoit jamais les termes recherchés.
- Les endpoints de recherche serveur excluent les contenus personnels.
- Le cache catalogue ne contient que le catalogue partagé.
- Les filtres serveur sur titre/texte personnel sont supprimés ou limités aux
  métadonnées non sensibles.

---

## 7. Impact sur l'architecture existante

| Composant | Changement |
|---|---|
| `Summary` personnel | `texte_resume` vidé ; blob E2EE séparé |
| `Transcription` personnelle | blob E2EE, pas de texte en base |
| QCM personnels | questions/réponses/explications dans le blob |
| Tentatives personnelles | réponses et résultats dans le blob |
| Sync (`SyncOperation`) | transport de blobs + métadonnées, jamais de clair |
| SQLite local | nouvelles tables `encrypted_contents`, `key_envelope` |
| Sauvegarde chiffrée | unifiée avec le format E2EE (même enveloppe) |
| Notifications | corps génériques, sans contenu pédagogique |
| Caches Redis/Celery | résultats éphémères chiffrés uniquement |
| Recherche | locale uniquement pour le personnel |

---

## 8. Risques et parades

| Risque | Gravité | Parade |
|---|---|---|
| Perte du code de récupération | Critique | Avertissements, export, phrase de 12 mots, tests utilisateur |
| Code 60 bits attaquable hors ligne | Élevé | Passer à 160 bits + Argon2id avant activation |
| Appareil compromis | Élevé | Verrouillage, rotation, révocation, pas de clé en clair sur disque |
| Fuite pendant le traitement IA | Élevé | Canal éphémère chiffré, purge, logs filtrés, politique prestataires |
| Métadonnées révélatrices | Moyen | Titres chiffrés, corps de notification génériques |
| Rotation de clés complexe | Moyen | Versions de clés, tests de rotation, transition progressive |
| Conflits de synchronisation sur blobs | Moyen | Identifiants stables, versions, résolution explicite |
| Performance de recherche locale | Moyen | Index SQLite locaux, pagination, tests de volume |
| Sauvegardes historiques en clair | Élevé | Documenter, limiter la rétention, ne pas promettre l'effacement |
| Perte de données à la migration | Critique | Double écriture, archive de transition, validation avant purge |

---

## 9. Plan d'implémentation par étapes

Chaque étape se termine par des tests ; aucune étape ne supprime de données
avant validation de la suivante.

1. **Format et primitives** : spécification figée, vecteurs de test partagés
   Dart/Python, tests d'altération et de mauvaise clé.
2. **Enveloppe de clé** : endpoints de publication/récupération de l'UMK
   emballée, activation E2EE, tests multi-appareils.
3. **Modèle de blobs** : stockage des contenus chiffrés, sync push/pull,
   tests prouvant que le serveur ne peut pas déchiffrer.
4. **Pipeline personnel** : canal éphémère X25519, génération → chiffrement
   client → blob, purge des temporaires, tests de non-fuite.
5. **SQLite et recherche locale** : tables chiffrées, recherche après
   déchiffrement, offline, tests de performance.
6. **Migration assistée** : double écriture, archive de transition, dry-run
   sur copie de production, validation de restauration.
7. **Audit de sécurité** : scan de la base, des logs, des caches et des
   exports ; recherche du texte connu ; tests de rejet de clé et de contenu
   altéré.
8. **Purge finale** : suppression des champs en clair uniquement après
   validation écrite, documentation des sauvegardes historiques.
9. **Déploiement** : feature flag, activation progressive, aucun déploiement
   sans validation explicite.

---

## 10. Décisions à valider avant implémentation

1. **Secret de récupération 160 bits** (8 groupes de 4 caractères Base32) à la
   place du code actuel de 60 bits.
2. **Périmètre** : E2EE limité aux contenus personnels ; catalogue partagé CP
   inchangé et lisible côté serveur.
3. **Argon2id** avec 64 MiB / 3 itérations / 1 parallélisme (ajustable selon
   les appareils bas de gamme).
4. **Canal IA éphémère X25519** pour que même la file de résultats ne contienne
   aucun texte clair.
5. **Migration assistée par le client** avec archive de transition et purge
   après validation.

Aucun code n'a été modifié dans cette étape. Après validation de ces cinq
points, l'implémentation commencera par l'étape 1 (format et primitives) avec
tests, sans toucher aux données existantes ni aux paiements.
