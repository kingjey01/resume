# E2EE — étape 6 : migration assistée des contenus existants

Date : 2026-12-12
Statut : **implémentée et testée localement ; non déployée.**

Objectif : chiffrer les contenus personnels existants avec l'aide du client,
sans jamais supprimer les originaux avant validation. Aucune purge.

> Les fichiers `backend/security/*` et `docs/e2ee/*` apparus parallèlement
> restent ignorés et intacts.

---

## 1. Modèle de suivi

`users.E2EEMigrationRecord` (migration `users.0021`) :

```
user, kind (summary|transcription|exercise|attempt), source_id
status : pending | exported | verified | skipped
content_id (blob E2EE confirmé)
exported_at, verified_at, error
unique(user, kind, source_id)
```

Aucun champ ne contient de texte.

---

## 2. Endpoints

```
GET  /api/auth/e2ee/migration/           rapport (dry-run, métadonnées seules)
POST /api/auth/e2ee/migration/export/    exporte les payloads demandés
POST /api/auth/e2ee/migration/confirm/   vérifie le blob et marque vérifié
POST /api/auth/e2ee/migration/cancel/    remet en attente
```

### Rapport (dry-run)

- inventorie uniquement les contenus **personnels** du demandeur :
  - résumés `scope='personal'` avec texte ;
  - transcriptions de sessions personnelles ;
  - QCM standard et personnalisés liés à un résumé personnel ;
  - tentatives correspondantes.
- retourne kind, source_id, titre, taille estimée, statut, content_id ;
- **ne retourne aucun texte** et ne modifie rien.

### Export

- vérifie que l'élément appartient au demandeur ;
- construit le payload en clair (résumé, transcription, questions/réponses,
  tentative) ;
- marque `exported` ;
- répond au client sur TLS, propriétaire uniquement.

### Confirmation

- vérifie qu'un `EncryptedContent` non supprimé existe pour ce `content_id`,
  ce propriétaire et ce type ;
- marque `verified` et enregistre le lien ;
- **ne supprime pas l'original en clair**.

### Annulation

- remet les éléments exportés en `pending` pour reprise.

---

## 3. Double écriture et reprise

- Pendant la migration : l'original en clair **et** le blob chiffré coexistent.
- En cas d'échec réseau, les éléments restent `exported` ou `pending` ;
  l'opération est rejouable sans doublon (contrainte d'unicité).
- Le rapport est idempotent.
- Aucune purge n'est déclenchée, même après `verified`.

---

## 4. Client Flutter

`E2eeMigrationService` :

1. récupère le rapport ;
2. exporte par lots de 50 ;
3. chiffre chaque payload via `E2eeContentService.sauvegarder` ;
4. confirme chaque `content_id` ;
5. retourne le nombre de contenus vérifiés.

`E2eeMigrationScreen` (Settings → Coffre personnel → « Migrer mes anciens
contenus ») :

- affiche le nombre d'éléments par type et statut ;
- avertit qu'aucun original n'est supprimé ;
- lance la migration avec progression ;
- affiche le résultat.

---

## 5. Fichiers

Backend :

```
backend/users/models.py                         E2EEMigrationRecord
backend/users/e2ee_migration.py                 inventaire, export, confirm
backend/users/e2ee_views.py                     endpoints migration
backend/users/urls.py                           routes
backend/users/test_e2ee_step6.py                7 tests
backend/users/migrations/0021_e2eemigrationrecord_and_more.py
```

Flutter :

```
lib/services/e2ee/e2ee_migration_service.dart
lib/services/api_service.dart                   méthodes migration
lib/features/settings/screens/e2ee_migration_screen.dart
lib/features/settings/screens/personal_vault_screen.dart
```

---

## 6. Tests

```
users (complet) ......................... 69/69 OK
  dont MigrationTests ................... 7/7 OK
Vecteurs Python ......................... 10/10 OK
Vecteurs Dart ........................... 10/10 OK
Flutter (suite complète) ................ 163/163 OK
manage.py check ......................... OK
makemigrations --check .................. aucune modification
```

Scénarios couverts :

- le rapport ne contient que le personnel et aucun texte ;
- l'export retourne le contenu et marque `exported` ;
- la confirmation vérifie le blob et **laisse les originaux intacts** ;
- confirmation sans blob refusée ;
- annulation → `pending` ;
- rapport idempotent ;
- isolation entre utilisateurs.

---

## 7. Limites

1. **Aucune purge** : c'est volontaire. La suppression des originaux relève
   d'une étape ultérieure après validation explicite.
2. **Archive de transition** : pas encore créée ; les sauvegardes de production
   doivent être conservées avant toute purge.
3. **Export en clair** : le payload transite en mémoire serveur et TLS vers le
   propriétaire ; aucun log ne doit contenir ce payload.
4. **QCM/tentatives** : les payloads sont sérialisés simplement (questions,
   options, réponses) ; les champs futurs devront être ajoutés au format.
5. **Volume** : lots de 50, pas encore de test de charge sur de gros comptes.
6. **Interface** : migration manuelle ; pas de reprise automatique au
   redémarrage.

---

## 8. Arrêt de l'étape 6

Aucun commit, aucun déploiement, aucune suppression. En attente de validation
pour l'étape 7 (audit de sécurité, vérification d'absence de texte clair dans
base/logs/caches, test de restauration, puis purge conditionnelle).
