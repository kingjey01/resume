# Isolation des comptes locaux — rapport

Date : 2026-12-18

## Causes identifiées

1. **Comparaison globale des cours** : `PersonalCourseService.trouverDoublon`,
   `updateCourse`, `deleteCourse`, `linkServerCourse` et `listCoursesLocal`
   travaillaient sur `local.listCourses()` sans filtrer `owner_id`. Un cours
   créé dans le compte B pouvait donc être vu comme doublon dans le compte A
   (message « existe déjà »), ou être modifié/supprimé par un autre compte si
   le stockage n'était pas encore basculé sur le bon espace (course entre deux
   comptes, stockage de repli, opération asynchrone en cours).
2. **Opérations asynchrones sans contexte de compte** : les réponses réseau /
   lectures lancées pour le compte B pouvaient se terminer après la connexion
   au compte A et écrire dans le stockage du compte actif :
   - `PersonalArchiveService` (archivage + `confirm-local` d'une session B) ;
   - `PersonalContentStore.saveSummary` (écriture d'un résumé d'un autre
     compte ou après changement de compte) ;
   - `SummaryFeedNotifier.load` et `recentSummariesProvider` (résumés de B
     affichés dans l'interface A) ;
   - `HomeScreen._loadCourses` (liste locale + catalogue chargée pour B puis
     appliquée à A).
3. Stockage : SQLite mobile déjà en un fichier par compte
   (`muhtasari_local_<User.id>.db`), Web en clés préfixées
   `muhtasari_u_<id>_` avec reprise unique des anciennes clés non cloisonnées ;
   aucune donnée supprimée.

## Corrections

- `PersonalCourseService` :
  - `filtrerCoursDuCompte(rows, owner)` : filtre strict `owner_id == compte
    actif` ; `listCoursesLocal()` l'applique désormais ;
  - `createCourse` capture le compte actif, refuse si non connecté et vérifie
    qu'il n'a pas changé avant l'écriture ; la détection de doublon ne porte
    que sur les cours du compte actif ;
  - `updateCourse` / `deleteCourse` vérifient la propriété avant toute
    modification/suppression ;
  - `linkServerCourse` exige le compte propriétaire ;
  - migration des anciens cours serveur avec capture du compte et abandon si
    le compte change.
- `PersonalArchiveService` : vérifie le compte actif avant l'archivage et
  avant `confirm-local` ; si le compte a changé, aucune écriture et aucune
  purge serveur.
- `PersonalContentStore.saveSummary` : refuse un résumé dont `author_user`
  n'est pas le compte actif et vérifie le compte avant l'upsert.
- `SummaryFeedNotifier.load`, `recentSummariesProvider`,
  `HomeScreen._loadCourses` : capture du compte au lancement, résultat ignoré
  si le compte actif a changé pendant le chargement (aucune injection de B
  dans A).
- Isolation existante conservée : BD SQLite par compte, clés Web préfixées,
  sessions/résumés locaux par compte, stockage audio privé par compte.
  Aucune donnée existante supprimée ; les lignes sans propriétaire restent
  masquées (pas d'attribution arbitraire).

## Tests

- Nouveau test `filtrerCoursDuCompte` : cours A et B de même titre isolés,
  lignes sans propriétaire exclues, compte nul → vide.
- Flutter : **185/185 OK**, analyse sans erreur.
- Scénarios réels multi-comptes (A/B/A/B, brouillons, synchronisation,
  rafraîchissement) à refaire sur appareil après publication.
