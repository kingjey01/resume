# MUHTASARI+ — COMMISSIONS, PAIEMENTS ET TABLEAUX DE BORD

## 1. AUDIT DE L'EXISTANT

Avant toute modification, analyser les fonctionnalités, modèles, relations, interfaces et calculs déjà présents.

- Réutiliser l'existant.
- Ne pas dupliquer les fonctionnalités.
- Ne pas recréer les interfaces déjà disponibles.
- Ne pas modifier le rattachement actuel des CP aux universités et promotions : cette logique existe déjà.

## 2. RÉPARTITION ET PARAMÉTRAGE DES COMMISSIONS

Appliquer la répartition suivante aux ventes individuelles de résumés :

| Bénéficiaire | Taux |
|---|---:|
| CP | 30 % |
| Président des CP | 10 % |
| Plateforme | 60 % |
| **Total** | **100 %** |

**Exigence obligatoire : les taux doivent être entièrement paramétrables depuis l'administration. Ils ne doivent jamais être figés dans le code.**

L'administration doit pouvoir modifier les trois taux, avec validation automatique d'un total égal à 100 %.

Chaque modification doit être historisée. Les anciens taux restent applicables aux ventes déjà confirmées ; les nouveaux taux concernent uniquement les ventes futures.

Les abonnements sont exclus de ces commissions.

## 3. MANDATS DES PRÉSIDENTS

Permettre à l'administration de désigner un président pour chaque université et année académique.

Conserver l'identité du président, l'université, l'année académique et les dates du mandat.

Un changement de président doit conserver l'ancien mandat. Chaque vente est attribuée au président en fonction à la date de confirmation de la vente. Aucune attribution rétroactive.

## 4. INTERFACE FINANCIÈRE DES CP

Conserver et améliorer l'interface financière actuelle des CP, sur PWA, Android et iOS.

Afficher, par mois :

- Commission acquise (30 %).
- Montant payé.
- Solde restant.
- Statut : non payé, partiellement payé ou payé intégralement.
- Date et référence du paiement.

Le CP doit également retrouver ses notifications de paiement.

Ne pas reconstruire le système financier existant : adapter uniquement les éléments nécessaires à la nouvelle répartition et au suivi des paiements.

## 5. TABLEAU DE BORD WEB DES PRÉSIDENTS

Créer un tableau de bord web indépendant de l'application mobile.

L'administration crée le compte du président et lui communique ses identifiants. Il accède à son espace depuis un navigateur, sur ordinateur ou téléphone.

Afficher :

- Université et mandat.
- Nombre de CP concernés.
- Ventes et chiffre d'affaires éligible.
- Commission totale du président (10 %).
- Performances par CP.
- Paiements mensuels et historique.

Limiter son accès à son université et à ses périodes de mandat.

## 6. TABLEAUX DE BORD ADMINISTRATIFS

Mettre à jour les tableaux de bord statistiques et financiers existants de Muhtasari+, sans créer de doublon.

Ajouter des filtres combinables :

- Jour, mois ou période personnalisée.
- Université.
- Président des CP.
- CP.

Permettre de consulter :

**Par CP :**
- Résumés vendus.
- Chiffre d'affaires.
- Taux applicable.
- Commission totale.
- Montant payé et solde restant.
- Statut du paiement.

**Par président :**
- Université et mandat.
- Chiffre d'affaires global des CP concernés.
- Commission totale.
- Montant payé et solde restant.
- Statut du paiement.

**Vue globale :**
- Ventes individuelles et chiffre d'affaires.
- Total des commissions CP.
- Total des commissions présidents.
- Part de la plateforme.
- Paiements effectués et montants restant à payer.

Les statistiques journalières et mensuelles doivent utiliser la date de confirmation effective des ventes et respecter les taux historiques ainsi que les mandats applicables.

L'administration doit pouvoir déterminer précisément combien payer à chaque CP et à chaque président, pour la période sélectionnée.

## 7. ENREGISTREMENT ET CONFIRMATION DES PAIEMENTS

Adapter l'interface administrative existante pour enregistrer et confirmer les paiements des CP et des présidents.

Sélectionner le bénéficiaire, la période, le montant et les informations de transaction disponibles, puis confirmer le paiement.

Garantir :

- Le suivi des paiements partiels et intégraux.
- Un historique de chaque opération.
- La prévention des doubles paiements.
- La traçabilité des corrections et annulations.
- L'indépendance des paiements CP et président.

Ne jamais considérer un paiement comme effectué avant sa confirmation par l'administration.

## 8. NOTIFICATIONS

Réutiliser le système de notifications existant.

Après confirmation d'un paiement, notifier le bénéficiaire en indiquant la période, le montant reçu, le statut et le solde restant.

La notification doit être consultable dans son historique et le statut doit être actualisé dans son interface financière.

Aucune notification ne doit être envoyée avant confirmation effective.

## 9. RAPPORTS PDF

Enrichir le système PDF existant avec trois rapports :

1. **CP :** ventes, chiffre d'affaires, taux appliqué, commission, paiements et solde.
2. **Président :** université, mandat, détail des ventes par CP, chiffre d'affaires global, commission, paiements et solde.
3. **Administration :** rapport global ou filtré par période, université, président et CP.

**Les PDF doivent reprendre exactement les données, filtres, commissions et statuts affichés dans les tableaux de bord correspondants.** Aucun calcul différent ne doit être effectué lors de leur génération.

Afficher la période, la date de génération et les montants en CDF.

## 10. EXIGENCES TECHNIQUES ET TESTS

- Éviter les requêtes N+1 et les traitements inutiles.
- Privilégier les agrégations SQL et les relations optimisées.
- Réutiliser le cache et les mécanismes existants.
- Sécuriser les accès côté backend.
- Garantir la cohérence et la traçabilité des données financières.
- Empêcher les doubles paiements.

Tester les taux paramétrables, les changements de président, les commissions historiques, les statistiques journalières et mensuelles, les paiements, les notifications, les permissions et la cohérence des PDF.

À la livraison, fournir les fichiers modifiés, migrations éventuelles, interfaces adaptées, optimisations et résultats des tests.

**CONSIGNE FINALE : analyser avant d'intervenir, réutiliser l'existant et ne modifier que ce qui est nécessaire. Préserver toutes les fonctionnalités opérationnelles de Muhtasari+. Les commissions doivent être configurables depuis l'administration, jamais codées en dur.**