# Audit — refonte du modèle public de Muhtasari+

Date : 2026-12-13
Périmètre : parcours réel après OTP, création de cours, audio, transcription,
résumés, abonnements, paiements, SQLite, E2EE.
**Aucun code n'a été modifié dans cette étape.**

Méthode : lecture du code Flutter et Django, vérification des permissions,
des écrans accessibles et des appels réellement effectués. Un endpoint ou un
modèle existant n'est pas considéré comme « fonctionnel » s'il n'est pas
atteignable dans le parcours utilisateur.

---

## 1. Synthèse

Le backend de l'espace personnel est largement prêt : un étudiant peut créer
un cours personnel, y déposer un audio et obtenir un résumé personnel sans
validation CP. **Mais le parcours Flutter reste bloqué par l'ancienne logique
CP** :

- le bouton « + » est réservé aux CP/ADMIN ;
- l'écran de création/upload n'est atteignable que par ce bouton ;
- le jeton d'upload d'arrière-plan exige encore le rôle CP ;
- la création manuelle de résumé exige encore le rôle CP ;
- le profil est considéré « incomplet » tant que l'université/filière/
  promotion ne sont pas remplies, ce qui renvoie l'utilisateur public vers
  l'onboarding à chaque connexion OTP ;
- la logique d'abonnement aux **générations de résumés** n'existe pas : seuls
  les quotas QCM existent ;
- la conversion FC/USD avec taux administrable n'existe pas ;
- SQLite ne couvre que la création initiale des cours ;
- l'E2EE est présent mais désactivé et **non branché** au parcours audio.

Conclusion : la refonte n'est pas terminée du point de vue utilisateur. Le
socle backend est réutilisable ; les corrections sont principalement des
permissions, des points d'entrée UI et le module abonnement/quotas.

---

## 2. Tableau d'audit

| # | Fonctionnalité | État | Preuves / blocage |
|---|---|---|---|
| 1 | Inscription/connexion OTP | **Fonctionnelle** | `users/views.py` OTP, JWT ; écrans phone/OTP |
| 2 | Onboarding après OTP | **Partiel** | `profile_complete` dépend encore de la cohorte (`users/views.py:800`) → boucle pour un utilisateur sans université |
| 3 | Création du premier cours | **Fonctionnelle** | `GeneralOnboardingScreen` → `CreateCoursScreen(firstRun)` → `PersonalCourseService` |
| 4 | Ajout de plusieurs cours | **Backend OK, UI bloquée** | Backend `course-list` crée des cours personnels ; aucun « + » pour un étudiant |
| 5 | Bouton « + » | **Absent pour l'utilisateur ordinaire** | `home_screen.dart:579-592` : FAB seulement si `CP` ou `ADMIN` |
| 6 | Accès à l'enregistrement audio | **Inaccessible** | `UploadChoiceScreen` n'est atteignable que par le FAB CP ; micro du header masqué pour `ETUDIANT` (`home_screen.dart:818`) |
| 7 | Envoi audio et transcription | **Partiel** | Backend `upload_audio_session`/`process_audio_session` accepte le propriétaire personnel ; mais `create_upload_token` reste `CanCreateSummary` (`courses/views.py:968`) et le prix minimal bloque un prix 0 (`courses/views.py:1037-1045`) |
| 8 | Génération/consultation des résumés | **Backend OK, UI bloquée** | `audio_processing` crée un résumé `scope=personal` validé ; les écrans d'upload sont inaccessibles ; la création manuelle (`POST /summaries/`) reste CP-only (`courses/views.py:544`) |
| 9 | Abonnements, quotas, durées | **Partiel** | `Service`/`Abonnement` n'ont que des quotas QCM (`quota_qcm_*`) ; aucun quota de résumés, aucune consommation/historique |
| 10 | Paiement FC et USD | **Partiel** | `Service.currency` existe ; FlexPay envoie `service.currency` mais aucun taux de change administrable ni conversion ; pas de contrôle d'affichage vs montant |
| 11 | Payer un abonnement pour une autre personne | **Fonctionnel** | `ServiceCard` + `PaymentRecipientSelector` + `beneficiary_phone` ; `_process_subscription_payment` attribue au bénéficiaire |
| 12 | Restrictions héritées CP | **Partiellement levées** | Backend cours/résumés personnels OK ; permissions upload token / création manuelle / écrans UI encore CP |
| 13 | SQLite et synchronisation | **Partiel** | `PersonalCourseService` utilisé seulement en `firstRun` ; CRUD normal passe par l'API ; aucun cache local des résumés/QCM |
| 14 | E2EE | **Implémenté mais non branché** | `E2EE_ENABLED=False` ; `E2eeJobService` n'est appelé par aucun écran ; si activé, le parcours audio actuel ne fournit pas de clé éphémère |

---

## 3. Constats détaillés

### 3.1 Boucle d'onboarding pour un profil public

`verify_otp_view` calcule :

```python
profile_complete = has_universite and has_promotion and has_filiere
```

Même après la refonte, un étudiant qui laisse la cohorte facultative est
renvoyé vers `ProfileCompletionScreen` à chaque nouvelle connexion OTP. Le
formulaire le permet, mais le backend le considère incomplet.

### 3.2 Bouton « + » et parcours d'upload

`home_screen.dart` :

```dart
floatingActionButton: ... (_userRole == 'CP' || _userRole == 'ADMIN'
    ? FloatingActionButton(... UploadChoiceScreen ...)
    : null)
```

Un étudiant n'a donc aucun point d'entrée vers :

- `UploadChoiceScreen` ;
- `RecordAudioScreen` ;
- `AudioSessionsScreen` (le micro du header est aussi masqué).

Seul l'onboarding initial crée des cours ; ensuite, aucun « + ».

### 3.3 Permissions backend encore CP

- `POST /api/courses/sessions/upload-token/` : `CanCreateSummary` → 403 pour
  un étudiant, ce qui casse l'upload d'arrière-plan (WorkManager/URLSession)
  utilisé par l'application.
- `POST /api/courses/summaries/` : `CanCreateSummary` → 403 pour la saisie
  manuelle depuis `ManualEntryScreen`.
- L'upload direct `/upload-audio/` est ouvert au propriétaire personnel, mais
  il exige un `summary_price >= 500`, même pour un contenu personnel qui ne
  sera pas vendu.

### 3.4 Génération personnelle

Le pipeline existant fonctionne : session personnelle → Soniox → DeepSeek →
`Summary(scope='personal', is_validated=True)`. Le résumé est visible par son
propriétaire et n'est pas achetable. En revanche, aucun écran accessible ne
permet de lancer ce parcours après l'onboarding.

### 3.5 Abonnements et quotas

Le modèle actuel ne connaît que le quota QCM :

```
Service.quota_qcm_mensuel
Service.plafond_qcm_journalier
Abonnement.quota_qcm_*
```

Il n'existe pas de :

- quota de générations de résumés ;
- compteur de consommations ;
- historique des générations (succès/échec/remboursement) ;
- droits de consultation permanente des résumés/QCM après expiration
  (le code de déchiffrement local n'est pas encore branché).

### 3.6 Devises et conversion

`Service.currency` accepte CDF et USD. FlexPay envoie `service.currency` et
`service.price`. Il n'existe pas de modèle de taux de change administrable, ni
de conversion contrôlée entre affichage, montant payé et abonnement activé.
Les achats Apple utilisent leurs propres champs `apple_price`/`apple_currency`.

### 3.7 Paiement pour autrui

Le parcours existe déjà pour les abonnements : sélection du bénéficiaire,
`beneficiary_phone`, création de l'`Abonnement` au nom du bénéficiaire,
historique `payer`. Il devra être conservé et testé avec la nouvelle logique
de quotas.

### 3.8 SQLite et synchronisation

`PersonalCourseService` (SQLite + file d'opérations) n'est utilisé que dans
`CreateCoursScreen(firstRun)`. Le reste de l'application crée les cours via
l'API directe. Les résumés, QCM, tentatives et audios ne sont pas stockés dans
SQLite ni synchronisés.

### 3.9 E2EE

Le socle E2EE est déployé mais `E2EE_ENABLED=False`. `E2eeJobService` n'est
appelé par aucun écran d'enregistrement. Si l'interrupteur passait à `True`
sans branchement, `process-audio` exigerait une clé éphémère que l'application
ne fournit pas : la génération personnelle échouerait.

---

## 4. Ce qui fonctionne déjà et doit être conservé

- OTP, JWT, jetons d'upload et idempotence.
- Création de cours personnels côté backend, isolation par propriétaire.
- Ajout de plusieurs cours côté backend.
- Upload/process audio autorisé au propriétaire d'un cours personnel.
- Résumé personnel sans validation CP, non achetable.
- Pipeline Soniox/DeepSeek/Celery existant.
- Quotas QCM, abonnements, renouvellement.
- Paiement pour une autre personne (abonnement).
- Paiement FlexPay et Apple IAP.
- SQLite pour les cours (première étape), file de synchronisation.
- E2EE, migration, audit et purge (désactivés).

---

## 5. Plan de correction proposé (étape 2, sans implémentation)

### 5.1 Backend — permissions et parcours

1. `verify_otp_view` : considérer un étudiant comme complet dès que
   prénom/nom sont renseignés et que `profile_update_required=False`, sans
   exiger la cohorte. Conserver l'exigence de cohorte pour CP/ADMIN.
2. `create_upload_token` : autoriser tout utilisateur authentifié ; vérifier
   ensuite, dans `upload_audio_session`, l'accès au cours (CP/ADMIN ou
   propriétaire personnel).
3. `upload_audio_session` : ne pas appliquer le prix minimum à un cours
   personnel ; accepter `summary_price=0`.
4. `SummaryListCreateView` POST : autoriser la création manuelle sur un cours
   personnel possédé ; conserver CP/ADMIN pour le catalogue partagé.
5. Vérifier les endpoints `retry`, `audio-file`, `serve-audio`, `sessions`
   pour le propriétaire personnel.
6. Conserver la validation CP uniquement pour les contenus partagés.

### 5.2 Flutter — accès réel

1. Afficher le bouton « + » pour tous les rôles. Pour un étudiant, il ouvre un
   menu simplifié : « Enregistrer un cours », « Importer un audio »,
   « Créer un cours », « Mes cours ».
2. Adapter `UploadChoiceScreen` : masquer les options CP (professeur,
   association) pour un étudiant, ou les rendre non bloquantes.
3. Afficher le micro du header pour les étudiants ou passer par le « + ».
4. Après `firstRun`, proposer « Enregistrer mon premier cours » en plus de
   « Continuer vers l'accueil ».
5. Ajouter un accès « Mes cours » listant les cours personnels.
6. Éviter de rediriger un étudiant sans cohorte vers le profil à chaque OTP.

### 5.3 Abonnements et quotas

Ajouter, de façon additive :

```
Service.quota_resumes_mensuel
Service.plafond_resumes_journalier
Abonnement.quota_resumes_* (figés à la création)
UserProfile.free_summary_quota / used
SummaryGenerationUsage (source, statut, période, idempotence)
```

Consommation atomique au lancement du traitement, remboursement en cas
d'échec, historique, administration Django. Ne pas toucher aux quotas QCM.

### 5.4 Devises

Ajouter un modèle de taux de change administrable (`taux`, devise source/cible,
date d'effet, actif) et l'appliquer dans l'initiation FlexPay. Vérifier que le
montant affiché, envoyé et enregistré est identique, avec la devise et le taux
tracés sur `Purchase`.

### 5.5 SQLite et E2EE

- Étendre `PersonalCourseService` à toutes les créations/modifications de
  cours, pas seulement `firstRun`.
- Prévoir le cache local des résumés/QCM et la reprise hors ligne (étape
  ultérieure).
- Avant toute activation `E2EE_ENABLED=True`, brancher `E2eeJobService` dans
  l'écran d'enregistrement et stocker les résultats en blobs E2EE. Sinon,
  laisser l'interrupteur à `False`.

---

## 6. Scénarios de test à exécuter après correction

### Scénario A — nouvel utilisateur
OTP → préférences facultatives (passables) → premier cours obligatoire →
accueil → « + » → deuxième cours.

### Scénario B — utilisateur ordinaire
Compte sans rôle CP → créer un cours → enregistrer un audio → transcription →
résumé → consultation → QCM (selon abonnement). Aucune demande CP.

### Scénario C — abonnement
Formules affichées (prix, durée, quota) → souscription FC → vérifier montant,
devise, activation → souscription USD → conversion/taux → consommation du
quota → échec technique remboursé → expiration : consultation toujours
possible, génération bloquée.

### Scénario D — paiement pour autrui
Payer un abonnement pour un autre compte → abonnement au bénéficiaire →
confirmation au bénéficiaire → historique payeur/bénéficiaire → pas de double
activation.

### Scénario E — non-régression
Anciens comptes CP, catalogue historique, achats, QCM, SQLite, synchronisation,
FlexPay, Apple IAP, notifications, Android/iOS/PWA.

---

## 7. Décisions nécessaires avant l'implémentation

1. **Quota de résumés** : nombre de générations incluses, prix, durée,
   éventuel quota gratuit initial.
2. **Prix d'un contenu personnel** : confirmer qu'il est toujours gratuit à la
   génération (aucun prix minimum).
3. **Conversion FC/USD** : source du taux (administration manuelle, taux fixe,
   ou API externe) et arrondi.
4. **Validation CP** : confirmer qu'elle disparaît totalement du parcours
   personnel et reste uniquement pour le catalogue partagé.
5. **E2EE** : maintenir `E2EE_ENABLED=False` jusqu'au branchement complet du
   parcours audio, ou planifier ce branchement avant l'activation.

---

## 8. Conclusion

L'audit confirme le diagnostic : la refonte a surtout livré l'onboarding et le
socle backend, mais **le parcours réel d'un utilisateur ordinaire reste bloqué
par les anciennes restrictions CP et par l'absence du module abonnement/
quotas**. Aucun code n'a été modifié ici. Les corrections proposées sont
ciblées et réutilisent le pipeline existant.

Prochaine étape : valider le plan et les cinq décisions du §7, puis implémenter
par lots (permissions backend, accès UI « + »/audio, quotas, devises, SQLite/
E2EE) avec tests après chaque lot.
