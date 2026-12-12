# Réforme des quotas de résumés — état réel du code et plan

Date : 2026-12-12
Statut : **audit terminé, aucune modification fonctionnelle appliquée.**

---

## 0. Portée du document fourni

Le fichier `tache83-reforme.md` ne contient que la **fin** d'une note de réforme
(13 lignes). Il décrit trois compteurs à distinguer :

1. `free_summary_quota` — résumés gratuits éventuellement accordés à un nouvel utilisateur ;
2. `subscription_summary_quota` — résumés inclus dans la formule (ex. cinq) ;
3. `subscription_summary_used` — résumés effectivement générés sur la période.

Il recommande aussi un historique des consommations, une configuration
administrable sans nouvelle version Flutter, et surtout de **n'exécuter que
les Prompt 0 et Prompt 1** avant toute réforme complète : sécuriser la version
CP actuelle, puis présenter l'état réel du code.

Les Prompt 0 et Prompt 1 eux-mêmes **ne figurent pas dans le fichier**. Ce
rapport exécute donc la partie explicite et sûre : sauvegarde de l'état,
tests de non-régression et audit du code réel. Aucun comportement n'a été
modifié.

---

## 1. Sauvegarde de l'état

- Dernier commit poussé : `f8326a7` sur `feat/tache60-catalogue-perf`.
- Arbre de travail propre au moment de l'audit.
- Tests de référence exécutés :

```
courses.tests + payments + users + analytics ... 152/152 OK
flutter test ................................... 151/151 OK
```

Commande utilisée :

```bash
ENABLE_CATALOG_CACHE=False ./env/Scripts/python.exe manage.py test \
  courses.tests payments users analytics \
  --settings=resume_backend.settings_test
```

---

## 2. État réel du code

### 2.1 Rôles et permissions

`users/models.py` :

- `UserProfile.groupe` : `ETUDIANT`, `CP`, `ADMIN`, `Prof`.
- `can_create_summary()` : vrai uniquement pour `CP` et `ADMIN`.
- `has_free_access()` : vrai pour `CP` et `ADMIN` (accès gratuit aux résumés).

Conséquence actuelle : **seuls les CP et les administrateurs peuvent créer des
résumés ou uploader de l'audio**. Un étudiant ne peut pas générer de résumé.

### 2.2 Cycle de génération d'un résumé

1. `POST /api/courses/sessions/upload-audio/` — `courses/views.py:956`.
   Permission : `IsAuthenticated` + `CanCreateSummary` (CP/ADMIN).
   Crée une `Session` avec `processing_status='pending'`.
2. `POST /api/courses/sessions/<id>/process-audio/` — `courses/views.py:1344`.
   Vérifie l'appartenance à l'université/filière/promotion, lance la tâche
   Celery `process_audio_session_task`.
3. `courses/tasks.py` :
   - `_step1_transcribe_audio` (Soniox) ;
   - `_step2_generate_summary` (DeepSeek) ;
   - crée `Summary` avec `author_type='ai'` et `author_user=<utilisateur>` ;
   - en cas d'échec : `processing_status='failed'`, `error_message` renseigné.
4. Le résumé doit ensuite être validé par un CP (`validate_summary_view`,
   `courses/views.py:2051`) avant d'être visible et achetable.

### 2.3 Abonnements et quotas existants

`payments/models.py` :

- `Service` : nom, prix, devise, durée, `quota_qcm_mensuel`,
  `plafond_qcm_journalier`, `is_active`.
- `Abonnement` : copie figée du quota à la création
  (`quota_qcm_mensuel`, `plafond_qcm_journalier`), puis compteurs
  `quota_qcm_consomme`, `quota_qcm_periode_debut`, `quota_qcm_jour`,
  `quota_qcm_jour_consomme`.

`courses/qcm_quota.py` implémente déjà, pour les QCM :

- période glissante de 30 jours alignée sur `Abonnement.date_debut` ;
- consommation atomique sous `select_for_update()` ;
- plafond journalier dérivé du mensuel ;
- remboursement en cas d'échec de génération ;
- instantané JSON renvoyé au client (`quota_snapshot`).

**Il n'existe aujourd'hui aucun quota équivalent pour les résumés**, ni aucun
historique de consommation (les compteurs QCM sont des entiers, sans journal
des générations).

### 2.4 Configuration dynamique des prix

`security/models.py` → `ResumePricingConfig` :

- `minimum_resume_price` (500 CDF par défaut) ;
- `is_active` ;
- administration dans `security/admin.py`, appliquée sans redéploiement ;
- exposée au backend et à Flutter via l'API.

C'est le précédent à suivre pour rendre les formules et quotas administrables.

### 2.5 Administration

- `ServiceAdmin` (`payments/admin.py:67`) affiche déjà les quotas QCM et permet
  de les modifier.
- `AbonnementAdmin` affiche les compteurs en lecture seule.
- `ResumePricingConfigAdmin` gère le prix minimum.

### 2.6 Modèle économique existant

`analytics/commissions.py` :

- 30 % CP (résumés dont il est `author_user`), 10 % président (résumés des CP
  de son université pendant son mandat), 60 % plateforme ;
- barèmes historisés (`CommissionRate`) et ventes basées sur
  `Purchase.status='completed'`.

---

## 3. Écart avec la réforme demandée

| Élément demandé | Existant | Manque |
|---|---|---|
| `free_summary_quota` | Aucun | Champ de droit + compteur par utilisateur |
| `subscription_summary_quota` | Quotas QCM sur `Service`/`Abonnement` | Champs « résumés » sur `Service` et `Abonnement` |
| `subscription_summary_used` | Compteurs QCM | Compteur de résumés par période + plafond journalier éventuel |
| Historique des consommations | Aucun journal | Modèle de suivi des réservations/échecs/remboursements |
| Configuration admin sans release | Prix minimum déjà dynamique ; quotas QCM admin | Champs résumés dans `ServiceAdmin` et `ResumePricingConfig` |
| Génération par l'étudiant | Interdite (`CanCreateSummary`) | Décision produit + permission + UI + tarification |

---

## 4. Architecture proposée (additive, non destructive)

### 4.1 Champs `Service` (plan)

```
quota_resumes_mensuel        PositiveIntegerField(default=0)  # 0 = illimité
plafond_resumes_journalier   PositiveIntegerField(default=0)  # 0 = dérivé
```

Copiés dans `Abonnement` à la création, comme pour les QCM, pour figer le
contrat du client :

```
quota_resumes_mensuel
plafond_resumes_journalier
quota_resumes_consomme
quota_resumes_periode_debut
quota_resumes_jour
quota_resumes_jour_consomme
```

### 4.2 Droit gratuit

Sur `UserProfile` :

```
free_summary_quota   PositiveIntegerField(default=0)
free_summary_used    PositiveIntegerField(default=0)
```

ou, plus traçable, un modèle `SummaryEntitlement` avec source
(`free` / `subscription`), quantité, période et consommation. Le choix dépend
de la politique commerciale (quota gratuit unique à l'inscription ou
renouvelable).

### 4.3 Historique des consommations

Nouveau modèle `SummaryGenerationUsage` :

```
user            FK User
session         FK Session (nullable)
summary         FK Summary (nullable)
abonnement      FK Abonnement (nullable)
source          'free' | 'subscription' | 'admin'
status          'reserved' | 'completed' | 'failed' | 'refunded'
period_start    Date
consumed_at     DateTime
completed_at    DateTime (nullable)
failure_reason  Text
```

Chaque tentative de génération crée une ligne `reserved`. En cas de succès,
passage à `completed` et liaison au `Summary`. En cas d'échec, passage à
`failed` + remboursement atomique du compteur, sans toucher aux périodes
ultérieures.

### 4.4 Service de quota

Créer `courses/summary_quota.py`, sur le modèle exact de `qcm_quota.py` :

- `get_active_subscription(user)` ;
- `periode_courante(abonnement)` ;
- `summary_quota_snapshot(user)` → JSON avec
  `free_summary_quota`, `free_summary_used`, `subscription_summary_quota`,
  `subscription_summary_used`, `quota_restant`, `peut_generer`,
  `raison_blocage`, `message_blocage` ;
- `reserver_generation(user, session)` : consomme d'abord le gratuit, puis
  l'abonnement, sous `select_for_update()`, et crée la ligne d'historique ;
- `finaliser_generation(usage_id, summary)` ;
- `rembourser_generation(usage_id)`.

Points d'intégration :

- `process_audio_session` : réserver **avant** de lancer la tâche Celery ;
- `courses/tasks.py` : finaliser ou rembourser selon le résultat ;
- `retry_failed_session` : nouvelle réservation (l'échec précédent a été
  remboursé) ;
- `check_exercise_subscription_view` ou un nouvel endpoint
  `/api/payments/summary-quota/` : exposer l'instantané au client.

### 4.5 Administration

- Ajouter les champs résumés à `ServiceAdmin` (liste et formulaire).
- Ajouter les compteurs résumés en lecture seule à `AbonnementAdmin`.
- Ajouter les quotas gratuits par défaut à `ResumePricingConfig`
  (`free_summary_quota`, `default_summary_quota`, éventuellement prix de
  lancement).
- Enregistrer `SummaryGenerationUsage` en lecture seule (filtres par statut,
  période, utilisateur) pour la justification et le support.

### 4.6 Application Flutter

Aucune publication obligatoire pour changer les quotas : les valeurs viennent
du serveur. Une évolution de l'interface reste nécessaire pour **afficher**
les compteurs de résumés si la génération est ouverte aux étudiants, mais le
backend peut être livré avant.

---

## 5. Règles de gestion à valider avant implémentation

1. Qui peut générer un résumé avec quota : tous les étudiants, seulement les
   abonnés, ou CP + abonnés ?
2. Le quota gratuit est-il unique à l'inscription ou renouvelé chaque année ?
3. Un résumé généré puis rejeté par le CP consomme-t-il une unité ?
4. Un échec technique est-il toujours remboursé (recommandé : oui) ?
5. Les résumés générés sont-ils privés, ou publiés au catalogue après
   validation CP ?
6. Le plafond journalier est-il nécessaire (anti-abus) ?
7. Le prix et la quantité de la formule sont-ils modifiés dans `Service`
   (recommandé) ou dans une nouvelle table de plans ?

---

## 6. Plan d'exécution proposé

- **Prompt 0 — sécurisation (fait)** : commit de référence, tests 152/152,
  audit ci-dessus, aucune régression.
- **Prompt 1 — validation du périmètre** : réponses aux 7 questions du §5,
  validation de l'architecture du §4.
- **Prompt 2 — socle backend** : migrations additives (champs + historique),
  `summary_quota.py`, tests unitaires de consommation/remboursement.
- **Prompt 3 — branchement** : réservation dans `process_audio_session`,
  finalisation/remboursement dans les tâches Celery, endpoint d'instantané.
- **Prompt 4 — administration** : `ServiceAdmin`, `AbonnementAdmin`,
  `ResumePricingConfig`, lecture des historiques.
- **Prompt 5 — Flutter** : affichage des compteurs et messages de blocage,
  sans changement de version obligatoire pour les valeurs.

---

## 7. Fichiers concernés par la future implémentation

Backend (aucun n'est modifié à ce stade) :

```
backend/payments/models.py            (Service, Abonnement)
backend/payments/admin.py             (ServiceAdmin, AbonnementAdmin)
backend/payments/serializers.py       (exposition des quotas)
backend/security/models.py            (ResumePricingConfig)
backend/security/admin.py
backend/courses/views.py              (process_audio_session, retry)
backend/courses/tasks.py              (finalisation/remboursement)
backend/courses/summary_quota.py      (nouveau)
backend/courses/models.py             (SummaryGenerationUsage, ou app dédiée)
backend/courses/migrations/…
```

Flutter (phase ultérieure) :

```
lib/features/subscriptions/…          (affichage des formules)
lib/features/upload/screens/…         (compteur avant génération)
lib/models/abonnement.dart            (nouveaux champs)
```

---

## 8. Conclusion

La version CP actuelle est stable : 152 tests backend et 151 tests Flutter
passent, le dernier commit est poussé, et aucune modification n'a été
introduite. Le socle
technique existant (quotas QCM, prix dynamique, commissions) fournit un modèle
direct pour les trois compteurs demandés.

La réforme complète ne doit pas démarrer avant validation des 7 règles du §5
et sans le contenu intégral des Prompt 0 et Prompt 1, absents du fichier
fourni.
