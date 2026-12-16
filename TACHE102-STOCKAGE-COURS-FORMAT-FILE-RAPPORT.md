# Stockage local, ouverture des cours, format DeepSeek, file d'attente — rapport

Date : 2026-12-16

## 1. Stockage personnel local-first et indépendance du serveur

### Causes identifiées

- Les résumés personnels n'étaient archivés localement (avec audio,
  transcription, session) que lorsqu'on ouvrait le résumé ou la file ; la
  liste d'accueil ne déclenchait rien → les données restaient sur le serveur
  tant que le résumé n'était pas ouvert.
- L'accueil lisait les résumés récents **uniquement depuis le serveur** (le
  stockage local n'était utilisé qu'en cas d'erreur réseau) : après la purge
  serveur consécutive à la confirmation, les résumés semblaient disparaître.
- `confirm-local` supprimait le cours temporaire serveur quand il n'avait plus
  de session ; le client ne conservait pas une identité locale indépendante.

### Corrections

- **Archivage automatique dès réception d'un résumé personnel** :
  `ApiService.getSummariesPage` (liste) et `getSummaryById` enregistrent le
  résumé puis lancent `PersonalArchiveService.archiveSession` (résumé + QCM +
  transcription + audio + session, relecture vérifiée, puis `confirm-local`).
- **Accueil local-first** : `recentSummariesProvider` fusionne toujours les
  résumés serveur et les résumés personnels locaux (dédoublonnés par id,
  filtrés par propriétaire) → un résumé confirmé reste affiché après
  actualisation/fermeture même si le serveur l'a purgé.
- **Indépendance du cours local** : les cours personnels utilisent un
  identifiant négatif local quand ils n'ont pas d'identifiant serveur ; le
  cours local n'est jamais supprimé par une opération serveur. La suppression
  serveur (catalogue public ou cours temporaire après confirmation) ne touche
  pas SQLite local.
- Isolation par compte inchangée (`owner_id` + `AccountScope`).

## 2. « Sélectionnez un choix valide… » à l'ouverture d'un cours

### Cause exacte

`CourseTile` transmettait l'identifiant du cours local (id SQLite ou
`server_id` obsolète après purge) à `GET /api/summaries/?course=<id>`.
`SummaryFilter` utilisait le champ auto-généré `course` (ModelChoiceField) qui
validait l'identifiant contre les cours existants du serveur : un cours local
absent du serveur produisait 400 « Sélectionnez un choix valide. Ce choix ne
fait pas partie de ceux disponibles. »

### Corrections

- **Backend** : `SummaryFilter.course` devient un `NumberFilter(method=
  'filter_course')` → filtre `course_id=value` dans le queryset déjà soumis
  aux permissions. Un id numérique inexistant renvoie une liste vide (200) ;
  une valeur non numérique reste refusée (400).
- **Frontend** : identifiants négatifs pour les cours purement locaux →
  aucune requête serveur. `CourseSummariesScreen` fusionne les résumés locaux
  du cours (SQLite) avec ceux du serveur, et pour un cours personnel affiche
  les résumés locaux même si le serveur ne connaît plus le cours. Catalogue
  public : fonctionnement serveur et permissions inchangés.

## 3. Format des résumés DeepSeek

### Cause exacte

- Le modèle renvoyait parfois des sous-titres `###` ou des libellés
  `**Définition simple :**` (deux-points dans le gras) : la validation les
  rejetait à tort, et une réponse encore non conforme ou tronquée après la
  correction était **quand même enregistrée** (`success: True`, simple log
  d'erreur) → résumés sans glossaire/sections visibles.
- Prompt existant conservé (aucun nouveau format arbitraire).

### Corrections (`deepseek_service.py`)

- `_reparer_structure` (réparation typographique sans inventer de contenu) :
  `### Titre` → `## Titre`, `**Libellé :**` → `**Libellé** :`.
- Validation tolérante aux variantes de gras pour les six sous-parties tout
  en conservant les exigences de contenu réel.
- `generate_summary` : après la correction ciblée, si le résultat reste non
  conforme ou tronqué → **échec explicite** (`success: False`,
  `format_valid: False`) ; jamais d'enregistrement silencieux d'un résumé
  incomplet. La tâche Celery marque alors la session en erreur/rembourse le
  quota selon le flux existant.
- Post-traitement `_clean_text` vérifié : Markdown, LaTeX, code, tableaux et
  citations préservés. Renderer `ai_content_view.dart` inchangé.

## 4. File d'attente : fin des étapes de validation CP

- `AudioTrackingTimeline.labels` réduit à **6 étapes** :
  1. Audio reçu par le serveur
  2. En attente de transcription
  3. Transcription en cours
  4. Transcription terminée
  5. Résumé en attente de génération
  6. Résumé généré (étape finale)
- Suppression des libellés « en attente de validation du CP », « validé par
  le CP », « en attente de publication », « publié ».
- Correspondance : `pending` → audio reçu + attente ; `processing` →
  transcription en cours ; `transcribed` → transcription terminée + attente
  résumé ; `summarized` → les 6 étapes terminées (ancien statut historique
  avec résumé → étape finale). Aucune distinction CP.
- Rafraîchissement automatique limité aux statuts actifs (`pending`,
  `processing`, `transcribed`) ; plus d'attente 60 s pour validation CP.
- Le catalogue public (`is_validated` pour les résumés partagés) n'est pas
  modifié.

## Tests exécutés

- Backend : **286/286 OK** — dont réparation structurelle DeepSeek, refus
  d'un résumé non conforme après correction (2 appels, `success=False`),
  filtre cours inexistant → 200 liste vide, valeur non numérique → 400,
  confirmation idempotente, paquet local complet et isolation.
- Flutter : **181/181 OK** — dont timeline 6 étapes sans CP (9 tests) et
  limite des brouillons par compte.
- Nouveaux cas non couverts par tests automatisés : parcours réel sur
  appareil (génération complète → actualisation → fermeture/réouverture,
  ouverture cours local/public), à vérifier après publication.

## Fichiers modifiés

```
backend/courses/deepseek_service.py
backend/courses/views.py (SummaryFilter.course)
backend/courses/test_deepseek_format.py
backend/courses/test_local_archive.py
lib/features/home/screens/home_screen.dart
lib/features/home/widgets/course_tile.dart
lib/features/home/providers/summary_provider.dart
lib/features/course/screens/course_summaries_screen.dart
lib/features/upload/models/audio_tracking_timeline.dart
lib/features/upload/screens/audio_sessions_screen.dart
lib/services/api_service.dart
test/audio_tracking_timeline_test.dart
```

## Déploiement 1.1.71 (2026-12-16)

- Backend : `courses/views.py`, `courses/deepseek_service.py` copiés ; WSGI
  rechargé, `/api/health/` 200.
- Worker Celery redémarré (arrêt à distance + relance systemd, nouveau PID,
  `celery inspect ping` : 1 node online) pour charger le nouveau contrôle
  DeepSeek.
- PWA **1.1.71+121** live (`version.json` vérifié, accueil 200).
