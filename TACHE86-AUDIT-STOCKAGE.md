# Audit du stockage local — Résumé Plus

Date : 2026-12-14

## Tableau d'audit

| Fonctionnalité | État actuel | Problème identifié | Correction |
|---|---|---|---|
| Cours personnels | SQLite `courses` + synchronisation vers `courses.Course` Django | Le cours personnel reste aussi en base centrale | Tables locales conservées ; synchronisation existante non supprimée dans cette tranche |
| Sessions audio | Django `Session` + fichier audio serveur | Métadonnées et audio centraux | Purge locale confirmée ajoutée (`confirm-local`) ; purge automatique non branchée |
| Transcriptions | Django `Transcription` | Conservées après traitement | Supprimées par `confirm-local` |
| Résumés | Django `Summary`, cache Flutter absent | Aucune copie locale durable | Table `personal_summaries` + cache lors de la réception + fallback hors ligne |
| QCM | Django `Exercise` / `ExerciseQuestion` | Aucune copie locale | Table `personal_exercises` + cache des réponses générées |
| Tentatives QCM | Django `ExerciseAttempt` | Aucune copie locale | Table `personal_attempts` + cache à la soumission |
| Universités/filières/promotions | FK Django dans le profil | Dépendance aux référentiels centraux | Table `personal_refs` (stockage) ; formulaires libres non encore branchés |
| SQLite | `courses`, `sync_queue`, `sync_state`, `e2ee_*` | Résumés/QCM/tentatives absents | 4 nouvelles tables, version DB 4 |
| Synchronisation | File locale → Django pour les cours | Sens unique ; suppression serveur masque le cours local | Comportement conservé ; pas de recréation involontaire |
| Cache | Providers réseau + SharedPreferences (badges/vus) | Liste des résumés dépendait du réseau | Fallback local sur `getSummaries`, `getSummaryById`, accueil récent |
| Sauvegarde E2EE | Archive HKDF/AES-GCM des cours + blobs E2EE | Résumés/QCM/tentatives non inclus | Archive v2 inclut résumés, QCM, tentatives et référentiels |
| Nettoyage serveur | Purge des fichiers audio | Transcriptions/résumés/QCM restent | Endpoint `confirm-local` + statut `local_archived` |

## Écarts constatés

- Le serveur reste source de vérité pour les cours personnels synchronisés, les
  sessions audio, les transcriptions et les traitements.
- Les résumés et QCM n'étaient pas du tout persistés sur l'appareil.
- La sauvegarde chiffrée ne contenait que les cours et les blobs E2EE.
- La suppression d'un cours côté serveur marque le cours local `deleted`
  (`deleteCourseByServerId`) : ce point reste à revoir pour ne jamais effacer
  une donnée locale sans confirmation.
- Les référentiels personnels libres ne sont pas encore proposés dans les
  formulaires ; le stockage local est prêt.

## Implémenté dans cette tranche

- Tables SQLite `personal_summaries`, `personal_exercises`,
  `personal_attempts`, `personal_refs` (mobile, Web et stub).
- `PersonalContentStore` : sauvegarde/lecture des contenus personnels.
- `ApiService` :
  - sauvegarde locale des résumés personnels reçus ;
  - fallback local pour `getSummaryById` et la liste des résumés ;
  - sauvegarde locale des QCM générés et des tentatives ;
  - fallback local pour un QCM déjà reçu.
- `Summary.scope` exposé par Django et pris en compte pour l'accès personnel.
- Sauvegarde/restauration E2EE v2 : cours, référentiels, résumés, QCM,
  tentatives, blobs E2EE.
- Django :
  - `POST /api/courses/sessions/<id>/confirm-local/` ;
  - suppression des transcriptions, résumés, QCM et fichier audio ;
  - statut `local_archived` ; historique de quota conservé ;
  - idempotent et réservé au propriétaire.
- Tests backend `courses.test_local_archive` (2 tests).

## Limites restantes

- Le parcours QCM local est terminé : export avec réponses, ouverture hors
  ligne, correction et score locaux, historique des tentatives local.
- `confirm-local` est déclenché automatiquement après le téléchargement des
  **trois niveaux** du QCM d'un résumé personnel.
- Les formulaires d'université/filière/promotion libres ne sont pas branchés.
- Les cours personnels sont toujours synchronisés vers Django comme avant.
- Aucune purge périodique automatique n'est planifiée ; l'endpoint est
  volontaire et idempotent.


## Tests et déploiement

- Backend : **250/250 OK** (dont 3 tests `courses.test_local_archive`).
- Flutter : **170/170 OK** (dont 2 tests de correction QCM locale).
- Migration `courses.0042` appliquée en production.
- Sauvegardes : `db_pre_e2ee_20261214_091638.dump`,
  `backend_pre_e2ee_20261214_091638.tar.gz`,
  `pwa_pre_localstore_20261214_091641.tar.gz`.
- PWA **1.1.43+93** live.
- AAB 1.1.43 (93) : construit, signature vérifiée.
  SHA-256 : `265cd6d6e5586c365415c02de1cc111865ad8972dfbe82ca2f9f21851de60c1e`.
- Le worker Celery doit être redémarré pour les changements de tâches de la
  tranche précédente.


## Parcours QCM local terminé

- `GET /api/courses/personalized-exercises/<id>/local-export/` : export
  propriétaire avec `correct_answer` et `explanation`.
- Le client télécharge cet export après chaque chargement de QCM ; les trois
  niveaux sont conservés dans `personal_exercises`.
- Ouverture hors ligne : un QCM local s'ouvre sans appel API, même si le
  serveur a purgé le résumé.
- Correction locale (`local_qcm_scoring.dart`) : score, réponses correctes,
  explications et résultats détaillés, sans réseau.
- Historique des tentatives : fallback local quand l'API est indisponible.
- Après téléchargement des **easy + medium + hard**, le client appelle
  automatiquement `confirm-local` : le résumé, les transcriptions, les QCM et
  l'audio serveur sont supprimés ; le quota reste historisé.
- Tests : 250 backend, 170 Flutter.
- PWA 1.1.45+95 live.
- AAB 1.1.45 (95) signé, SHA-256 :
  `384a8bb7e4608d45f83620a938264cf50febbb854e375b6f435cf1e5bde088ca`.


## Cours personnels localement terminés

- Création, modification et suppression d'un cours personnel : SQLite
  uniquement, plus aucune opération de synchronisation n'est mise en file.
- Les anciennes opérations `course` en attente sont purgées sans envoi.
- Migration unique des cours personnels historiquement sur le serveur vers
  SQLite (`migration_cours_serveur_v1`), sans suppression de la copie serveur.
- Sélecteur de cours de l'enregistrement audio : cours locaux fusionnés avec
  le catalogue partagé, utilisables sans réseau.
- Upload audio d'un cours local : le serveur crée un cours temporaire
  (`client_id` SQLite) uniquement pour le traitement.
- `confirm-local` supprime la session temporaire, le cours temporaire, la
  transcription, le résumé et les QCM ; l'historique de quota est conservé
  (`SummaryGenerationUsage.session` nullable, migration `courses.0043`).
- Tests : **251 backend**, **170 Flutter** OK.
- PWA 1.1.46+96 live.
- AAB 1.1.46 (96) signé, SHA-256 :
  `4d939c6bafb731e33b127b2d3f6620af8fd74e8bcc077789df7da1553a85c20a`.


## Référentiels libres université/filière/promotion

- Champs de saisie libre dans la complétion de profil et la modification du
  profil, y compris pour un étudiant (les listes Django restent proposées en
  complément, sans obligation).
- Backend : `UserProfile.universite_libre/filiere_libre/promotion_libre`,
  migration `users.0025` ; complétion et mise à jour acceptent les noms,
  sans créer de référentiel Django ; complétude CP basée sur les noms ou IDs.
- SQLite : `personal_refs` ; ajout, modification et suppression avec l'écran
  « Mes référentiels personnels » accessible depuis la modification du profil.
- Sauvegarde E2EE v2 inclut déjà `personal_refs`.
- Tests : **254 backend**, **170 Flutter** OK.
- PWA 1.1.47+97 live.
- AAB 1.1.47 (97) signé, SHA-256 :
  `9f128196b7f7c27f0e496c3dc82aae529ba7be48e00f2f06b849664019b3a24d`.
- Déploiement backend : migration `users.0025` en attente d'autorisation
  (dépend de `users.0024`, présent localement mais absent du serveur). Les
  fichiers `users/models.py`, `views.py`, `serializers.py` ont déjà été copiés
  sur le serveur ; le rechargement WSGI/migration doit être approuvé avant
  tout redémarrage.
