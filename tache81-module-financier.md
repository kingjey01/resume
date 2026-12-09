# MUHTASARI+ — MODULE DE SUIVI FINANCIER ET STATISTIQUE DES CHEFS DE PROMOTION (CP) DANT PARAMETRE

## 1. OBJECTIF GÉNÉRAL

Ajouter un nouvel espace de suivi financier et statistique, accessible exclusivement aux utilisateurs disposant du profil **Chef de Promotion (CP)depuis le parametre**.

Cet espace doit permettre à chaque CP de consulter, mois par mois, les performances de production et de commercialisation de ses résumés pédagogiques.

Le CP doit pouvoir connaître précisément :

- Le nombre total de résumés qu'il a générés.
- Le nombre de résumés effectivement vendus.
- Le nombre de résumés qui n'ont pas encore été vendus.
- Le montant total généré par les ventes de ses résumés.
- Sa commission de 40 % sur les résumés vendus.
- Le montant exact qui lui revient en francs congolais (CDF).
- Les autres statistiques pertinentes permettant de suivre ses performances.

**IMPORTANT : les abonnements sont totalement exclus de ce module de calcul.**

Il s'agit uniquement des revenus provenant de la vente individuelle des résumés.

## 2. EMPLACEMENT ET ACCESSIBILITÉ

Intégrer cette fonctionnalité dans les paramètres du compte CP ou dans une rubrique dédiée au suivi financier, selon l'architecture actuelle de l'application.

Intitulé proposé :

**« Suivi financier et statistiques »**

ou

**« Ma trésorerie »**

Cette rubrique doit être :

- Visible uniquement pour les CP autorisés.
- Invisible pour les étudiants.
- Invisible pour les autres profils qui ne disposent pas de cette fonctionnalité.
- Accessible sur toutes les plateformes : PWA, Android et iOS.

Ne pas créer un nouveau système de rôles ou de permissions si les mécanismes existants permettent déjà de gérer cette restriction.

La vérification des droits doit être effectuée côté backend, et pas uniquement en masquant le bouton dans l'interface.

## 3. TABLEAU DE BORD FINANCIER

Créer une interface moderne, claire et cohérente avec le design actuel de Muhtasari+.

Afficher des cartes statistiques présentant les indicateurs essentiels.

### A. Production mensuelle

**Nombre total de résumés générés**

Afficher le nombre total de résumés créés par le CP pendant le mois sélectionné.

Le comptage doit correspondre aux résumés effectivement générés et enregistrés, et non aux simples tentatives de génération échouées.

### B. Résumés vendus

Afficher :

- Le nombre de résumés vendus pendant le mois.
- Le pourcentage de résumés vendus par rapport au nombre de résumés générés pendant la période.
- Le montant total des ventes correspondantes en CDF.

Ne compter une vente qu'une seule fois, même si plusieurs événements de paiement ou notifications sont reçus pour la même transaction.

### C. Résumés non vendus

Afficher le nombre de résumés générés pendant le mois qui n'ont pas été vendus.

Calcul :

Nombre de résumés générés - Nombre de résumés vendus.

Ne pas considérer comme invendus les résumés qui n'appartiennent pas à la période de production sélectionnée.

Un résumé généré pendant un mois précédent mais vendu pendant le mois actuel doit être traité correctement dans les statistiques commerciales du mois actuel.

### D. Commission du CP

\<badge color="success">40 %\</badge>

Le CP bénéficie d'une commission de 40 % sur les revenus issus exclusivement de la vente individuelle des résumés qui lui sont attribués.

Afficher clairement :

- Le taux de commission : 40 %.
- Le montant total des ventes éligibles.
- Le montant correspondant à la commission du CP.
- Le montant restant revenant à la plateforme, soit 60 %.

Formule :

Commission CP = Montant des ventes éligibles × 40 / 100.

Exemple illustratif :

Si les ventes de résumés éligibles représentent 100 000 CDF :

- Ventes totales : 100 000 CDF.
- Part du CP (40 %) : 40 000 CDF.
- Part de la plateforme (60 %) : 60 000 CDF.

Le calcul doit être effectué côté backend avec des types numériques adaptés aux montants financiers, et non uniquement dans l'interface.

### E. Montant à payer au CP

Afficher distinctement :

- Commission totale acquise.
- Commission déjà payée.
- Commission restant à payer.

Formule :

Montant restant à payer = Commission acquise - Commission déjà payée.

Ne jamais afficher comme déjà payé un montant qui n'a pas été enregistré et confirmé dans le système.

Si aucun mécanisme de suivi des paiements des commissions n'existe actuellement, prévoir une séparation claire entre « Commission acquise » et « Paiements enregistrés », sans inventer de paiement.

## 4. FILTRAGE PAR PÉRIODE

Prévoir un sélecteur permettant au CP de consulter ses statistiques :

- Ce mois-ci.
- Le mois précédent.
- Un mois précis.
- Une période personnalisée, si cela est pertinent.

Lorsqu'un CP sélectionne un mois, toutes les cartes et les statistiques doivent être recalculées en fonction de cette période.

Utiliser les dates réelles des événements concernés :

- Date de génération pour les résumés générés.
- Date de confirmation du paiement pour les ventes.
- Date d'enregistrement du paiement de commission pour les sommes déjà payées.

Respecter le fuseau horaire de référence utilisé par l'application afin d'éviter les erreurs de changement de mois.

## 5. STATISTIQUES COMPLÉMENTAIRES PERTINENTES

Ajouter également des indicateurs qui permettent au CP de mieux comprendre ses performances.

Exemples :

- Taux de commercialisation des résumés.
- Nombre de résumés générés mais jamais vendus.
- Nombre de ventes par jour.
- Évolution des ventes par rapport au mois précédent.
- Revenu total généré par les résumés.
- Commission acquise sur la période.
- Historique des ventes.
- Meilleurs jours de vente.
- Nombre de résumés publiés et disponibles à la vente.

Si certaines données ne sont pas disponibles dans le système actuel, examiner les modèles et les relations existantes avant d'ajouter de nouvelles structures.

Ne pas afficher de statistiques approximatives ou calculées à partir de données incomplètes sans le signaler.

## 6. HISTORIQUE DÉTAILLÉ DES VENTES

Ajouter un tableau historique permettant au CP de consulter les ventes de ses résumés.

Colonnes proposées :

- Date de vente.
- Intitulé du résumé.
- Promotion ou filière concernée, selon les données disponibles.
- Montant payé en CDF.
- Commission du CP (40 %).
- Statut de la transaction.

Prévoir une pagination côté serveur et des filtres par date.

Le CP ne doit consulter que les ventes associées à ses propres résumés.

## 7. EXCLUSION STRICTE DES ABONNEMENTS

C'est une règle métier fondamentale.

Les revenus issus des abonnements ne doivent jamais intervenir dans :

- Le montant total des ventes de résumés.
- Le calcul des 40 % du CP.
- Le montant restant à payer au CP.
- Les statistiques de commercialisation des résumés.

Identifier précisément les types de transactions dans le système existant.

Distinguer les achats individuels de résumés des paiements d'abonnements.

En cas de remboursement ou d'annulation d'une vente, corriger les statistiques conformément à son état financier réel, sans compter deux fois les opérations inverses.

Ne pas modifier le fonctionnement actuel des abonnements ou de leur facturation.

## 8. COHÉRENCE DES DONNÉES ET SÉCURITÉ FINANCIÈRE

Examiner les modèles existants concernant :

- Les résumés.
- Les CP.
- Les achats de résumés.
- Les transactions.
- Les paiements.
- Les abonnements.
- Les éventuels remboursements.

Réutiliser les relations existantes autant que possible.

Les calculs financiers doivent être effectués exclusivement côté backend.

Mettre en place les protections nécessaires :

- Vérification stricte de l'identité du CP.
- Filtrage des données selon le CP connecté.
- Contrôle des accès à chaque endpoint.
- Validation des périodes demandées.
- Protection contre la modification des montants par le client.
- Prévention des doubles comptabilisations.
- Gestion des remboursements et annulations.
- Traçabilité des opérations financières.

Ne jamais permettre à un CP de consulter les statistiques financières d'un autre CP en modifiant simplement un identifiant dans une requête API.

## 9. OPTIMISATION DES PERFORMANCES ET DU SERVEUR

L'implémentation doit être optimisée pour éviter de surcharger le serveur.

### Backend et requêtes

- Éviter absolument les requêtes N+1.
- Utiliser des agrégations SQL (`COUNT`, `SUM`, `GROUP BY`) lorsque cela est pertinent.
- Utiliser `select_related` et `prefetch_related` selon les relations nécessaires.
- Éviter de charger inutilement toutes les transactions en mémoire.
- Mettre en place une pagination côté serveur pour les historiques.
- Créer les index de base de données pertinents pour les recherches par CP, date, résumé et statut de transaction.
- Éviter les appels API répétés lors de l'ouverture du tableau de bord.

### Cache

Utiliser le système de cache déjà présent dans le projet lorsque cela est approprié.

Mettre en cache les statistiques agrégées en utilisant une clé qui tient compte :

- De l'identifiant du CP.
- Du mois ou de la période sélectionnée.
- Du contexte des données.

Prévoir une invalidation ou une actualisation du cache lorsqu'une vente, un remboursement ou un paiement de commission est confirmé.

Ne jamais partager des statistiques mises en cache entre différents CP.

Le cache ne doit jamais devenir la source définitive des données financières : les données persistées en base restent la référence.

### Protection contre les abus

Prévoir :

- Une limitation raisonnable du nombre de requêtes sur les endpoints de statistiques.
- Une validation stricte des paramètres de filtrage.
- Une protection contre les requêtes coûteuses répétées.
- Des contrôles d'accès systématiques.
- Une journalisation des accès et erreurs pertinentes.

Appliquer les mécanismes de protection existants du projet et éviter d'introduire des restrictions qui pénaliseraient les utilisateurs légitimes.

## 10. DISPONIBILITÉ SUR TOUTES LES PLATEFORMES

La fonctionnalité doit être disponible sur :

1. PWA.
2. Android.
3. iOS.

Les trois plateformes doivent utiliser les mêmes règles métier et les mêmes données provenant du backend central.

Le résultat financier doit être identique partout.

Ne pas créer trois systèmes de calcul différents.

Respecter les conventions graphiques et les composants déjà utilisés dans chaque plateforme.

L'interface doit être responsive et adaptée aux écrans mobiles.

## 11. TESTS OBLIGATOIRES

Effectuer des tests avec plusieurs scénarios.

**Scénario A :**

Un CP génère 20 résumés et en vend 12.

Vérifier :

- Générés : 20.
- Vendus : 12.
- Non vendus : 8.

**Scénario B :**

Les 12 résumés vendus représentent 60 000 CDF.

Vérifier :

- Ventes éligibles : 60 000 CDF.
- Commission CP : 24 000 CDF.
- Part plateforme : 36 000 CDF.

**Scénario C :**

Le CP possède également des revenus d'abonnement.

Vérifier que ces revenus n'interviennent absolument pas dans le calcul des 24 000 CDF de commission.

**Scénario D :**

Un résumé généré au mois précédent est vendu pendant le mois actuel.

Vérifier que :

- Il ne modifie pas le nombre de résumés générés pendant le mois actuel.
- Sa vente apparaît bien dans les ventes du mois actuel.
- Sa commission est correctement attribuée au CP propriétaire du résumé.

**Scénario E :**

Une vente est annulée ou remboursée.

Vérifier que les montants et les commissions sont corrigés sans double comptabilisation.

**Scénario F :**

Un CP tente d'accéder aux données d'un autre CP.

Vérifier que l'accès est refusé côté backend.

**Scénario G :**

Comparer les résultats sur PWA, Android et iOS.

Les mêmes périodes doivent produire les mêmes chiffres sur les trois plateformes.

## 12. LIVRABLE FINAL

À la fin de l'implémentation, fournir :

- Les fichiers modifiés.
- Les éventuels modèles ou migrations ajoutés.
- Les endpoints API concernés.
- Les optimisations SQL et cache appliquées.
- Les règles de calcul financier utilisées.
- Les protections de sécurité ajoutées.
- Les résultats des tests.
- La confirmation de disponibilité sur PWA, Android et iOS.

## CONSIGNE FINALE

Ne pas modifier les mécanismes existants de génération, de validation, de publication et de vente des résumés....

Ne pas modifier les abonnements ni leur facturation.

Ajouter uniquement le module de suivi financier et statistique destiné aux CP, en réutilisant intelligemment les données déjà présentes.

Priorité absolue : exactitude des montants, confidentialité des données, cohérence entre plateformes, optimisation des requêtes et stabilité de l'application en production.
