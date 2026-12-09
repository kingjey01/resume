# Investigation et optimisation du système de recherche — Muhtasari+

Date : 2026-11-20
Périmètre : Flutter + Django. **Aucun déploiement.** Aucune modification des
règles métier, de l'authentification ou des modèles (hors index).

---

## A. Diagnostic initial

### Pourquoi la recherche fonctionnait dans l'onglet Résumé mais pas à l'accueil

- L'onglet Résumé (`AllSummariesScreen`) passe `search` à
  `getSummariesPage()` via `SummaryFeedNotifier`, qui possède déjà un compteur
  de génération empêchant une ancienne réponse d'écraser la nouvelle.
- L'accueil, lui, écrivait le texte dans `searchQueryProvider` après un délai
  de **3 secondes**, mais affichait **`recentSummariesProvider`**, un provider
  qui ne contient aucun paramètre `search`. La requête de recherche n'était
  donc jamais exécutée ni affichée. Les cours de la section « Parcourir les
  cours » n'étaient pas filtrés non plus.
- Cause réelle : **l'écran d'accueil n'utilisait pas le même chemin de données
  que l'onglet Résumé**, et son debounce n'était pas relié aux résultats.

### Autres écrans

- `CourseSummariesScreen` utilisait une recherche serveur correcte (400 ms,
  génération), mais le bouton « effacer » ne vidait pas le champ (pas de
  `TextEditingController`).
- `ValidationScreen` : debounce 500 ms, aucune protection contre une réponse
  arrivée après une nouvelle recherche.
- `NotificationsScreen` : debounce 500 ms, aucun garde de génération côté
  provider ; un rafraîchissement pendant un chargement pouvait laisser
  l'ancienne réponse.
- `PurchasesScreen` et `CourseSelectionScreen` : filtrage local, sans
  debounce ; le bouton d'effacement des achats ne vidait pas le champ.

## B. Cache existant

- `CacheCatalogueMixin` + `cache_catalogue.py` : cache Redis versionné
  (`catalog:<version>:...`) utilisé pour les **référentiels** et la **liste des
  cours** (`CourseListCreateView`), avec TTL 600 s, invalidation par version et
  repli silencieux si Redis est absent.
- Les recherches de cours bénéficient donc déjà de ce cache, y compris le
  paramètre `search` (la query string complète est dans la clé).
- Les recherches de **résumés** ne sont pas mises en cache : la réponse dépend
  de l'utilisateur (`is_purchased`, troncature du contenu). Un cache partagé
  ferait fuiter des données privées ; un cache par utilisateur multiplierait
  les clés sans bénéfice mesuré. Aucun second système de cache n'a été créé.
- Aucun cache Flutter spécifique aux résultats de recherche n'existait ;
  l'ajout d'un cache local aurait risqué d'afficher des résultats obsolètes.
  La correction privilégie l'API paginée, le debounce et l'annulation.

## C. Modifications réalisées

### Flutter

```
lib/utils/search_debouncer.dart                  (nouveau)
lib/features/home/screens/home_screen.dart
lib/features/home/providers/summary_provider.dart
lib/services/api_service.dart
lib/features/summaries/screens/all_summaries_screen.dart
lib/features/course/screens/course_summaries_screen.dart
lib/features/validation/screens/validation_screen.dart
lib/features/notifications/providers/notification_provider.dart
lib/features/notifications/screens/notifications_screen.dart
lib/features/purchases/screens/purchases_screen.dart
lib/features/upload/screens/course_selection_screen.dart
test/search_debouncer_test.dart                  (nouveau)
pubspec.yaml                                     (fake_async en dev)
```

### Backend

```
backend/courses/models.py                         (index Summary)
backend/courses/migrations/0033_summary_summary_valid_created_idx.py (nouveau)
```

Index composite `(is_validated, -created_at)` : il sert exactement le filtre
« résumés validés » et le tri des listes/recherches étudiantes.

## D. Debounce

- Centralisé dans `SearchDebouncer` : **400 ms**, **3 caractères utiles**,
  `trim()` automatique, annulation du timer précédent, pas de réémission de la
  même requête, `clear()`/`dispose()`.
- Appliqué aux 7 champs de recherche :
  Accueil, onglet Résumé, résumés d'un cours, Validation CP, Notifications,
  Achats, sélection de cours à l'upload.
- Accueil :
  - nouveau `searchResultsProvider` appelant `/summaries/?search=...`
    (`page_size=20`), avec `CancelToken` annulé dès que la query change ;
  - pendant le debounce, les anciens résultats sont masqués (indicateur de
    chargement) et ne peuvent pas être présentés comme ceux de la nouvelle
    requête ;
  - les cours déjà chargés sont filtrés localement (titre/filière) ;
  - moins de 3 caractères : message explicite, aucune requête ;
  - changement de compte : recherche, contrôleur et résultats réinitialisés.
- Autres écrans : génération (`_generation`) déjà présente ou ajoutée
  (Validation, Notifications) ; `CourseSummaries` et `AllSummaries` conservent
  leur garde de génération ; `NotificationsNotifier.load()` accepte désormais
  un rafraîchissement qui remplace une requête en cours.
- Les champs « effacer » vident réellement le texte (ajout de contrôleurs là
  où ils manquaient : Résumés, résumés d'un cours, Achats).

## E. Optimisations backend

- Réutilisation du cache catalogue existant pour les cours ; pas de nouveau
  moteur ni de nouveau cache concurrent.
- Index `(is_validated, -created_at)` sur `Summary`.
- Requêtes existantes déjà optimisées : `select_related`/`prefetch_related`
  (`_summaries_optimises`), `purchased_ids` en une requête, pagination
  `CataloguePagination`.
- Aucun passage à Meilisearch/Elasticsearch : le volume et les besoins actuels
  ne le justifient pas, et cela aurait ajouté une dépendance et un coût
  d'exploitation sans mesure préalable.

## F. Tests

### Flutter

- `flutter analyze` sur les fichiers modifiés : **aucune erreur**.
- `flutter test` : **139/139 OK**, dont **7 tests** `SearchDebouncer`
  (moins de 3 caractères, 400 ms, frappe rapide, non-réémission, clear,
  suppression sous 3 caractères, dispose).

### Backend

- `manage.py check` : OK.
- `makemigrations --check --dry-run` : aucune modification en attente.
- Migration `courses.0033_summary_summary_valid_created_idx` appliquée dans les
  tests.
- `courses.tests` + `courses.tests_soniox` : **42/42 OK**.
- Le test existant de recherche `/api/summaries/?search=...` passe.

## G. Non testé / points restants

- Aucun test sur appareil réel ni test UI automatisé du champ Accueil ; les
  tests couvrent le debounce et les tests backend existants couvrent la
  recherche serveur.
- Les résultats de recherche Accueil sont limités aux 20 premiers ; pas de
  pagination « voir plus » sur l'accueil (l'onglet Résumé conserve sa
  pagination serveur).
- Le cache des résultats de résumés n'a pas été ajouté volontairement
  (confidentialité `is_purchased`/contenu tronqué).
- Aucun déploiement effectué.
