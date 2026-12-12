# Rapport final E2EE — Muhtasari+

Date : 2026-12-12
Branche : `refonte-modele-public`
État : **étapes 1 à 8 outillées et testées localement ; corrections critiques de la revue appliquées.** Aucun commit, aucun
déploiement, aucune purge, aucune donnée existante modifiée.**

---

## 1. Résumé exécutif

Le chiffrement de bout en bout des contenus personnels est implémenté par
étapes, avec tests à chaque phase :

- format cryptographique versionné et vecteurs communs Dart/Python ;
- enveloppe de clé UMK et activation multi-appareils ;
- blobs chiffrés et synchronisation push/pull ;
- canal IA éphémère X25519 et purge des temporaires ;
- stockage local, recherche locale et résolution de conflits ;
- migration assistée des contenus existants, sans purge ;
- audit de sécurité, test de restauration et purge conditionnelle ;
- interrupteur global et runbook de déploiement.

Le serveur ne dispose à aucun moment de la clé maîtresse ni du secret de
récupération. Les contenus personnels sont chiffrés côté client.

---

## 2. Architecture retenue

```
Secret 160 bits → Argon2id (64 MiB, t=3, p=1) → KEK
KEK → AES-256-GCM → UMK (256 bits)
UMK → AES-256-GCM → CEK (une par contenu)
CEK → AES-256-GCM → blob (nonce + ciphertext + tag)
```

- Format `muhtasari-e2ee-key-v1` / `muhtasari-e2ee-content-v1`.
- AAD stricts : propriétaire, version, contenu et type.
- Canal IA : X25519 + HKDF-SHA256 + AES-256-GCM, AAD = job_id.
- Bibliothèques : Dart `cryptography` 2.9.0 ; Python `cryptography` 50.0.2.

---

## 3. État des étapes

| Étape | Contenu | État |
|---|---|---|
| 1 | Format, primitives, vecteurs Dart/Python | OK, 10+10 tests |
| 2 | Enveloppe UMK, activation, multi-appareils | OK, 13 tests |
| 3 | Blobs chiffrés, push/pull, tombstones | OK, 14 tests |
| 4 | Canal IA éphémère, purge des temporaires | OK, 11 tests |
| 5 | Recherche locale, cache, conflits | OK, 2 tests + 163 Flutter |
| 6 | Migration assistée sans purge | OK, 7 tests |
| 7 | Audit, restauration, purge conditionnelle | OK, 7 tests |
| 8 | Feature flag, runbook de déploiement | OK, 3 tests |

Tests backend `users` : **84/84 OK** (dont 4 tests de rotation). Vecteurs
Python **11/11**, Dart **11/11**. Flutter : **168/168 OK** (dont 4 tests de
sauvegarde HKDF). `manage.py check` et
`makemigrations --check` : OK.

---

## 4. Garanties vérifiées

- Le serveur ne peut pas déchiffrer un blob sans l'UMK.
- Aucun texte clair n'est présent dans les champs des blobs ou des jobs.
- L'altération du chiffré, de la CEK ou de l'AAD est rejetée.
- Isolation stricte entre utilisateurs.
- Restauration sur un nouvel appareil testée.
- Recherche serveur excluant les contenus personnels.
- Conflits conservés chiffrés et résolution explicite.
- Migration vérifiée sans suppression des originaux.
- Purge refusée sans confirmation et sans blob vérifié.

---

## 5. Interrupteur et déploiement

- `E2EE_ENABLED=False` par défaut en production.
- Endpoints E2EE → **503** tant que l'interrupteur est désactivé.
- `process-audio` refuse une clé éphémère si E2EE est désactivé.
- Runbook complet : `E2EE-DEPLOYMENT-RUNBOOK.md`.
- Aucun déploiement effectué.

---

## 6. Limites connues

1. **Fenêtre IA en clair** : Soniox, DeepSeek et le worker voient le texte
   pendant le traitement. Aucune promesse d'E2EE sur cette phase.
2. **Écriture transitoire** : le pipeline existant écrit brièvement les
   contenus personnels en clair avant purge dans la même tâche. Une refonte
   « zéro écriture » demanderait de découpler la transcription et la génération
   du stockage.
3. **SQLite mobile** : blobs chiffrés, mais pas de SQLCipher au niveau fichier ;
   les métadonnées restent lisibles localement.
4. **Web** : repli SharedPreferences, pas encore SQLite/WASM.
5. **QCM et tentatives** : migrés mais non purgeables par l'outil actuel.
6. **UI** : les écrans existants de résumés/QCM n'affichent pas encore le
   coffre E2EE ; le service et l'écran de coffre sont disponibles.
7. **Rotation de clé** : implémentée (preuve HKDF, rewrap de toutes les CEK,
   version d'enveloppe +1) ; la rotation du **code de récupération** reste
   bloquée tant que l'E2EE est actif.
8. **Sauvegardes historiques** : contiennent encore du texte clair, non
   réécrivable ; politique de rétention à documenter.
9. **Performance** : recherche locale en mémoire, pas encore de test de volume.
10. **Tests d'intégration** : pas d'appareil physique ni de test de charge.

---

## 7. Avant toute production

1. Revue complète des rapports E2EE (demandée en fin de chantier).
2. Audit sur une copie de la base de production.
3. Intégration UI des contenus E2EE dans les parcours résumés/QCM.
4. Décision sur la purge des QCM/tentatives et sur SQLCipher/Web.
5. Sauvegarde, test de restauration et validation écrite.
6. Déploiement avec `E2EE_ENABLED=False`, puis activation progressive.
7. Purge uniquement après audit, dry-run et validation.

---

## 8. Index des livrables

```
ARCHITECTURE-E2EE-MUHTASARI.md
E2EE-FORMAT-v1.md
E2EE-STEP2-REPORT.md
E2EE-STEP3-REPORT.md
E2EE-STEP4-REPORT.md
E2EE-STEP5-REPORT.md
E2EE-STEP6-REPORT.md
E2EE-STEP7-REPORT.md
E2EE-DEPLOYMENT-RUNBOOK.md
E2EE-FINAL-REPORT.md
backend/e2ee/
backend/users/e2ee_*.py
backend/users/test_e2ee_step*.py
lib/services/e2ee/
lib/features/settings/screens/account_security_screen.dart
lib/features/settings/screens/personal_vault_screen.dart
lib/features/settings/screens/e2ee_migration_screen.dart
test/e2ee_vectors_test.dart
test/e2ee_local_search_test.dart
test/fixtures/e2ee_vectors.json
```

---

## 9. Conclusion

L'architecture E2EE est complète de bout en bout sur le plan cryptographique,
du stockage à la synchronisation, avec migration et audit. Rien n'a été déployé
ni purgé. La prochaine décision est une revue globale, puis un déploiement
contrôlé avec l'interrupteur désactivé avant activation progressive.
