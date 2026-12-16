# Accueil (barre de recherche) et menu épuré — rapport

Date : 2026-12-16

## 1. Barre de recherche dans le fond bleu

- La barre n'est plus en superposition externe (`Positioned(bottom: -25)`) :
  elle est réintégrée dans la colonne de l'en-tête, **entièrement dans la zone
  bleue**, centrée, largeur max 720 px, coins arrondis et ombre conservés.
- Hauteur du fond bleu portée de 260+top à **340+top** : elle tient compte du
  titre, du sous-titre, de l'identifiant public, du texte de parrainage
  (plusieurs lignes sur mobile) et de la barre de recherche, avec un espacement
  de 16 px avant la recherche et une marge confortable avant la courbe
  inférieure (le clip remonte de 50 px sur les bords).
- Suppression de l'espace artificiel de 45 px sous l'en-tête : la zone blanche
  commence après le fond bleu (espacement normal de 20 px).
- Couleurs, dégradé, forme courbe (`_HeaderClipper`) et identité visuelle
  inchangés ; menu Options, notifications, rafraîchissement et recherche non
  modifiés.

## 2. Options non disponibles masquées temporairement

Dans `SettingsScreen`, un drapeau `_afficherOptionsAVenir = false` masque :
- Sécurité du compte ;
- Coffre personnel ;
- Conditions d'utilisation ;
- Aide & Support ;
- À propos.

Conservés et fonctionnels : Profil, Abonnement, Suivi financier (CP),
Apparence, Notifications Web, Politique de confidentialité, Suppression du
compte. Aucun écran, code métier, route ou donnée supprimé : la réactivation
consiste à repasser le drapeau à `true`. Le menu Options de l'accueil
(Notifications, File d'attente, Paramètres) reste inchangé.

## Tests

- Flutter : **181/181 OK** (analyse sans erreur sur les deux fichiers
  modifiés ; test widget Options/accueil existant toujours vert).
- Vérification visuelle multi-tailles (mobile étroit, tablette) à faire sur
  appareil après publication.
