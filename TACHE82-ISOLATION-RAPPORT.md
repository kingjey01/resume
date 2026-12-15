# Isolation stricte entre comptes — rapport

Date : 2026-12-15

## Causes identifiées

1. **Web — reprise des anciennes clés globales par chaque compte** :
   `local_db_web.setOwnerId` copiait les clés non cloisonnées une première fois
   pour *chaque* nouveau compte. Le compte B héritait donc des cours, résumés
   et identifiants `client_id` du compte A (constaté en production : session
   39 / résumé 35 appartiennent à `jey.yeta.uni`, affichés dans
   `jey.yeta.ins` → 403).
2. **Backend — collision `client_id`** : le cours local copié dans le compte B
   envoyait le `client_id` du compte A ; le serveur cherchait
   `(client_id, owner=B)` puis tentait de créer un doublon → IntegrityError 500.
3. **Résumé personnel inaccessible sans cohorte** : `SummaryDetailView` et
   `SessionDetailView` renvoyaient un queryset vide avant de considérer les
   données personnelles (`universite/promotion/filiere` FK nulles).
4. **Cache local non contrôlé par propriétaire** : `PersonalContentStore`
   listait les résumés personnels hérités sans vérifier `author_user`.

## Corrections

- **Web** : reprise legacy uniquement une seule fois globalement
  (`muhtasari_legacy_claimed_global`).
- **SQLite local** : version 5, colonne `owner_id` sur `courses` ; création et
  mise à jour renseignent l'identifiant du compte actif.
- **Validation de propriété** : nouvel endpoint
  `GET /api/courses/courses/personal/ownership/` retournant les cours
  personnels réellement possédés. Sur Web, les cours locaux avec `server_id`
  non possédés sont marqués `owner_id='foreign'` (conservés, masqués) ; les
  cours locaux sans propriétaire vérifiable restent en base mais ne sont plus
  affichés (récupération manuelle possible).
- **Résumés locaux** : `listSummaries`/`findSummary` ne renvoient un résumé
  personnel que si `author_user == compte actif`.
- **Backend** :
  - `SummaryDetailView` et `SessionDetailView` incluent les données personnelles
    du propriétaire avant toute exigence de cohorte ;
  - les données personnelles d'autrui sont exclues du queryset (réponse
    403/404 sans contenu) ;
  - un `client_id` déjà possédé par un autre compte crée un cours temporaire
    propre au compte (jamais de réutilisation du cours d'autrui, jamais de
    500) ;
  - test d'accès propriétaire sans cohorte (résumé + session + ownership) et
    test d'intrus (aucun accès).
- **Sélection audio** : utilise `PersonalCourseService.listCourses()` qui
  applique la validation de propriété.

## Données existantes

- Aucune suppression : les anciennes copies sont conservées dans SQLite et
  masquées (`owner_id='foreign'` ou propriétaire incertain).
- Les cours locaux dont le `server_id` est vérifié possédé par le compte sont
  automatiquement ré-adoptés (`owner_id` corrigé).
- Les données serveur ne sont pas réattribuées : les résumés/sessions de
  `jey.yeta.uni` restent à `jey.yeta.uni`.

## Tests

- Backend : `courses.test_local_archive` **7/7 OK** (dont propriétaire sans
  cohorte et intrus).
- Flutter : **175/175 OK**.
- Tests multi-comptes réels PWA/Android/iOS : à refaire sur appareil (scénarios
  A–E de la demande) — non automatisables ici.


## Builds

- PWA **1.1.59+109** déployée et live.
- Backend déployé (`courses/views.py`, `courses/urls.py`), WSGI rechargé (`health 200`), endpoint ownership actif (`401` sans jeton).
- AAB **1.1.59 (109)** signé, SHA-256 :
  `66eaa8f900267f577f18f97778811c34348e91cbdd1e14b569fe34c22fa638d2`.
