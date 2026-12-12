# Audit fonctionnel et technique — Réforme « modèle public »

Date : 2026-12-12
Branche de travail : `refonte-modele-public`
Référence stable : tag `resume-plus-cp-stable` → commit `f8326a7`
Périmètre : Prompt 0 et Prompt 1 du plan `tache84-reforme.md`.
**Aucune modification fonctionnelle n'a été appliquée.**

---

## 1. Prompt 0 — Sauvegarde Git (terminé)

| Élément | Valeur |
|---|---|
| Commit de référence | `f8326a7` — `chore(securite): supprimer le fichier de clés local et durcir le .gitignore` |
| Tag annoté | `resume-plus-cp-stable` |
| Branche de développement | `refonte-modele-public` (créée depuis `f8326a7`) |
| Branche d'origine | `feat/tache60-catalogue-perf` |
| Dépôt distant | `https://github.com/kingjey01/resume.git` |

Vérification distante :

```
refs/tags/resume-plus-cp-stable^{}  → f8326a72c953ee93cda5182868fa3cfbc0466e62
refs/heads/refonte-modele-public    → f8326a72c953ee93cda5182868fa3cfbc0466e62
```

Le tag distant pointe exactement sur le commit de référence. Les seules
modifications locales étaient des fichiers de notes non suivis ; aucun code
n'a été écrasé ni supprimé.

Tests de la version stable :

```
backend : 152/152 OK  (courses.tests, payments, users, analytics)
Flutter : 151/151 OK
```

Restauration possible à tout moment :

```bash
git checkout resume-plus-cp-stable
# ou
git switch -c restauration-cp resume-plus-cp-stable
```

---

## 2. Cartographie fonctionnelle actuelle

| Domaine | Fonctionnement actuel | Dépendance CP |
|---|---|---|
| Authentification | Téléphone + OTP SMS, JWT, refresh token rotation | Aucune |
| Profil | Prénom/nom, université, filière, promotion, année académique | Forte (cohorte) |
| Onboarding | Onboarding général + onboarding CP (professeur, cours, association) | Forte |
| Cours | Cours partagés par cohorte (M2M université/filière/promotion), créés par tout utilisateur au profil complet | Forte |
| Upload audio | Réservé CP/ADMIN (`CanCreateSummary`), session + fichier, jeton d'upload | Forte |
| Transcription | Soniox (`soniox_service.py`) — Deepgram n'est plus utilisé | Indépendante |
| Résumé | DeepSeek, `Summary.author_type='ai'`, `author_user` = demandeur | Forte |
| Validation | Validation CP obligatoire avant catalogue/vente | Forte |
| QCM | DeepSeek, quota QCM par abonnement, exercices personnalisés par utilisateur | Partielle |
| Catalogue | Résumés validés de la cohorte, achat à l'unité, prix minimum 500 CDF | Forte |
| Abonnements | Formules `Service` + `Abonnement`, quota QCM mensuel/journalier | Partielle |
| Paiements | FlexPay (mobile money) + Apple In-App Purchase (StoreKit) | Indépendante |
| Commissions | CP 30 %, président 10 %, plateforme 60 %, mandats et PDF | Forte |
| Notifications | FCM + notifications internes, ciblage cohorte, `summary_created`, `summary_available`, `summary_validated` | Forte |
| Persistance Flutter | SharedPreferences + stockage sécurisé + fichiers audio locaux | Aucune |
| SQLite | **Inexistant** : aucune dépendance `sqflite`/`drift`/`hive` dans le projet | — |
| Archivage | Années académiques, clôture, purge protégée, filtres d'archives | Forte |

### Flux de génération actuel

1. `POST /api/courses/sessions/upload-audio/` — CP/ADMIN uniquement.
2. `POST /api/courses/sessions/<id>/process-audio/` — vérification de cohorte,
   lancement Celery.
3. `courses/tasks.py` : transcription Soniox, génération DeepSeek.
4. Création de `Summary` (`author_user` = demandeur, `is_validated=False`).
5. Validation CP (`validate_summary_view`) → visible au catalogue.
6. Achat par les étudiants → `Purchase` → commission CP/président.

### Authentification actuelle

- `POST /api/auth/otp/request/` : normalise le numéro, applique 4 niveaux de
  limitation, crée un utilisateur temporaire si le numéro est inconnu, envoie
  le SMS (sender `Muhtasari`).
- `POST /api/auth/otp/verify/` : vérifie le hash OTP, renvoie `access`,
  `refresh`, `profile_complete`, `role`, `cp_onboarding_completed`.
- `POST /api/auth/profile/complete/` : renseigne prénom/nom, université,
  filière, promotion, année active ; génère un username lisible.
- Aucun identifiant public (`XS45`) n'existe aujourd'hui.

---

## 3. Fichiers Flutter concernés

### Authentification et onboarding

```
lib/features/auth/screens/phone_login_screen.dart
lib/features/auth/screens/otp_verification_screen.dart
lib/features/auth/screens/profile_completion_screen.dart
lib/features/auth/providers/auth_provider.dart
lib/features/auth/providers/auth_providers.dart
lib/features/auth/repositories/auth_repository.dart
lib/features/onboarding/onboarding_screen.dart
lib/features/onboarding/general_onboarding_screen.dart
lib/features/onboarding/cp_onboarding_flow.dart
lib/features/splash/screens/…
lib/features/app/screens/main_navigation_screen.dart
```

### Cours, enregistrement, upload

```
lib/features/upload/screens/create_cours_screen.dart
lib/features/upload/screens/course_selection_screen.dart
lib/features/upload/screens/upload_choice_screen.dart
lib/features/upload/screens/upload_screen.dart
lib/features/upload/screens/record_audio_screen.dart
lib/features/upload/screens/record_audio_screen_web_safe.dart
lib/features/upload/screens/audio_sessions_screen.dart
lib/features/upload/screens/manual_entry_screen.dart
lib/features/upload/screens/create_professeur_screen.dart
lib/features/upload/screens/associate_prof_cours_screen.dart
lib/features/upload/models/audio_tracking_timeline.dart
lib/features/upload/models/audio_upload_messages.dart
lib/services/audio_upload_service.dart
lib/services/background_upload_io.dart
lib/services/background_upload_web.dart
lib/services/audio_draft_service.dart
lib/services/audio_draft_storage_io.dart
lib/services/audio_draft_storage_web.dart
lib/services/upload_keep_alive_web.dart
lib/services/upload_token_error.dart
```

### Résumés, QCM, abonnements, paiements

```
lib/features/home/screens/home_screen.dart
lib/features/home/providers/summary_provider.dart
lib/features/course/screens/course_summaries_screen.dart
lib/features/summaries/screens/all_summaries_screen.dart
lib/features/summaries/providers/…
lib/features/summary_details/screens/summary_details_screen.dart
lib/features/exercises/screens/…
lib/features/exercises/providers/personalized_exercise_provider.dart
lib/features/subscriptions/screens/subscriptions_screen.dart
lib/features/subscriptions/providers/…
lib/features/purchases/screens/…
lib/services/apple_iap/apple_iap_service_io.dart
lib/services/api_service.dart
lib/services/storage_service.dart
lib/models/user.dart
lib/models/abonnement.dart
```

---

## 4. Backend concerné

### Modèles

```
courses/models.py     Promotion, Filiere, Universite, AcademicYear, Course,
                      Session, UploadToken, Transcription, Summary, Professeur,
                      Dispense, Exercise, ExerciseQuestion, ExerciseAttempt,
                      UserPersonalizedExercise/Question/Attempt,
                      + Service/Abonnement legacy (non utilisés par les vues)
payments/models.py    Service, Abonnement, Purchase, AppleTransaction,
                      AppleNotification
users/models.py       UserProfile, CPRequest
notifications/models.py  UserDevice, AppNotification, UserNotification
security/models.py    SecurityLog, AppVersion, ResumePricingConfig
analytics/models.py   CommissionRate, PresidentMandate, CommissionPayment, Expense
```

### Vues et endpoints principaux

```
users/views.py               OTP, login, profil, complétion, suppression
courses/views.py             cours, sessions, upload, traitement, résumés,
                             validation, archive, catalogue
courses/exercise_views.py    QCM standard
courses/personalized_exercise_views.py  QCM personnalisés
payments/views.py            achats, abonnements, FlexPay, Apple
notifications/views.py       liste, compteur, détail
analytics/views.py + president.py + cp_financial.py  commissions
security/views.py            prix minimum, versions
```

### Services et tâches

```
courses/audio_processing.py  pipeline transcription + résumé
courses/soniox_service.py    transcription (actif)
courses/deepgram_service.py  legacy, non utilisé
courses/deepseek_service.py  résumés et QCM
courses/qcm_quota.py         quota QCM (modèle à réutiliser)
courses/tasks.py             traitement Celery audio
courses/auth…                jetons d'upload
payments/flexpay_integration.py, flexpay_reconciliation.py, apple_iap.py
notifications/tasks.py       notify_summary_created/available/validated
security/…                   ResumePricingConfig
```

---

## 5. Dépendances avec le système CP

1. **Permission** : `CanCreateSummary` réserve l'upload et la création de
   résumés aux CP/ADMIN ; `has_free_access()` donne l'accès gratuit aux CP.
2. **Validation** : `validate_summary_view` et `is_validated=True` contrôlent
   la visibilité au catalogue et l'achat.
3. **Catalogue** : les listes filtrent par cohorte (université, promotion,
   filière) et par `is_validated=True`.
4. **Commissions** : `analytics/commissions.py` calcule 30 % pour
   `summary.author_user`, 10 % pour le président de l'université du CP.
5. **Notifications** : `notify_summary_validated_cp` cible la cohorte du cours.
6. **Onboarding** : `cp_onboarding_flow.dart` et `cp_onboarding_completed`
   conditionnent l'accès CP.
7. **Admin** : `CourseAdmin`, `SummaryAdmin`, actions de clôture d'année.

---

## 6. À conserver / à adapter / à créer

### À conserver tel quel

- OTP SMS, JWT, rotation et blacklist des refresh tokens.
- Pipeline audio : upload, jeton d'idempotence, Soniox, DeepSeek, Celery/Redis.
- QCM et leurs quotas actuels ; consultation permanente des QCM acquis.
- FlexPay et Apple IAP (produits, flux, validation).
- Commissions CP/président et historique des barèmes.
- Archivage des années académiques et protection des achats.
- Notifications FCM et internes, anti-doublon.

### À adapter

- `Course` : ajouter un propriétaire et une portée (partagé / personnel) sans
  casser les cours existants.
- `Summary` : distinguer contenu partagé validé et contenu personnel immédiat,
  sans supprimer `is_validated`.
- Permissions d'upload : autoriser le propriétaire d'un cours personnel,
  sous quota, sans élargir l'accès aux cours partagés.
- Catalogue : exclure les contenus personnels des listes cohorte, du cache
  catalogue et des commissions.
- Onboarding : parcours public sans établissement obligatoire, conservation du
  parcours CP.
- Interface : accueil personnel, compteurs de quota, écran abonnement.

### À créer

- Identifiant public unique et permanent (`XS45`) sur le profil.
- Quotas de résumés (gratuit + abonnement) et historique des consommations.
- Formules administrables avec quota de résumés (réutiliser `Service`).
- Éventuelle base SQLite locale et synchronisation (Prompt 3).
- Sauvegarde/restauration distante chiffrée par compte.

---

## 7. Risques de régression

| Risque | Gravité | Mitigation |
|---|---|---|
| Fuite de cours/résumés personnels dans le catalogue cohorte | Critique | Portée explicite + filtres centralisés + tests d'isolation |
| Cache catalogue qui met en cache une liste personnelle | Élevé | Bypass ou clé par utilisateur pour la portée personnelle |
| Élargissement de l'upload à tous → coûts Soniox/DeepSeek et abus | Élevé | Quota atomique, plafond journalier, limites de taille/durée, rate limiting |
| Validation CP contournée par erreur sur les anciens contenus | Élevé | `scope` distinct ; les résumés legacy gardent leur workflow |
| Commissions calculées sur des contenus personnels | Élevé | Ventes uniquement via `Purchase` ; contenus personnels non achetables |
| Abonnements existants (QCM) interprétés comme abonnements résumés | Élevé | Champs de quota distincts, migration additive, pas de réutilisation du compteur QCM |
| Identifiant public en collision | Moyen | Génération serveur + contrainte unique + retry |
| Changement de téléphone = nouveau compte | Critique pour la restauration | Flux de reliaison sécurisé ou code de récupération ; à concevoir |
| SQLite introduit sans migration ni stratégie de conflits | Élevé | Prompt 3 dédié, identifiants stables, journal d'opérations idempotentes |
| Suppression de transcription côté serveur | Élevé | Décision de confidentialité + purge fournisseurs ; ne pas promettre sans audit |
| Modèles `Service`/`Abonnement` dupliqués dans `courses` | Moyen | Utiliser exclusivement `payments.models` ; nettoyage ultérieur documenté |
| Prompt mentionne Deepgram / Android IAP, le code utilise Soniox / Apple IAP | Moyen | Aligner le vocabulaire du plan sur la réalité technique |

---

## 8. Proposition de migration compatible

### 8.1 Identifiant public

```
UserProfile.public_id : CharField(max_length=8, unique=True, null=True)
```

- Génération serveur après création du profil (`XS45`, préfixe + base36).
- Backfill des profils existants dans une migration de données.
- Passe à `null=False` une fois le backfill vérifié.
- Immuable : aucun endpoint ne le modifie.

### 8.2 Cours personnels

```
Course.owner : FK(User, null=True, SET_NULL, related_name='personal_courses')
Course.scope : CharField(choices=('shared','personal'), default='shared', db_index=True)
```

- Legacy : `owner=NULL`, `scope='shared'` → aucun changement de comportement.
- Personnel : `owner=user`, `scope='personal'`, `academic_year=NULL`,
  `is_archived=False`.
- Toutes les requêtes catalogue ajoutent `scope='shared'` ; les requêtes
  personnelles ajoutent `owner=user`.
- Index `(owner, created_at)`.

### 8.3 Résumés personnels

```
Summary.scope : CharField(choices=('shared','personal'), default='shared', db_index=True)
```

- Legacy inchangé.
- Personnel : `scope='personal'`, consultable dès que `processing_status`
  réussi ; `is_validated=True` peut être posé à la création pour réutiliser
  les filtres existants, mais la portée personnelle exclut le catalogue.
- Aucun achat possible sur un résumé personnel (`Purchase` refusé côté API).

### 8.4 Quotas de résumés

Sur `payments.Service` :

```
quota_resumes_mensuel        PositiveIntegerField(default=0)
plafond_resumes_journalier   PositiveIntegerField(default=0)
```

Sur `payments.Abonnement` (figés à la création, comme les QCM) :

```
quota_resumes_mensuel, plafond_resumes_journalier,
quota_resumes_consomme, quota_resumes_periode_debut,
quota_resumes_jour, quota_resumes_jour_consomme
```

Sur `UserProfile` :

```
free_summary_quota  PositiveIntegerField(default=0)
free_summary_used   PositiveIntegerField(default=0)
```

Nouveau modèle `SummaryGenerationUsage` : `user`, `session`, `summary`,
`abonnement`, `source` (`free`/`subscription`/`admin`), `status`
(`reserved`/`completed`/`failed`/`refunded`), `period_start`, `consumed_at`,
`completed_at`, `failure_reason`, `idempotence_key` unique.

### 8.5 Reprise des données existantes

- Aucune suppression de table ni de colonne.
- Migrations additives uniquement ; valeurs par défaut compatibles.
- Les cours partagés restent visibles exactement comme avant.
- Les résumés validés et achetés restent accessibles à vie.
- Les abonnements en cours conservent leurs quotas QCM ; les nouveaux champs
  résumés démarrent à 0 tant que l'administration ne les configure pas.
- Les commissions passées ne sont pas recalculées.

---

## 9. Tests à prévoir (Prompt 5)

- Isolation : un cours personnel n'apparaît jamais dans le catalogue d'un
  autre utilisateur ni dans une réponse mise en cache.
- Quota : deux générations simultanées ne dépassent pas le quota ; un échec
  rembourse ; une requête rejouée avec la même clé d'idempotence ne consomme
  pas deux unités.
- Droits : abonnement expiré → génération bloquée, consultation des résumés
  déjà générés toujours autorisée.
- Paiements : FlexPay et Apple IAP inchangés, aucune double validation.
- CP : validation, commissions et catalogue partagé inchangés.
- Archivage : les filtres d'archives existants restent appliqués aux cours
  partagés.
- Identifiant public : unicité, immutabilité, non-exposition du téléphone.

---

## 10. Conclusion

La version CP est sauvegardée et restaurable : tag `resume-plus-cp-stable`
poussé, branche `refonte-modele-public` créée au même commit, vérification
distante effectuée.

L'architecture existante couvre déjà l'authentification OTP, le pipeline audio
Soniox/DeepSeek/Celery, les quotas QCM, les paiements et les commissions. La
réforme peut être réalisée de façon additive : portée des cours/résumés,
identifiant public, quotas de résumés et historique, sans supprimer ni
réécrire les données CP.

Deux points nécessitent une décision avant le Prompt 2 :

1. **Changement de téléphone** : l'identité de compte repose uniquement sur le
   numéro ; la restauration sur un nouveau numéro exige un mécanisme de
   reliaison ou de code de récupération.
2. **Confidentialité des transcriptions** : le serveur conserve aujourd'hui
   transcriptions et résumés. Un stockage « local uniquement » imposerait une
   purge serveur et une vérification des copies chez Soniox/DeepSeek.

Aucune modification fonctionnelle n'a été commencée, conformément au Prompt 1.
