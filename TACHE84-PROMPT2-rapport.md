# Prompt 2 — Nouvelle expérience utilisateur, authentification et onboarding

Date : 2026-12-12
Branche : `refonte-modele-public`
Référence stable : tag `resume-plus-cp-stable` → `f8326a7` (inchangé)
Statut : **implémenté localement, testé, non déployé.**

---

## 1. Décisions appliquées

- **Soniox et DeepSeek conservés** : aucun changement du pipeline audio.
- **Profil allégé** : les informations de cohorte deviennent facultatives pour
  un étudiant ; elles restent obligatoires pour un CP/ADMIN.
- **Identifiant public** : généré côté serveur, unique, permanent, sans lien
  avec le téléphone, affiché dans le profil et sur l'accueil.
- **Langue préférée** : champ facultatif `fr` / `en` / `sw`.
- **SQLite, chiffrement et synchronisation** : non commencés, conformément à la
  consigne. Le code backend existant n'a pas été modifié pour ces sujets.

---

## 2. Backend modifié

### Identifiant public

```
users/models.py
  UserProfile.public_id  CharField(8, unique, editable=False)
  UserProfile.preferred_language  CharField(choices fr/en/sw, default fr)
  UserProfile.generer_public_id()  → « XS » + 4 caractères alphanumériques
  UserProfile.save()  → attribue l'identifiant à la première sauvegarde,
                        l'ajoute à update_fields si nécessaire, ne le change plus
users/serializers.py
  UserProfileSerializer expose public_id et preferred_language
users/views.py
  /api/auth/otp/verify/ renvoie aussi public_id
  /api/auth/profile/update/ accepte preferred_language
```

### Profil allégé

`/api/auth/profile/complete/` :

- prénom et nom restent obligatoires ;
- `universite_id`, `promotion_id`, `filiere_id` deviennent facultatifs pour un
  étudiant ; les trois restent obligatoires pour un CP/ADMIN ;
- l'année académique active n'est rattachée que si l'université est fournie ;
- le username de secours utilise le suffixe `muhtasari` sans université ;
- `preferred_language` est validée (`fr`, `en`, `sw`).

### Migrations

```
users/0015_userprofile_preferred_language_userprofile_public_id.py
users/0016_backfill_public_id.py   (attribution aux profils existants)
```

Aucune migration destructive ; aucune donnée CP supprimée.

### Tests backend ajoutés

`users/tests.py` → `PublicIdAndOnboardingTest` :

- format et permanence de l'identifiant public ;
- exposition dans `/api/auth/user/` ;
- profil étudiant sans cohorte accepté ;
- profil CP sans cohorte refusé ;
- langue invalide refusée.

---

## 3. Flutter modifié

### Onboarding d'entrée

`lib/features/onboarding/onboarding_screen.dart`

- 4 pages centrées sur le parcours personnel : créer ses cours, enregistrer ou
  importer, transcription/résumé, QCM et progression ;
- conservation de la forme, des animations, du bouton « Passer » et du
  mécanisme d'affichage unique.

### Onboarding général

`lib/features/onboarding/general_onboarding_screen.dart`

- textes remplacés par la présentation de l'espace personnel ;
- après « Continuer », redirection vers l'écran « Créez vos premiers cours »
  au lieu de l'accueil.

### Création initiale des cours

`lib/features/upload/screens/create_cours_screen.dart`

- nouveau mode `firstRun` : titre « Créez vos premiers cours », bouton
  « Passer », bouton « Continuer vers l'accueil » ;
- création de plusieurs cours ;
- **modification** d'un cours (nouvelle boîte de dialogue et `PATCH`) ;
- suppression existante conservée, avec la protection « résumé générique ».

`lib/services/api_service.dart`

- nouvelle méthode `updateCourse(courseId, nom, description)` → `PATCH /api/courses/<id>/`.

### Profil

`lib/features/auth/screens/profile_completion_screen.dart`

- validators de cohorte conditionnels : facultatifs pour un étudiant,
  obligatoires pour un CP/ADMIN ;
- libellés « (facultatif) » pour l'étudiant ;
- nouveau sélecteur de langue préférée ;
- `preferred_language` envoyé à `/api/auth/profile/complete/`.

### Identifiant public

```
lib/models/user.dart                     publicId, preferredLanguage
lib/features/account/screens/account_screen.dart   badge « ID XS… »
lib/features/home/screens/home_screen.dart         « ID XS… » sous le titre
```

`home_screen.dart` ne force plus la complétion du profil pour un étudiant dont
la cohorte est vide ; la redirection reste active pour un CP/ADMIN incomplet.

### Tests Flutter

`test/onboarding_buttons_test.dart` mis à jour pour les 4 pages et les nouveaux
textes.

---

## 4. Fichiers modifiés

Backend :

```
backend/users/models.py
backend/users/serializers.py
backend/users/views.py
backend/users/tests.py
backend/users/migrations/0015_userprofile_preferred_language_userprofile_public_id.py
backend/users/migrations/0016_backfill_public_id.py
```

Flutter :

```
lib/models/user.dart
lib/services/api_service.dart
lib/features/account/screens/account_screen.dart
lib/features/home/screens/home_screen.dart
lib/features/auth/screens/profile_completion_screen.dart
lib/features/onboarding/onboarding_screen.dart
lib/features/onboarding/general_onboarding_screen.dart
lib/features/upload/screens/create_cours_screen.dart
test/onboarding_buttons_test.dart
```

---

## 5. Tests et résultats

```
Backend complet :
  courses.tests + payments + users + analytics + notifications : 169/169 OK

Migration :
  makemigrations --check : aucune modification détectée
  manage.py check : OK
  users.0015 + users.0016 appliquées localement : OK

Flutter :
  flutter test : 151/151 OK
  flutter analyze (fichiers modifiés) : 0 erreur
```

---

## 6. Points reportés ou non couverts

1. **Code de récupération personnel + e-mail facultatif** : décision validée,
   mais l'implémentation est reportée à la phase sauvegarde/chiffrement, car
   la restauration doit être conçue avec le chiffrement des données locales.
2. **Besoins et préférences d'utilisation** : seule la langue est implémentée.
   Un champ supplémentaire pourra être ajouté sans migration lourde.
3. **Création de cours sans cohorte** : l'écran fonctionne et propose
   « Passer », mais l'API de cours reste liée à la cohorte. Un étudiant sans
   université/filière/promotion ne pourra pas créer de cours tant que la portée
   personnelle (Prompt 3) n'est pas en place.
4. **SQLite, chiffrement, synchronisation** : non commencés.
5. **Déploiement** : aucun. Les migrations `users.0015`/`0016` et les fichiers
   ci-dessus devront être déployés après validation ; le PWA/AAB devra être
   reconstruit pour les changements Flutter.

---

## 7. Confirmation de sauvegarde

Le tag `resume-plus-cp-stable` pointe toujours sur `f8326a7`, avant toute
modification du Prompt 2. La version CP reste donc restaurable à tout moment.
