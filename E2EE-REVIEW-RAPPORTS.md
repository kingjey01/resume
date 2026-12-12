# Revue finale des rapports E2EE — Muhtasari+

## 0. Suivi des corrections (post-revue)

Les points critiques et les points M1–M3 ont été corrigés après la revue :

| Point | Correction appliquée | Tests |
|---|---|---|
| C1 | `POST /recovery-code/` refuse (409, `e2ee_key_active`) si une enveloppe UMK existe ; l'UI ne propose plus la rotation quand E2EE est actif | test ajouté |
| C2 | Rotation complète implémentée : preuve HKDF de l'ancienne UMK, rewrap obligatoire de **toutes** les CEK, version d'enveloppe +1, `key_version` de contenu stable (AAD inchangé). Sans preuve ou rewrap incomplet → refus | 4 tests dédiés |
| H1 | La sauvegarde dérive sa clé de l'UMK par HKDF-SHA256 (`backup_crypto.dart`) ; plus de PBKDF2 sur le code ; tests aller-retour/altération/mauvais sel | 4 tests Dart |
| M1 | Bouton « Rotation de la clé » avec confirmation et code, puis synchronisation des blobs | — |
| M2 | La purge remplace le titre par « Résumé migré (chiffré) » | test mis à jour |
| M3 | `finaliser_job` vide le texte du résumé au lieu de supprimer la ligne (préserve les QCM liés) | test mis à jour |

Résultat : les blockers C1, C2 et H1 sont levés. La rotation complète (preuve,
rewrap, version) est désormais disponible. Tests après corrections : backend
`users` **84/84**, Flutter 168/168, dont 4 tests de sauvegarde HKDF et
4 tests de rotation.

Date : 2026-12-12
Périmètre : `ARCHITECTURE-E2EE-MUHTASARI.md`, `E2EE-FORMAT-v1.md`,
`E2EE-STEP2` à `E2EE-STEP7`, `E2EE-DEPLOYMENT-RUNBOOK.md`,
`E2EE-FINAL-REPORT.md`.
Méthode : lecture croisée des rapports, vérification dans le code et les tests.

---

## 1. Verdict

**Documentation globalement cohérente et fidèle à l'implémentation.**
**Décision production : NO-GO en l'état.**

Trois problèmes critiques de cycle de vie des clés peuvent rendre des données
définitivement illisibles. Ils ne sont pas visibles dans les tests actuels car
ceux-ci couvrent le chiffrement, pas la rotation réelle ni la régénération du
code de récupération.

Aucun déploiement, aucune purge, aucun commit E2EE n'a été effectué.

---

## 2. État des documents

| Document | Verdict |
|---|---|
| Architecture | Cohérent ; une référence 128 bits corrigée en 160 bits |
| Format v1 | Cohérent avec `e2ee_core.py/.dart` et les vecteurs |
| Étape 2 (clé) | Exact, mais la « rotation » y est présentée comme acquise alors que le ré-emballage des CEK n'existe pas |
| Étape 3 (blobs) | Cohérent avec les modèles et tests |
| Étape 4 (IA) | Cohérent ; limites de la fenêtre en clair bien documentées |
| Étape 5 (local/recherche/conflits) | Cohérent |
| Étape 6 (migration) | Cohérent ; aucune purge, originaux conservés |
| Étape 7 (audit/purge) | Cohérent ; garde-fous testés |
| Runbook | Erreur corrigée : le fichier de production est `backend/settings.py`, pas `resume_backend/settings_production.py` |
| Rapport final | Synthèse exacte ; préciser que « aucun commit » concerne les changements E2EE |

---

## 3. Constats critiques

### C1 — La régénération du code de récupération casse l'UMK et la sauvegarde

**Preuves** :
- `POST /api/auth/recovery-code/` remplace uniquement `recovery_code_hash`.
- L'enveloppe UMK est emballée avec la KEK dérivée de l'**ancien** secret
  (`users/e2ee_views.py`, `e2ee_key_service.dart`).
- La sauvegarde chiffrée dérive sa clé directement du code
  (`lib/services/backup_service.dart`).

**Impact** : après génération d'un nouveau code, celui-ci ne peut plus déballer
l'UMK ni déchiffrer la sauvegarde. Si l'utilisateur perd l'ancien code, les
contenus sont définitivement perdus. L'interface propose pourtant la
régénération sans avertissement de ce risque.

**Correctif requis** :
1. Bloquer la rotation serveur si une enveloppe UMK existe.
2. Faire la rotation côté client : déballer l'UMK avec l'ancien secret,
   re-emballer avec le nouveau, publier une version supérieure, ré-encoder la
   sauvegarde, puis seulement remplacer le hash serveur.
3. Ajouter des tests de rotation avec déchiffrement des anciens blobs.

### C2 — Remplacement d'enveloppe sans preuve ni ré-emballage des CEK

**Preuves** :
- `users/e2ee_views.py` accepte toute `key_version` supérieure et écrase
  l'enveloppe existante.
- Aucun mécanisme ne prouve la possession de l'ancienne UMK.
- Les CEK existantes restent emballées avec l'ancienne UMK.

**Impact** :
- un jeton JWT volé peut publier une nouvelle enveloppe et rendre les contenus
  inaccessibles (déni de service / perte) ;
- une rotation légitime sans ré-emballage rend tous les blobs illisibles.

**Correctif requis** :
- exiger une preuve de possession (verifier de l'ancienne UMK ou secret) pour
  toute version supérieure ;
- conserver les anciennes enveloppes pendant la transition ;
- n'accepter la nouvelle version qu'après confirmation que les CEK ont été
  ré-emballées (endpoint dédié ou lot de rewrap).

### H1 — Sauvegarde non alignée sur la hiérarchie E2EE

**Preuves** : `backup_service.dart` utilise PBKDF2 120 000 avec le code brut,
alors que l'enveloppe utilise Argon2id et l'UMK. La normalisation du code diffère
(pas de suppression des séparateurs dans la sauvegarde).

**Impact** : deux secrets dérivés différents, restauration sensible à la saisie,
rotation du code catastrophique pour la sauvegarde.

**Correctif** : chiffrer la sauvegarde avec une CEK emballée par l'UMK, ou
dériver la clé de sauvegarde de l'UMK via HKDF. Normaliser le secret comme
`normalizeRecoverySecret`.

---

## 4. Constats moyens

### M1 — Bouton « Mettre à jour la clé » inopérant

`E2eeKeyService.activer()` envoie toujours `key_version=1`. Si une enveloppe
existe, le serveur répond 409. L'interface affiche pourtant « Mettre à jour la
clé ». Correctif : masquer ce bouton tant que la rotation n'est pas implémentée,
ou envoyer la version suivante avec ré-emballage.

### M2 — Le titre des résumés reste en clair après purge

`e2ee_purge.py` vide `texte_resume` et `texte_transcription`, mais laisse
`Summary.titre`. L'architecture prévoyait des titres chiffrés. Correctif :
inclure le titre dans le blob migré et remplacer le titre par une valeur neutre
lors de la purge, ou chiffrer le titre séparément.

### M3 — Suppression du résumé et cascade QCM

`finaliser_job()` supprime la ligne `Summary`. Les modèles `Exercise`,
`ExerciseQuestion` et `ExerciseAttempt` sont en cascade. Si un QCM a été généré
entre-temps, il est détruit sans migration. Correctif : vérifier les dépendances
avant suppression, ou vider uniquement les champs de texte du résumé au lieu de
supprimer la ligne.

---

## 5. Constats mineurs

- `rechercher_valeur()` ne filtre pas les tentatives et notifications par
  utilisateur lorsque `--user-id` est fourni.
- Aucune tâche périodique ne purge les `EphemeralJob` expirés ; le chiffré
  expiré reste stocké jusqu'à une lecture.
- `E2EE_ENABLED` est global : le runbook parle d'activation progressive, mais
  il n'existe pas encore de flag par utilisateur ou université.
- Web : repli SharedPreferences, pas SQLite/WASM.
- SQLite mobile non chiffré au niveau fichier (SQLCipher absent).
- QCM et tentatives migrés mais non purgeables.
- UI des résumés/QCM non branchée sur le coffre E2EE.
- Tests de volume et appareils physiques non réalisés.

---

## 6. Corrections documentaires appliquées

1. `ARCHITECTURE-E2EE-MUHTASARI.md` : « 128 bits » → **160 bits** (§4.1).
2. `E2EE-DEPLOYMENT-RUNBOOK.md` : fichier de production corrigé en
   `backend/backend/settings.py` (module `backend.settings`), avec note sur
   `resume_backend/settings_production.py` qui n'est pas utilisé par le serveur.

Aucun autre document n'a été modifié ; les mentions historiques de nombres de
tests (37, 51, 62, 69, 76…) sont exactes à leur date.

---

## 7. Preuves de test actuelles

```
users .................................. 79/79 OK
vecteurs Python ........................ 10/10 OK
vecteurs Dart .......................... 10/10 OK
Flutter ................................ 163/163 OK
manage.py check ........................ OK
makemigrations --check ................. aucune modification
```

Les tests couvrent le chiffrement, l'intégrité, l'isolation, la migration,
l'audit et la purge conditionnelle. **Ils ne couvrent pas** : régénération du
code avec un contenu existant, rotation d'enveloppe avec CEK existantes,
rotation d'UMK, restauration après rotation, sauvegarde après rotation.

---

## 8. Plan de correction recommandé

1. **Bloquer** la régénération du code de récupération tant que l'E2EE est
   actif (garde serveur + UI).
2. **Interdire** toute nouvelle version d'enveloppe sans preuve de possession
   de l'ancienne UMK.
3. **Implémenter** la rotation complète : rewrap des CEK, publication v+1,
   conservation transitoire de v, tests de déchiffrement avant/après.
4. **Aligner** la sauvegarde sur l'UMK (HKDF) et normaliser le secret.
5. **Corriger** la purge des titres et la cascade Summary/QCM.
6. **Ajouter** les tests de rotation, de perte de code et de restauration
   après rotation.
7. **Décider** du flag par cohorte, de SQLCipher/Web et de la purge QCM avant
   toute activation en production.

---

## 9. Décision

- **Revue documentaire** : validée après les deux corrections ci-dessus.
- **Mise en production** : **NO-GO** jusqu'à la correction de C1, C2, H1 et
  des tests associés.
- **Purge réelle** : **NO-GO** tant que M2 et M3 ne sont pas traités et qu'une
  validation écrite n'a pas été fournie après sauvegarde et restauration
  testées.

Aucun code applicatif n'a été modifié pendant cette revue ; seuls les deux
documents cités au §6 ont été corrigés.
