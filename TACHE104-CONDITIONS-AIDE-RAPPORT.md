# Conditions, À propos, Aide & Support restaurés — rapport

Date : 2026-12-16

- Paramètres : **Conditions d'utilisation**, **Aide & Support** et **À propos**
  réaffichés (le drapeau `_afficherOptionsAVenir` ne masque plus que
  Sécurité du compte et Coffre personnel, toujours non opérationnels).
- Toute référence visible au coffre-fort, à la sauvegarde chiffrée E2EE, au
  code/moyen de récupération et à la restauration a été retirée de :
  - l'écran À propos (puces et guide) ;
  - le dialogue Aide & Support (rubrique 8 → « Changement de téléphone ») ;
  - les Conditions d'utilisation (section 6 → « Stockage Local des Données »,
    section 8 sans sauvegardes chiffrées) ;
  - la Politique de confidentialité (avertissement, suppression de l'ancienne
    section sauvegarde/E2EE, sécurité, droits, conservation, renumérotation).
- Nouveau message affiché : les données personnelles sont conservées
  uniquement sur le téléphone ; en cas de changement/perte/réinitialisation
  de l'appareil elles sont perdues pour l'instant, et l'équipe technique
  travaille sur une solution de récupération pour une prochaine mise à jour.
- Écrans, routes et code métier du coffre/sécurité conservés (masqués).
- Flutter : analyse sans erreur, tests exécutés après modification.
