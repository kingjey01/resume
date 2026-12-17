# Textes crédits d'heures, navigation Résumé et forfaits de test — rapport

Date : 2026-12-17

## 1. Contenus mis à jour

- **Accueil** : message de parrainage orienté heures — minutes d'essai à
  l'inscription, 1 h de bonus pour le parrain après le premier forfait d'au
  moins 3 h du filleul, après validation du paiement.
- **Conditions d'utilisation** : section 4 réécrite (forfaits d'heures
  administrés, consommation = durée réelle, une seule déduction transcription +
  résumé, fichier limité à 3 h, crédits d'essai 30 min, bonus parrain 1 h au
  premier achat éligible ≥ 3 h, portefeuille essai/bonus/acheté distincts,
  abonnements existants conservés) ; sections 8 et 9 actualisées (portefeuille,
  historique des mouvements, 3 h).
- **Politique de confidentialité** : section 4 (historique des crédits
  conservé), section 5 (soldes essai/bonus/achetés, historique achats/
  réservations/consommations/remboursements/ajustements, bonus de parrainage et
  lien de parrainage ; mention « sauvegardes chiffrées » retirée car non
  implémentée).
- **Aide & Support** : rubrique 7 réécrite (crédits/forfaits/abonnements,
  achat depuis Résumé → Crédits d'heures ou Abonnements, 3 h max, échec
  remboursé), rubrique 7 bis parrainage, rubrique 9 solde de crédits.
- **À propos** : puce « Crédits d'heures et forfaits », guide
  « Crédits d'heures » ; les coordonnées de contact existantes sont conservées.
- **Paramètres → Abonnement** : sous-titre « Abonnements, forfaits et crédits
  d'heures ».

## 2. Navigation Crédits d'heures dans l'onglet Résumé

- Quatre onglets principaux inchangés (Accueil, Résumé, Mes achats, Exercices).
- `AllSummariesScreen` : `TabController` à 4 navigations — Tous, Payants,
  Récents, **Crédits d'heures** ; la 4e affiche `HourCreditsScreen(embedded:
  true)` (même service/API que l'écran Abonnements, aucun second portefeuille).
- `HourCreditsScreen` enrichi et réutilisable : solde total formaté heures +
  minutes, distinction essai / bonus / acheté ; consommation (heures utilisées
  et nombre de sessions) ; forfaits (nombre acheté, volume acheté, liste des
  forfaits du serveur avec achat Mobile Money) ; bonus et crédits d'essai ;
  historique lisible en français avec entrées/sorties colorées et solde après
  mouvement ; actualisation (bouton + tirer-pour-rafraîchir), erreur avec
  « Réessayer ». L'accès depuis Paramètres → Abonnements (icône sablier) est
  conservé et pointe vers le même écran.

## 3. Migration de données des forfaits de test

`payments/migrations/0020_seed_hour_packs_test.py` (`RunPython`, réversible) :
crée, par clé métier `nom`, sans doublon et sans écraser un forfait existant :
Forfait 1 heure (60 min), 2 heures (120), 3 heures (180), 4 heures (240),
5 heures (300), 10 heures (600).

Règles de prix respectées : aucun prix fictif ni nul actif — les six forfaits
sont créés avec `price=0` et `is_active=False`, immédiatement visibles dans
Django Admin. L'administrateur renseigne les prix réels puis active chaque
forfait ; ils deviennent alors proposés par `/api/hour-packs/` et achetables
dans Flutter (aucun prix codé en dur).

## 4. Tests

- Backend `payments.test_hours` : **10/10 OK**, dont migration idempotente
  (6 forfaits, aucun doublon, inactifs tant que le prix n'est pas configuré).
- Flutter : **184/184 OK**, analyse sans erreur.
- Non-régression backend complète : à rejouer avant déploiement (seuls des
  textes Flutter et une migration additive ont changé).
- Vérifications visuelles sur appareil (4e onglet, scroll du portefeuille,
  achat après configuration admin) à faire après publication.

## Déploiement production (2026-12-17)

- Migration `payments.0020_seed_hour_packs_test` appliquée ; les 6 forfaits de
  test existent en base, inactifs (`price=0`, `is_active=False`) en attente de
  configuration des prix dans l'admin.
- PWA **1.1.79+129** live (`version.json` vérifié, accueil 200).
