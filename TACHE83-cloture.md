# MUHTASARI+ — GESTION DES ANNÉES ACADÉMIQUES, RÉINITIALISATION DES ACCÈS, CONSERVATION ET PURGE DES DONNÉES

## 1. OBJECTIF ET PRINCIPE MÉTIER

Mettre en place une gestion complète des années académiques dans laquelle toutes les données fonctionnelles sont rattachées à une université et à une année déterminée.

À la clôture d'une année, les données deviennent immédiatement inaccessibles aux utilisateurs dans l'application, mais elles restent temporairement conservées en base de données.

Leur suppression définitive intervient uniquement à l'expiration du délai de conservation défini dans la politique de confidentialité.

**Exemple : délai de conservation de trois mois après la clôture.**

La nouvelle année démarre avec des profils actualisés et des espaces de travail vierges. Aucun ancien cours, résumé, achat, tentative ou notification ne doit être réactivé automatiquement.

## 2. AUDIT OBLIGATOIRE AVANT IMPLÉMENTATION

Analyser intégralement l'architecture existante avant toute modification :

- Modèles Django, relations, migrations et données.
- Universités, promotions, filières et années académiques.
- Comptes étudiants, CP et présidents.
- Création, validation et publication des cours et résumés.
- Achats, paiements, abonnements et commissions.
- Tentatives QCM, notifications et tâches Celery.
- API, permissions, authentification et gestion des sessions.
- Cache backend, cache Flutter, stockage local et service workers PWA.
- Administration, site public et paramètres de l'application.

Identifier les structures réutilisables et les risques de régression. Comparer les solutions techniques possibles et retenir celle qui est la plus sécurisée, simple, performante et compatible avec l'architecture actuelle.

Ne pas créer de nouveaux mécanismes parallèles si les fonctionnalités existantes peuvent être adaptées.

## 3. CLÔTURE D'UNE ANNÉE ACADÉMIQUE

L'administration doit pouvoir clôturer une année pour une université donnée.

Lors de cette opération :

- Marquer l'année comme clôturée.
- Enregistrer la date effective de clôture.
- Calculer automatiquement la date prévue de purge selon le délai de conservation configuré.
- Rendre immédiatement toutes les données fonctionnelles de cette année inaccessibles aux utilisateurs.
- Passer les profils étudiants concernés au statut « Actualisation requise ».
- Invalider les caches et sessions de données concernés.
- Conserver temporairement les données en base pour consultation administrative autorisée.

La clôture doit être transactionnelle, sécurisée, journalisée et idempotente : une double exécution ne doit pas provoquer de corruption ni de doublons.

La clôture d'une université ne doit pas affecter les autres universités ni leurs années actives.

Ne jamais confondre la clôture d'une année avec la désactivation du compte d'un président.

## 4. ACTUALISATION DES PROFILS ÉTUDIANTS

Après clôture et ouverture de la nouvelle année, les étudiants concernés passent automatiquement au statut « Actualisation requise ».

Réutiliser le formulaire de profil existant et préremplir :

- Nom et informations personnelles.
- Université.
- Ancienne promotion.
- Nouvelle année académique.
- Promotion normalement proposée.

Exemple : un étudiant de L1 se voit proposer L2, mais peut conserver L1 s'il reprend la même promotion.

L'étudiant confirme directement son choix. Aucune demande de validation administrative ni vérification de réussite académique n'est nécessaire.

Après actualisation :

- Conserver le compte et l'identité de l'étudiant.
- Enregistrer sa nouvelle affectation.
- Démarrer un nouvel espace de travail.
- Ne réafficher aucune ancienne donnée fonctionnelle.

Encadrer les promotions sélectionnables selon la structure académique existante. Ne pas permettre un changement arbitraire vers une autre université ou une promotion non autorisée.

Ne pas créer de nouveau compte étudiant.

## 5. DONNÉES RATTACHÉES À UNE ANNÉE

Toutes les données fonctionnelles doivent être correctement rattachées à leur année académique et à leur université, notamment :

- Cours créés et validés.
- Résumés et publications.
- Achats et droits d'accès.
- Tentatives QCM et résultats.
- Notifications.
- Activités des CP.
- Affectations des étudiants et des CP.
- Autres données opérationnelles concernées.

À la clôture, toutes ces données deviennent indisponibles dans les espaces utilisateurs, y compris les cours validés et les résumés précédemment achetés.

Les anciens cours ne sont pas automatiquement transférés dans la nouvelle année. Les CP doivent retrouver un environnement vierge et créer les nouveaux cours et résumés.

Les comptes des étudiants et des CP restent conservés. Les affectations et mandats sont historisés par année.

Les données historiques restent consultables uniquement par les administrateurs autorisés, jusqu'à leur purge.

## 6. NOUVELLE ANNÉE ET ENVIRONNEMENT VIERGE

À l'ouverture d'une nouvelle année :

- Les étudiants actualisent leur profil.
- Les CP retrouvent un espace de travail vierge.
- Les cours doivent être recréés et validés pour la nouvelle année.
- Les résumés doivent être nouvellement créés et publiés.
- Les achats de l'année précédente ne donnent aucun droit d'accès aux nouveaux résumés.
- Les anciennes tentatives et notifications ne sont pas réinjectées dans les nouveaux espaces.

Un nouvel étudiant et un ancien étudiant ayant actualisé son profil doivent retrouver le même environnement fonctionnel, sans accès aux données de l'année clôturée.

## 7. POLITIQUE DE CONSERVATION ET PURGE AUTOMATIQUE

Mettre en place un mécanisme centralisé de conservation et de suppression définitive.

Le délai de conservation doit être configurable depuis l'administration, sans être figé dans le code.

Valeur initiale souhaitée : trois mois après la date effective de clôture, sous réserve de conformité avec la politique de confidentialité et les obligations légales applicables.

Le système doit :

- Enregistrer la date de clôture de chaque année.
- Calculer sa date d'expiration.
- Identifier automatiquement les années dont le délai est expiré.
- Permettre de consulter les données qui seront supprimées.
- Exécuter la purge selon une tâche planifiée sécurisée.
- Journaliser les suppressions effectuées.
- Empêcher la purge d'une année encore active ou non clôturée.

Utiliser le système Celery Beat ou le mécanisme de planification déjà présent, après audit de son fonctionnement.

La purge doit être idempotente, contrôlée par lots et capable de reprendre après une interruption sans supprimer deux fois ni laisser des données incohérentes.

Prévoir une période de conservation configurable et une possibilité de blocage exceptionnel de la purge lorsqu'une obligation légale, comptable ou un litige impose de conserver certaines données.

**Important :** les transactions financières, preuves de paiement, justificatifs et traces comptables ne doivent pas être supprimés aveuglément. Appliquer les durées de conservation légales correspondantes, même si les données pédagogiques sont purgées.

## 8. INTERFACE ADMINISTRATION — ARCHIVES ET PURGE

Ajouter une section dans l'administration permettant de gérer les anciennes données.

L'administrateur autorisé doit pouvoir :

- Consulter les années clôturées.
- Filtrer par université et année académique.
- Voir la date de clôture et la date prévue de purge.
- Consulter le volume et les catégories de données conservées.
- Identifier les données éligibles à la suppression.
- Consulter les données protégées par une obligation de conservation.
- Déclencher une purge autorisée si nécessaire.
- Consulter l'historique des opérations.

Avant toute purge manuelle, afficher un récapitulatif précis des données concernées, leurs volumes et les conséquences de l'opération.

Exiger une confirmation explicite et vérifier les permissions administratives.

Ne jamais permettre à un administrateur de supprimer accidentellement les données d'une année active ou d'une autre université.

## 9. MISE À JOUR DE LA POLITIQUE DE CONFIDENTIALITÉ

Mettre à jour la politique de confidentialité à deux endroits :

**A. Site public**

Modifier la page existante de politique de confidentialité du site Muhtasari+ pour préciser :

- Les catégories de données collectées et traitées.
- Leur rattachement à une année académique.
- L'indisponibilité des données après clôture.
- Le délai de conservation avant suppression définitive.
- Les catégories de données éventuellement soumises à une conservation légale plus longue.
- Les modalités de traitement et de suppression des données.

**B. Application — Paramètres**

Mettre à jour la section de confidentialité dans les paramètres de l'application Flutter/PWA.

Afficher les mêmes règles et le même délai de conservation que sur le site public.

Éviter de maintenir deux textes indépendants susceptibles de diverger. Privilégier une source de contenu centralisée ou un mécanisme de synchronisation fiable.

Afficher clairement le délai applicable, sans présenter des données archivées comme déjà supprimées.

Prévoir une information aux utilisateurs lors de la clôture et de l'actualisation de leur profil.

Ne pas modifier artificiellement les dates ou présenter une conservation de trois mois comme une règle légale si elle n'a pas été vérifiée.

## 10. SÉCURITÉ — RÉFÉRENCE OWASP TOP 10:2025

Appliquer les bonnes pratiques OWASP Top 10:2025 au backend Django, aux API, à l'administration et aux interfaces clientes.

Traiter explicitement les dix catégories :

- A01 — Broken Access Control : contrôle strict des permissions, isolation par université, année et utilisateur.
- A02 — Security Misconfiguration : configuration sécurisée des serveurs, API, environnements et paramètres.
- A03 — Software Supply Chain Failures : contrôle des dépendances, versions, vulnérabilités et composants tiers.
- A04 — Cryptographic Failures : protection des données sensibles, secrets, communications et stockage.
- A05 — Injection : requêtes ORM sécurisées, validation des entrées et prévention des injections SQL, commandes et autres injections.
- A06 — Insecure Design : règles métier sécurisées dès la conception, analyse des menaces et prévention des accès indirects.
- A07 — Authentication Failures : protection des sessions, authentification, tokens et mécanismes de renouvellement.
- A08 — Software or Data Integrity Failures : intégrité des données, migrations, tâches planifiées et opérations de purge.
- A09 — Logging and Alerting Failures : journalisation des clôtures, changements de permissions, consultations administratives et suppressions.
- A10 — Mishandling of Exceptional Conditions : gestion sûre des erreurs, interruptions, transactions et opérations partielles.

Ne pas se limiter à citer OWASP. Vérifier concrètement les risques dans le code et corriger les vulnérabilités identifiées.

Appliquer également les bonnes pratiques de sécurité des API et les contrôles pertinents de l'OWASP ASVS lorsque cela est adapté.

Exigences complémentaires :

- Contrôle d'accès côté serveur sur chaque endpoint sensible.
- Protection contre IDOR/BOLA et accès aux ressources d'autres utilisateurs.
- Validation stricte des paramètres reçus.
- Protection contre CSRF, XSS et injections selon les surfaces concernées.
- Limitation des tentatives et protection contre les abus.
- Gestion sécurisée des secrets et des tokens.
- Permissions minimales nécessaires pour les tâches Celery et les comptes administratifs.
- Journalisation des opérations sensibles sans exposer les mots de passe, tokens ou données confidentielles.
- Messages d'erreur qui ne divulguent aucune information interne.
- Sauvegardes et procédure de restauration vérifiées avant les opérations destructrices.

## 11. CACHES, API ET OPTIMISATION

La clôture doit rendre les anciennes données inaccessibles immédiatement, y compris lorsqu'elles sont encore présentes dans un cache.

Auditer tous les niveaux de cache :

- Cache Django/backend.
- Cache Redis éventuel.
- Cache des réponses API.
- Cache local Flutter.
- SharedPreferences, SQLite ou stockage local existant.
- Cache navigateur et service worker PWA.
- Fichiers temporaires et téléchargements locaux.

Mettre en place une stratégie cohérente d'invalidation fondée sur l'université, l'année académique et l'utilisateur lorsque nécessaire.

Ne jamais considérer un cache comme une source d'autorisation.

Exigences :

- Les API doivent vérifier l'année active et les droits avant de retourner les données.
- Les anciennes réponses API ne doivent pas pouvoir réintroduire des contenus clôturés.
- Invalider les caches après clôture et actualisation de profil.
- Nettoyer les données locales obsolètes sans supprimer les nouvelles données.
- Empêcher la réapparition des anciens contenus après reconnexion.
- Éviter les caches partagés entre utilisateurs.
- Ne pas mettre en cache des réponses sensibles sans stratégie d'isolation et de validation adaptée.

Pour les performances :

- Éviter les requêtes N+1.
- Utiliser select_related et prefetch_related lorsque pertinents.
- Ajouter des index adaptés aux filtres université, année, promotion et utilisateur.
- Utiliser des agrégations et traitements par lots.
- Éviter de charger toutes les données d'une année en mémoire lors de la purge.
- Éviter les traitements coûteux à chaque connexion.
- Prévoir une exécution asynchrone pour les opérations volumineuses.
- Mesurer les performances avant et après modification.

Ne pas ajouter de cache ou de complexité supplémentaire sans bénéfice mesurable.

## 12. QUALITÉ DU CODE ET NON-RÉGRESSION

Respecter strictement les principes suivants :

- Réutiliser les modèles, services, permissions, API et interfaces existants.
- Éviter les duplications de code et de logique métier.
- Respecter les conventions et l'architecture du projet.
- Utiliser des transactions atomiques pour les opérations sensibles.
- Prévoir des migrations réversibles lorsque possible.
- Protéger les opérations contre les exécutions concurrentes.
- Utiliser des tâches Celery idempotentes et traçables.
- Éviter les suppressions en cascade non maîtrisées.
- Ne jamais introduire de données orphelines.
- Documenter les règles métier et les changements de schéma.

Ne pas casser :

- Authentification et comptes existants.
- Affectations actuelles des CP.
- Création et validation des cours.
- Génération, validation et publication des résumés.
- Achats, paiements, abonnements et commissions.
- Notifications et workers Celery.
- Interfaces Android, iOS et PWA.
- Tableaux de bord administratifs et données historiques.

Ne pas modifier les mécanismes commerciaux existants sans nécessité démontrée.

## 13. TESTS ET VALIDATION OBLIGATOIRES

Tester au minimum :

1. Clôture d'une année pour une université sans affecter les autres.
2. Actualisation automatique des profils étudiants.
3. Passage de L1 à L2 et maintien en L1.
4. Blocage immédiat des anciennes données dans les interfaces.
5. Blocage des anciennes données par accès API direct.
6. Invalidation des caches backend et clients.
7. Conservation des archives pendant le délai configuré.
8. Calcul correct de la date de purge.
9. Absence de purge avant expiration du délai.
10. Purge automatique après expiration.
11. Purge manuelle avec confirmation et permissions.
12. Protection des données financières soumises à conservation obligatoire.
13. Reprise d'une purge interrompue.
14. Isolation des universités et des utilisateurs.
15. Sécurité des endpoints et opérations administratives.
16. Fonctionnement des notifications et tâches Celery.
17. Compatibilité Android, iOS, PWA et site public.
18. Absence de régression sur les ventes, paiements et autres fonctionnalités.

## 14. LIVRABLES ATTENDUS

Fournir :

- Diagnostic de l'architecture existante.
- Solution technique retenue et justification.
- Modèles et relations modifiés.
- Migrations et stratégie de compatibilité.
- Fichiers backend, frontend et administration modifiés.
- Mécanisme de conservation et de purge.
- Mise à jour de la politique de confidentialité sur le site et dans l'application.
- Contrôles de sécurité appliqués.
- Optimisations réalisées.
- Résultats des tests et vulnérabilités éventuellement restantes.

Ne jamais déclarer une fonctionnalité terminée sans vérification réelle.

## DIRECTIVE FINALE

Procéder par étapes : audit, conception, validation de la solution, implémentation, tests et vérification.

Ne pas improviser, ne pas reconstruire inutilement et ne pas introduire de code non sécurisé.

**Règle définitive : à la clôture, toutes les données de l'année deviennent immédiatement inaccessibles aux utilisateurs. Elles restent conservées pendant le délai défini dans la politique de confidentialité, par exemple trois mois, puis sont supprimées selon une procédure contrôlée, sécurisée et traçable. Les obligations légales de conservation financière restent prioritaires.**

La priorité absolue est de faire évoluer l'architecture existante sans perte de données prématurée, sans fuite d'accès, sans surcharge inutile et sans régression sur Muhtasari+.