# « Résumé acheté » = résumés personnels générés, accès à vie — rapport

Date : 2026-12-18

## Audit

- **Backend `SummaryAchetesView`** (`/api/summaries/achetes/`) ne renvoyait que
  les résumés `scope='shared'` liés à un `Purchase` complété : les résumés
  personnels générés avec un forfait d'heures n'apparaissaient donc jamais dans
  « Résumé acheté ».
- **Flutter `PurchasedSummariesNotifier`** lisait uniquement le serveur : après
  l'archivage local vérifié et la purge serveur (`confirm-local`), les résumés
  personnels disparaissaient aussi de cette rubrique alors qu'ils restent dans
  SQLite.
- Accès à un résumé existant : `CanAccessSummary.has_object_permission` et
  `SummaryDetailView.get_queryset` autorisent déjà tout résumé personnel au
  propriétaire, sans vérification de solde/forfait ; `getSummaryById` retombe
  sur SQLite local hors ligne. La génération (`reserver_generation`) reste
  seule soumise aux crédits/forfaits — aucune vérification de quota n'est
  faite à la consultation.
- Le contenu personnel local est filtré par compte (`author_user`, BD/clés
  préfixées par identifiant) : isolation conservée.

## Corrections

- **Backend `summary` achetés** : l'endpoint inclut désormais les résumés
  personnels du compte (`course__scope='personal'`, `course__owner=user`,
  `author_user=user` ou auteur vide) en plus des achats partagés historiques ;
  les autres comptes ne les voient jamais (test ajouté).
- **Flutter `PurchasedSummariesNotifier`** (source `achetes`) : fusion des
  résumés personnels locaux du compte actif (SQLite, filtre recherche, garde de
  compte) avec la liste serveur, dédoublonnés par id ; en cas d'échec réseau,
  les résumés locaux restent affichés ; `summaryFeedProvider`/Accueil
  contiennent déjà ces mêmes résumés.
- **Carte « Résumé acheté »** : badge **« ACQUIS À VIE »** pour un résumé
  personnel (au lieu de « ACHETÉ »), aucun prix affiché.
- Aucune modification de la génération, des débits d'heures, des forfaits, des
  tarifs ni des achats individuels historiques.

## Tests

- Backend `courses.test_local_archive` : 13/13 OK, dont
  `test_resumes_achetes_incluent_personnels_du_compte_uniquement` (résumé
  personnel visible par son propriétaire dans `/summaries/achetes/`, invisible
  pour un autre compte).
- Flutter : **187/187 OK**, analyse sans erreur.
- Scénarios réels après publication : générer avec forfait → visible Accueil,
  Résumé, Résumé acheté ; solde 0/expiration → consultation toujours possible ;
  nouvelle génération bloquée sans crédit ; reconnexion/rafraîchissement →
  résumés présents ; second compte → aucune donnée du premier.

## Déploiement 1.1.91 (2026-12-18)

- Backend : `courses/views.py` (`/summaries/achetes/` inclut les résumés
  personnels du compte) copié ; WSGI rechargé, `/api/health/` 200 ; aucune
  migration ni redémarrage Celery.
- PWA **1.1.91+141** live (`version.json` vérifié, accueil 200) — inclut aussi
  le renforcement de l'isolation des sessions (1.1.90).
