# E2EE — étape 7 : audit de sécurité, restauration et purge conditionnelle

Date : 2026-12-12
Statut : **outillage implémenté et testé ; aucune purge exécutée.**

> Les fichiers `backend/security/*` et `docs/e2ee/*` apparus parallèlement
> restent ignorés et intacts.

---

## 1. Audit en lecture seule

Module `users/e2ee_audit.py`, commande :

```bash
python manage.py e2ee_audit
python manage.py e2ee_audit --valeur "texte à rechercher" --user-id 42
```

Rapport :

- nombre de résumés personnels encore en clair ;
- nombre de transcriptions personnelles en clair ;
- blobs chiffrés actifs / supprimés ;
- jobs éphémères et enveloppes de clé ;
- migrations par statut et migrations purgées ;
- liste des champs sensibles surveillés ;
- avec `--valeur` : identifiants des lignes contenant ce texte (la valeur
  n'est jamais journalisée).

La recherche couvre : résumés, transcriptions, questions/réponses de QCM
standard et personnalisés, tentatives et corps de notifications.

Aucune modification n'est effectuée.

---

## 2. Test de restauration

Scénario automatisé (`RestoreDrillTests`) :

1. publication d'une enveloppe UMK via l'API ;
2. publication d'un blob chiffré ;
3. simulation d'un nouvel appareil : récupération de l'enveloppe et du blob ;
4. dérivation de la KEK depuis le secret de récupération ;
5. déballage de l'UMK et vérification du `verifier_hash` ;
6. déchiffrement du blob avec la CEK ;
7. comparaison avec le texte d'origine.

Résultat : la restauration fonctionne sans que le serveur ait jamais vu la clé
ou le texte.

---

## 3. Purge conditionnelle

Module `users/e2ee_purge.py`, commande :

```bash
python manage.py e2ee_purge                 # dry-run
python manage.py e2ee_purge --confirmation  # exécution réelle
```

Garde-fous :

- **dry-run par défaut** ; toute exécution réelle exige `confirmation=True` ;
- seuls les enregistrements `verified` non encore purgés sont candidats ;
- le blob chiffré doit exister, être du bon type et ne pas être supprimé ;
- seuls `summary` et `transcription` sont purgeables dans cette étape ;
- les QCM/tentatives sont signalés `kinds_non_purgeables` et laissés intacts ;
- l'original est vidé, pas la ligne entière ; `purged_at` est horodaté ;
- aucune purge automatique, aucune planification.

Sortie : `eligibles`, `purges`, `ignores`, `kinds_non_purgeables`.

**Aucune purge n'a été exécutée sur la base de développement ni en production.**

---

## 4. Résultats de l'audit de sécurité

| Contrôle | Résultat |
|---|---|
| Contenus personnels chiffrés non déchiffrables par le serveur | OK (tests étape 3) |
| Aucun champ de blob ne contient le texte connu | OK |
| Le serveur ne peut pas déchiffrer sans UMK | OK |
| Altération du chiffré / CEK / AAD rejetée | OK |
| Isolation entre utilisateurs | OK |
| Restauration sur un nouvel appareil | OK |
| Mauvaise clé / mauvais secret rejetés | OK |
| Conflits conservés chiffrés et résolus explicitement | OK |
| Recherche serveur excluant le personnel | OK |
| Purge refusée sans confirmation | OK |
| Purge refusée si blob absent | OK |
| Originaux conservés après migration vérifiée | OK |

Base de développement après tests : `resumes_personnels_en_clair=0`,
`transcriptions_personnelles_en_clair=0`, aucun blob ni job résiduel.

---

## 5. Fichiers

```
backend/users/e2ee_audit.py
backend/users/e2ee_purge.py
backend/users/management/commands/e2ee_audit.py
backend/users/management/commands/e2ee_purge.py
backend/users/test_e2ee_step7.py
backend/users/models.py                         purged_at
backend/users/migrations/0022_e2eemigrationrecord_purged_at.py
E2EE-STEP7-REPORT.md
```

---

## 6. Tests

```
users (complet) ......................... 76/76 OK
  dont AuditAndPurgeTests ............... 6/6 OK
  dont RestoreDrillTests ................ 1/1 OK
Vecteurs Python ......................... 10/10 OK
Vecteurs Dart ........................... 10/10 OK
Flutter (suite complète) ................ 163/163 OK (inchangée)
manage.py check ......................... OK
makemigrations --check .................. aucune modification
e2ee_audit .............................. OK
e2ee_purge (dry-run) .................... OK
```

---

## 7. Limites et précautions avant purge réelle

1. **Base de production non auditée** : exécuter `e2ee_audit` sur une copie de
   production avant toute décision.
2. **Sauvegardes historiques** : elles contiennent encore du texte clair et ne
   peuvent pas être réécrites ; la politique de rétention doit être documentée.
3. **Logs et exports** : le scan de logs n'est pas automatisé (risque de faux
   positifs/volumes) ; vérifier les fichiers de logs et exports avant purge.
4. **QCM et tentatives** : non purgeables dans cette étape ; leur migration et
   leur purge demandent une validation supplémentaire.
5. **Purge irréversible** : à exécuter uniquement après validation écrite,
   sauvegarde complète et test de restauration sur une copie.
6. **Aucun déploiement** : l'outillage n'est pas en production.

---

## 8. Arrêt de l'étape 7

Aucun commit, aucun déploiement, aucune purge. En attente de validation pour la
purge réelle (étape 8) et pour la stratégie de déploiement.
