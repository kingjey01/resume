# Audit et corrections — Muhtasari+ (Android & PWA)

Date : 2026-11-20
Périmètre : recherche, file/timeline de traitement, notifications CP.
Corrections testées, puis backend et PWA déployés le 2026-11-20.

Il n'existe aucun écran nommé « Diwans » dans le code. Tous les champs de
recherche réellement présents ont été audités : Accueil, onglet Résumé,
résumés d'un cours, Validation CP, Notifications, Achats et sélection de cours.

---

## 1. Recherche — causes et corrections

### Constat

- Les 7 champs utilisaient déjà le même `SearchDebouncer` (400 ms, 3 caractères
  utiles, annulation du timer, non-réémission).
- Deux écrans n'étaient pas réellement harmonisés :
  - **Achats** : le champ filtrait uniquement les pages déjà chargées. Un achat
    présent en page 3 était introuvable tant qu'on n'avait pas fait défiler.
  - **Boutons « effacer »** de Résumés, résumés d'un cours et Achats : le texte
    était vidé mais `_searchDraft` restait rempli, donc la croix restait
    affichée et l'état visuel ne correspondait plus au champ.
- La pagination par offset peut renvoyer deux fois le même élément si une ligne
  est insérée entre deux pages (doublons visibles au défilement).
- Dans Notifications, `loadMore()` pouvait empiler une page pendant qu'une
  recherche était en cours.

### Corrections

- **Recherche serveur des achats** :
  - `GET /purchases/?search=` filtre le titre du résumé, le nom du service ou
    la référence de transaction, sur toutes les pages.
  - `GET /summaries/achetes/?search=` utilise le `SearchFilter` DRF déjà
    déclaré sur la vue.
  - `PurchasedSummariesNotifier` transmet la recherche, repart en page 1,
    protège les réponses par génération et masque les anciens résultats.
- **Suppression du double filtrage local** dans l'écran Achats : le serveur est
  l'unique autorité ; un filtre local sur les pages chargées masquait des
  résultats.
- **Nouveau `appendUnique()`** (`lib/utils/unique_append.dart`) appliqué à toutes
  les listes paginées : Résumés, résumés d'un cours, Validation, Notifications,
  Achats. Aucun doublon d'identifiant n'est ajouté.
- **Boutons d'effacement** : texte, brouillon et requête appliquée sont remis à
  zéro ensemble (Résumés, résumés d'un cours, Achats).
- **Notifications** : `loadMore()` est bloqué tant qu'une recherche ou une
  actualisation est en cours ; la liste ouverte se rafraîchit à l'arrivée d'un
  nouveau push sans attendre un geste manuel.

Aucun nouveau moteur de recherche, aucun cache supplémentaire, aucune règle
métier modifiée.

---

## 2. File / timeline — causes et corrections

### Constat

La timeline avait bien 8 lignes, mais pas les 8 étapes réelles :

- « Audio reçu » et « En attente de transcription » étaient deux étapes alors
  que le backend les reçoit ensemble ;
- la validation et la publication étaient fusionnées en une seule ligne ;
- la validation était attribuée au **professeur**, alors que c'est le **CP**
  qui valide et publie ;
- la timeline n'était affichée que sur la PWA (`kIsWeb`), jamais sur Android.

### Corrections

`AudioTrackingTimeline` expose maintenant exactement :

1. Audio reçu par le serveur — En attente de transcription
2. Transcription en cours
3. Transcription terminée
4. Résumé en attente de génération
5. Résumé généré
6. Résumé en attente de validation du CP
7. Résumé validé par le CP — En attente de publication
8. Résumé publié — Disponible aux étudiants

Les index d'état, les détails et les cas d'échec ont été réalignés. La timeline
est affichée sur **Android et PWA** (même source de statuts).

Point de vérité : le backend ne possède qu'un champ `Summary.is_validated`.
La validation publie immédiatement ; les étapes 7 et 8 sont donc marquées
terminées ensemble, avec le détail « La validation du CP publie immédiatement
le résumé ». Aucun statut fictif n'a été ajouté.

---

## 3. Notifications — causes et corrections

### Cause 1 — pas de push de confirmation au CP après validation

`validate_summary_view` ne créait que la diffusion de cohorte. Aucune
notification personnelle n'était adressée au CP qui venait de valider.

**Correction** : nouvelle tâche idempotente
`notify_summary_validated_cp(summary_id, cp_user_id)` :
- notification « ✅ Résumé validé » ;
- `UserNotification` + envoi FCM ;
- relance Celery sans doublon (même notification, même lien utilisateur).

### Cause 2 — le CP pouvait être exclu de la publication

La diffusion « Nouveau résumé disponible » ne recevait pas `sender_id`. Le CP
n'était destinataire que si son profil correspondait exactement aux
`universite_id` / `filiere_id` / `promotion_id` du cours. Un profil incomplet,
un cours rattaché à plusieurs cohortes ou un admin validateur pouvait donc le
laisser hors ciblage.

**Correction** :
- `validate_summary_view` transmet `sender_id=request.user.id` ;
- `create_and_send_notification` ajoute explicitement l'expéditeur actif aux
  destinataires s'il n'est pas déjà ciblé ;
- les étudiants de la cohorte restent ciblés sans changement ;
- le résumé manuel créé par un CP transmet aussi `sender_id`.

Le CP reçoit donc :
1. sa confirmation personnelle à la validation ;
2. la publication « Nouveau résumé disponible », comme les étudiants.

### Cause 3 — abonnements FCM dupliqués

`FcmService.initialize()` pouvait être appelé plusieurs fois (démarrage, login,
invitation PWA). Chaque appel réinstallait `onMessage` et `onTokenRefresh` :
notifications locales en double et enregistrements de jeton concurrents.

**Correction** : garde d'initialisation Web et mobile ; les listeners ne sont
installés qu'une fois.

### Audit des autres maillons

Vérifiés sans régression supplémentaire :

- enregistrement / réaffectation / désactivation des jetons
  (`register_device`, `unregister_device`) ;
- suppression des jetons invalides dans `send_fcm_notification` ;
- tâche Celery et file Redis ;
- service worker Web `firebase-messaging-sw.js` ;
- canal Android `resume_plus_notifications`, permission `POST_NOTIFICATIONS` ;
- activation des notifications Web depuis Paramètres et l'invitation PWA.

Conditions serveur à ne pas oublier : `FIREBASE_CREDENTIALS_PATH` doit être
renseigné et le worker Celery doit être redémarré après déploiement. Sur iPhone,
le push Web exige la PWA installée (iOS 16.4+) et la permission accordée.

---

## 4. Fichiers modifiés

### Flutter

```
lib/features/upload/models/audio_tracking_timeline.dart
lib/features/upload/screens/audio_sessions_screen.dart
lib/features/purchases/screens/purchases_screen.dart
lib/features/summaries/providers/purchased_summaries_provider.dart
lib/features/summaries/providers/summary_feed_provider.dart
lib/features/summaries/screens/all_summaries_screen.dart
lib/features/course/screens/course_summaries_screen.dart
lib/features/validation/screens/validation_screen.dart
lib/features/notifications/providers/notification_provider.dart
lib/services/api_service.dart
lib/services/fcm_service.dart
lib/utils/unique_append.dart                          (nouveau)
test/audio_tracking_timeline_test.dart
test/unique_append_test.dart                         (nouveau)
```

### Backend

```
backend/courses/views.py
backend/courses/signals.py
backend/notifications/tasks.py
backend/payments/views.py
backend/courses/test_validate_summary.py
backend/notifications/test_notification_logic.py
backend/payments/tests.py
backend/NOTIFICATIONS_LOGIC.md
```

Aucune migration générée (`makemigrations --check` : « No changes detected »).

---

## 5. Tests exécutés

| Test | Résultat |
|---|---|
| `flutter test` (suite complète) | **142/142 OK** |
| Timeline + `appendUnique` + debounce ciblés | **18/18 OK** |
| `flutter analyze` (lib + tests modifiés) | **aucune erreur** |
| `manage.py check` | OK |
| `makemigrations --check --dry-run` | aucune modification |
| Backend : courses, validation, notifications, paiements | **77/77 OK** |

Tests non réalisés : appareil Android réel, iPhone réel, réception push réelle
avec appareil, parcours PWA installée sur un appareil physique.

---

## 6. Déploiement effectué (2026-11-20)

### Backend

Fichiers copiés et vérifiés par SHA-256 (local = distant) :

```
backend/courses/views.py
backend/courses/signals.py
backend/notifications/tasks.py
backend/payments/views.py
```

- sauvegarde préalable :
  `backend/backup_deploy_audit_20261120_202425/` ;
- `manage.py check` : OK ;
- import de `notify_summary_validated_cp` : OK ;
- worker Celery redémarré (nouveau PID), ping OK, nouvelle tâche visible dans
  `inspect registered` ;
- Firebase confirmé côté serveur (`project_id=resumeplus-2d47f`) ;
- mod_wsgi rechargé (`touch backend/wsgi.py`) ;
- `https://resumecours.gestionhospitaliare.site/api/health/` → **200** ;
- aucune nouvelle migration. `courses.0033_summary_summary_valid_created_idx`
  était déjà appliquée sur le serveur.

### PWA

- build `1.1.24+74`, `firebase-config.js` sans placeholder ;
- déployée dans `/home/jey/resumecours.gestionhospitaliare.site/pwa` ;
- sauvegarde : `pwa.backup.20261120_203114/` ;
- SHA-256 identiques local/serveur pour les 7 fichiers clés ;
- `https://app.muhtasari.com/` → **200 text/html** ;
- `/version.json` → **1.1.24+74** ;
- `/sw.js` et `/firebase-messaging-sw.js` → **200** ;
- `main.dart.js` servi identique au build local ;
- l'ancien domaine sert aussi la version 1.1.24+74.

### Android

- AAB : `build/app/outputs/bundle/release/app-release.aab` (71 Mo) ;
- `versionCode=74`, `versionName=1.1.24` (manifest vérifié) ;
- signature vérifiée (`jarsigner`, sortie 0) ;
- SHA-256 :
  `95e845a158823a1868ae3631f8141f54a0d12e101758d3f4e39627a92a6c8130` ;
- **aucun envoi sur Google Play**. À téléverser manuellement dans la console
  Play si nécessaire.
