# Corrections — création de cours, abonnements, paramètres et sauvegarde

Date : 2026-12-13

## 1. Écran blanc à la création d'un cours

**Cause** : la liste locale SQLite fournissait `id = client_id` (UUID String),
alors que `_buildCourseCard` faisait `c['id'] as int`. L'exception levée pendant
le rendu provoquait l'écran blanc.

**Correction** : `CreateCoursScreen` utilise `local_id` (entier) pour l'affichage
et conserve `_clientId` (UUID) pour la synchronisation, l'édition et la
suppression. `flutter analyze` et les tests passent.

## 2. Doublons de cours

- Détection locale normalisée (casse, accents, espaces) dans
  `PersonalCourseService`.
- Détection serveur normalisée dans `courses/personal.py`, utilisée par l'API
  et la synchronisation.
- Protection contre deux créations simultanées : verrou
  `select_for_update` sur l'utilisateur dans `perform_create` et dans
  `sync_views` avant la vérification de doublon.
- Deux utilisateurs différents peuvent créer le même nom.

## 3. Abonnement au lieu de l'achat individuel

- Le bouton « Acheter maintenant » des détails de résumé devient
  « Voir les abonnements » et ouvre `SubscriptionsScreen`.
- Le prix individuel est remplacé par « Accès via abonnement ».
- Les transactions historiques restent intactes.

### Formules configurables

Ajout sur `Service` et `Abonnement` de :

```
allow_summary_generation  (défaut False)
allow_qcm_generation      (défaut True, compatibilité QCM)
```

Les quotas de résumés et QCM restent indépendants. Une formule « Résumés »,
« QCM » ou « Résumés + QCM » se configure uniquement par ces drapeaux et les
quotas, sans nouveau code. Les abonnements existants gardent l'accès QCM ; les
résumés nécessitent une formule autorisant explicitement la génération.

`summary_quota` ne sélectionne que les abonnements `allow_summary_generation`.
`qcm_quota` ne sélectionne que `allow_qcm_generation`.

Migration : `payments.0014_abonnement_allow_qcm_generation_and_more`.

## 4. Paramètres — chevauchements

- Titres de section dans un `Expanded` avec `maxLines` et ellipse.
- Nom et e-mail du profil limités à deux lignes avec ellipse.
- Rôle traduit en français (« Étudiant », « Chef de Promotion », etc.) au lieu
  du code brut anglais.
- Aucun changement du design général.

## 5. Sauvegarde et restauration

**Causes** :
- les endpoints de clé E2EE étaient bloqués par `E2EE_ENABLED=False` (503),
  alors que la sauvegarde exige une UMK ;
- la sauvegarde exigeait une clé locale sans proposer l'activation ;
- la restauration remplaçait les cours locaux sans confirmation ;
- la sauvegarde ne contenait pas les blobs E2EE (résumés/QCM).

**Corrections** :
- `GET/PUT /api/auth/e2ee/key/` reste disponible même quand la génération
  E2EE est désactivée ; seuls les endpoints de contenus/jobs restent bloqués.
- Première sauvegarde : activation automatique de l'enveloppe UMK avec le code
  fourni, puis sauvegarde.
- Sur un appareil existant : déverrouillage avec le code.
- Restauration : confirmation explicite avant remplacement, messages d'erreur
  précis.
- Le payload de sauvegarde inclut désormais `e2ee_contents` (blobs chiffrés)
  en plus des cours ; la restauration les réinsère.
- Le secret de récupération n'est jamais envoyé au serveur.

## 6. Tests

- Backend : **226/226 OK** (users, payments, courses, public flow, quotas,
  personal sync, notifications).
- Flutter : **168/168 OK**.
- `manage.py check` et `makemigrations --check` : OK.
- Tests dédiés : création de cours personnelle, doublon, upload prix 0,
  création manuelle, OTP sans cohorte, quotas, conversion USD/CDF, restauration
  cryptographique.

## 7. Déploiement

- Migrations appliquées : `payments.0014` (0012/0013 et `courses.0038` déjà
  appliquées).
- Backend copié, WSGI rechargé, `/api/health/` 200.
- Sauvegardes : `db_pre_e2ee_20261213_192018.dump`,
  `backend_pre_e2ee_20261213_192018.tar.gz`,
  `pwa_pre_fix_20261213_192020.tar.gz`.
- PWA 1.1.38+88 déployée ; `version.json` live = 1.1.38 / 88.
- AAB 1.1.38 (88) : construit, signature vérifiée.
  SHA-256 : `5dd060efff2e58ab15e2a3d668631f02427619120a2dece43e68c9936f82da03`.

## 8. Reste à vérifier sur appareils réels

- Création de cours, ajout du deuxième cours et synchronisation hors ligne.
- Test de sauvegarde puis restauration sur un appareil vierge.
- Souscription aux trois types de formules et contrôle des quotas.
- Affichage Paramètres sur petits écrans.
- Upload/génération personnelle avec la nouvelle formule.
