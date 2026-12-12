# E2EE — étape 4 : canal IA éphémère et purge des temporaires

Date : 2026-12-12
Statut : **implémentée et testée localement ; non déployée.**

Objectif : pour un cours personnel, le résultat IA est chiffré pour une clé
éphémère du client, puis les copies en clair sont purgées. Aucun paiement,
aucune donnée existante, aucun déploiement.

> Les fichiers `backend/security/*` et `docs/e2ee/*` apparus parallèlement
> restent ignorés et intacts.

---

## 1. Modèle

`users.EphemeralJob` (migration `users.0020`) :

```
user, job_id (UUID), session_id
client_public_key (X25519, 32 octets base64)
server_public_key, nonce, ciphertext
status : pending | completed | consumed | failed | expired
error, expires_at (15 min), consumed_at, created_at
```

Aucun champ ne contient le texte du résumé ou de la transcription.

---

## 2. Format du canal éphémère

```
X25519(client_private, server_public) → secret partagé
HKDF-SHA256(secret, info="muhtasari-e2ee-job-hkdf") → clé 256 bits
AES-256-GCM(clé, nonce 12 octets, AAD = "muhtasari-e2ee-job-v1|<job_id>")
```

- Le serveur génère une paire X25519 **par job**, chiffre, puis jette la clé
  privée serveur.
- Le client ne transmet que sa clé publique ; sa clé privée reste sur
  l'appareil.
- L'AAD lie le résultat au `job_id` : un résultat rejoué sur un autre job est
  rejeté.
- Récupération **unique** : le job passe à `consumed`, le chiffré est effacé ;
  toute seconde lecture renvoie 410.
- Expiration 15 minutes, vérifiée à la lecture.

---

## 3. Flux de génération personnelle

1. Le client génère une paire X25519 et envoie `ephemeral_public_key` à
   `process-audio`.
2. Le serveur vérifie que le cours est personnel et crée un `EphemeralJob`.
3. La tâche Celery transcrit et génère le résumé (Soniox/DeepSeek), puis :
   - construit le payload `{transcription, summary_title, summary_text, …}` ;
   - le chiffre pour la clé publique du client ;
   - enregistre le chiffré, passe le job à `completed` ;
   - **vide** `Transcription.texte_transcription` ;
   - **supprime** la ligne `Summary` en clair ;
   - supprime l'audio de session (`PERSONAL_AUDIO_PURGE_AFTER_PROCESSING`).
4. Le client récupère le chiffré une seule fois, le déchiffre, puis enregistre
   deux blobs E2EE (`transcription`, `summary`) via `E2eeContentService`.
5. Le serveur ne conserve plus aucun texte en clair.

En cas d'échec, le job passe à `failed` et ne contient aucun résultat.

---

## 4. Client Flutter

`lib/services/e2ee/e2ee_job_service.dart` :

- génère la paire X25519 ;
- appelle `processAudioSession(ephemeralPublicKey: …)` ;
- interroge `GET /api/auth/e2ee/jobs/<id>/` jusqu'à `completed` ;
- déchiffre avec `decryptEphemeralJob` (HKDF + AES-GCM) ;
- sauvegarde automatiquement la transcription et le résumé en blobs E2EE.

Helpers ajoutés à `e2ee_core.dart` : `newX25519KeyPairFromSeed`,
`decryptEphemeralJob`, `aadJob`.

---

## 5. Fichiers

Backend :

```
backend/users/models.py                         EphemeralJob
backend/users/e2ee_jobs.py                      création, finalisation, échec
backend/users/e2ee_views.py                     GET /auth/e2ee/jobs/<id>/
backend/users/urls.py                           route job
backend/courses/views.py                        clé éphémère dans process-audio
backend/courses/tasks.py                        chiffrement + purge en fin de tâche
backend/e2ee/core.py                            X25519 + HKDF + AES-GCM (job)
backend/users/test_e2ee_step4.py                11 tests
backend/users/migrations/0020_ephemeraljob.py
```

Flutter :

```
lib/services/e2ee/e2ee_job_service.dart
lib/services/e2ee/e2ee_core.dart                déchiffrement job
lib/services/api_service.dart                   process + job
test/e2ee_vectors_test.dart                     vecteur job X25519
```

Vecteurs :

```
test/fixtures/e2ee_vectors.json                 section "job"
backend/e2ee/generate_vectors.py
backend/e2ee/test_e2ee.py
```

---

## 6. Tests

```
users (complet) ......................... 62/62 OK
  dont EphemeralJobTests ................ 11/11 OK
Vecteurs Python ......................... 10/10 OK
Vecteurs Dart ........................... 10/10 OK
Flutter (suite complète) ................ 161/161 OK
manage.py check ......................... OK
makemigrations --check .................. aucune modification
```

Scénarios couverts :

- clé publique invalide refusée ;
- résultat chiffré, transcriptions et résumé en clair purgés ;
- aucun texte clair dans le job ;
- récupération unique, déchiffrement correct ;
- job en attente, expiré, échoué ;
- isolation entre utilisateurs ;
- mauvais `job_id` → déchiffrement rejeté ;
- `process-audio` avec clé éphémère sur cours personnel crée un job ;
- clé éphémère refusée sur un cours partagé.

---

## 7. Limites et avertissements

1. **Fenêtre IA en clair** : Soniox, DeepSeek et le worker Celery voient
   nécessairement le texte pendant le traitement. L'E2EE ne couvre pas cette
   fenêtre ; elle est documentée et les temporaires sont purgés immédiatement
   après chiffrement.
2. **Écriture transitoire** : la transcription et le résumé sont brièvement
   écrits en base par le pipeline existant, puis purgés dans la même tâche.
   Une refonte « zéro écriture » nécessiterait de découpler `_step1` et
   `_step2` du stockage, prévue dans une étape ultérieure si exigée.
3. **Signaux** : la création puis suppression du `Summary` peut déclencher des
   notifications de création ; elles ne contiennent pas le texte.
4. **Nettoyage des jobs expirés** : paresseux à la lecture ; une tâche
   périodique de purge reste à ajouter.
5. **Interface** : le service est prêt, mais l'écran d'enregistrement n'appelle
   pas encore `E2eeJobService` ; intégration UI à faire.
6. **Reprise** : une relance crée un nouveau job et une nouvelle paire de clés.

---

## 8. Arrêt de l'étape 4

Aucun commit, aucun déploiement. En attente de validation pour l'étape 5
(SQLite chiffré, recherche locale, cache résumés/QCM et interface de conflits).
