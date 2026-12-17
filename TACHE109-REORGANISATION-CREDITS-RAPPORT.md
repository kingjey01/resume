# Réorganisation des sous-onglets Résumé — rapport

Date : 2026-12-17

## Changements (interface uniquement)

- `AllSummariesScreen` : les 4 sous-onglets de Résumé sont désormais
  **Tous**, **Récents**, **Crédits d'heures**, **Forfaits d'heures** ;
  « Payants » retiré (onglet et méthode associée). Les 4 onglets principaux
  (Accueil, Résumé, Mes achats, Exercices) sont inchangés.
- `HourCreditsScreen` : nouveau paramètre `mode` (`HourCreditsMode.wallet` /
  `HourCreditsMode.packs`), même service et mêmes API (`/hour-wallet/`,
  `/hour-packs/`, achat) — aucun second portefeuille ni historique.
  - **Crédits d'heures** : solde disponible (heures + minutes, détail essai /
    bonus / acheté), consommation (heures utilisées, nombre de sessions),
    bonus et crédits d'essai (minutes d'inscription, heures de parrainage).
    Sans forfaits à l'achat ni historique détaillé.
  - **Forfaits d'heures** : solde en rappel, cartes de forfaits provenant de
    l'admin (nom, description, volume, prix/devise, badge promo, bouton
    Acheter Mobile Money), résumé des achats (nombre + volume), historique des
    mouvements du portefeuille.
- Présentation : marges régulières (`EdgeInsets` 12–16, cartes espacées de
  12–14 px, arrondis 16, élévation légère), titres de section icônes,
  distinction visuelle solde / consommation / bonus, boutons et lignes
  adaptés aux petits écrans.
- Aucune modification de la logique métier (portefeuille, consommation,
  parrainage, paiement, abonnements, données).

## Tests

- Flutter : **184/184 OK**, analyse sans erreur sur les deux fichiers.
- Vérification visuelle multi-tailles sur appareil après publication.

## Masquage de l'option « Gérer mes référentiels personnels »

- `edit_profile_screen.dart` : bouton « Gérer mes référentiels personnels »
  retiré de la modification du profil (la saisie libre université/filière/
  promotion reste disponible). L'écran `PersonalRefsScreen`, sa route et les
  données locales sont conservés pour une réactivation ultérieure.
- Aucune autre entrée UI vers la gestion des référentiels (création de profil
  inchangée).
- Flutter : 184/184 OK.
