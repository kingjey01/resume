# CORRECTIONS FRONT-END ET FIABILISATION DU PAIEMENT FLEXPAY — MUHTASARI+

## Objectif général

Corriger deux problèmes fonctionnels importants de Muhtasari+ :

1. Les dysfonctionnements de navigation et de lecture audio dans le front-end.
2. Les paiements FlexPay dont le montant est débité chez l'utilisateur, mais dont la transaction reste en attente parce que le callback de confirmation n'a pas été reçu ou traité.

Il faut corriger les causes réelles, sans se limiter à ajouter des messages d'alerte ou des contournements visuels.

---

# PARTIE A — CORRECTIONS FRONT-END

## 1. Corriger la navigation et les boutons d'action

### Problème constaté

Sur certaines pages ou étapes de l'application, les boutons tels que :
- Commencer ;
- Suivant ;
- Passer ;
- Continuer ;
- Terminer ;

ne déclenchent pas correctement l'action attendue.

Le fonctionnement semble parfois dépendre du passage de l'appareil en mode paysage. L'utilisateur est alors obligé de changer l'orientation de son téléphone pour poursuivre normalement.

### Comportement attendu

- Tous les boutons doivent fonctionner correctement en mode portrait.
- Le passage en mode paysage ne doit jamais être une condition obligatoire pour déclencher une action.
- Les boutons doivent conserver leur fonction réelle, indépendamment de l'orientation de l'écran.
- Vérifier les événements `onPressed`, les callbacks, les conditions de validation, les états de chargement et les transitions entre les différentes étapes.
- Vérifier que les boutons ne sont pas masqués, désactivés involontairement ou recouverts par un autre composant.
- Corriger les problèmes éventuels de débordement, de contraintes de hauteur et de largeur, de scroll ou de positionnement.
- Préserver les badges, les clips, les liens, les textes, les couleurs et les éléments de présentation déjà correctement positionnés.

Ne pas refaire inutilement le design. L'objectif est de conserver la présentation existante tout en rendant les interactions fiables.

## 2. Corriger la lecture des fichiers audio enregistrés et importés

### Erreur constatée

Lorsqu'un utilisateur enregistre un audio ou importe un fichier audio et souhaite l'écouter avant de poursuivre, l'application affiche parfois :

`Error in the lecture: NotSupportedError: The operation is not supported.`

La lecture ne démarre pas correctement.

### Comportement attendu

L'utilisateur doit pouvoir écouter son fichier audio avant de lancer son transfert ou de poursuivre le processus.

Cette possibilité doit fonctionner pour :
- Les audios enregistrés directement depuis l'application.
- Les audios importés depuis le téléphone.
- Les audios conservés temporairement dans les brouillons.
- Les audios en attente de transfert.

### Diagnostic et correction technique

Avant toute modification, identifier précisément :
- Le lecteur audio réellement utilisé.
- Les formats et codecs produits par l'enregistreur.
- Les formats acceptés par le lecteur sur Android, iOS et navigateur.
- Le type MIME réellement attribué aux fichiers.
- La manière dont les fichiers locaux sont référencés et chargés.
- Les éventuelles incompatibilités entre les URL locales, les fichiers Blob et les URL `blob:`.
- Les problèmes de durée de vie des ressources audio et de libération des lecteurs.

Ne pas supposer que tous les fichiers portant une extension `.mp3`, `.m4a`, `.wav` ou `.webm` possèdent réellement le codec correspondant.

### Fonctionnalités à garantir

- Lecture.
- Pause.
- Reprise.
- Arrêt.
- Affichage de la progression.
- Affichage de la durée et du temps écoulé.
- Gestion des erreurs avec un message compréhensible.
- Libération correcte des ressources audio.
- Empêcher plusieurs lecteurs de jouer simultanément.

Si un format n'est pas pris en charge par un navigateur ou un appareil, détecter cette incompatibilité et proposer un comportement approprié sans faire planter l'application.

Ne pas imposer une conversion audio inutile si le format peut être lu directement.

---

# PARTIE B — FIABILISATION DU PAIEMENT FLEXPAY CÔTÉ BACK-END

## 3. Problème critique : paiement débité sans confirmation dans Muhtasari+

### Situation constatée

Lorsqu'un utilisateur déclenche un paiement via FlexPay :

1. La demande de paiement est envoyée.
2. FlexPay peut débiter correctement le compte Mobile Money de l'utilisateur.
3. FlexPay doit normalement transmettre une notification de confirmation au back-end à travers son callback.
4. Cependant, certains callbacks ne sont pas reçus, arrivent tardivement ou ne sont pas correctement traités.
5. L'utilisateur reste alors bloqué sur l'écran d'attente.
6. Son paiement a pourtant été effectué, mais son achat ou son abonnement n'est pas activé.

Ce comportement est critique : il peut entraîner des paiements effectués sans attribution du service acheté.

## 4. Mettre en place un mécanisme de vérification directe auprès de FlexPay

Le système ne doit plus dépendre exclusivement du callback pour connaître le résultat d'un paiement.

Il faut étudier la documentation officielle de FlexPay et identifier son endpoint permettant de consulter le statut réel d'une transaction à partir de sa référence ou de son identifiant fournisseur.

Mettre ensuite en place un mécanisme de réconciliation automatique des transactions.

### Fonctionnement attendu

Deux mécanismes complémentaires doivent fonctionner :

**Mécanisme 1 : callback FlexPay**

- Continuer à recevoir les callbacks FlexPay.
- Vérifier leur authenticité selon le mécanisme officiel du fournisseur.
- Vérifier la référence de transaction, le montant, la devise et les informations du paiement.
- Mettre à jour la transaction si la confirmation est valide.

**Mécanisme 2 : interrogation directe de FlexPay**

Lorsqu'une transaction reste en attente et que son callback n'arrive pas :

- Un processus back-end doit identifier les transactions dont le statut est encore en attente.
- Il doit interroger directement l'API FlexPay pour obtenir leur état réel.
- Il doit récupérer le statut communiqué par FlexPay.
- Si le paiement est confirmé comme réussi, mettre à jour la transaction dans Muhtasari+.
- Si le paiement est refusé, échoué ou annulé, mettre à jour le statut correspondant.
- Si FlexPay indique toujours que le paiement est en cours, conserver le statut en attente et programmer une nouvelle vérification.
- Si l'API FlexPay est momentanément indisponible, enregistrer l'échec technique et réessayer ultérieurement.

Le processus doit être automatique et ne pas nécessiter une intervention manuelle de l'administrateur.

## 5. Garantir la cohérence et la sécurité des transactions

La réconciliation ne doit jamais provoquer une double attribution d'un achat ou d'un abonnement.

Respecter impérativement les règles suivantes :

- Chaque transaction doit posséder une référence unique.
- Vérifier la correspondance entre la transaction locale et la transaction retournée par FlexPay.
- Vérifier le montant, la devise et le statut officiel.
- Ne jamais considérer une simple réponse HTTP positive comme une preuve de paiement.
- Ne jamais activer un achat à partir d'un statut ambigu ou non confirmé.
- Rendre le traitement des callbacks et des vérifications de statut idempotent.
- Protéger les mises à jour concurrentes avec des transactions de base de données et des mécanismes de verrouillage adaptés.
- Une transaction déjà payée ne doit pas être créditée une deuxième fois.
- Une transaction échouée ne doit pas être transformée arbitrairement en transaction réussie.
- Conserver une trace des réponses FlexPay utiles à l'audit, sans exposer les données sensibles.

Les callbacks tardifs ne doivent pas écraser un statut final valide avec un ancien état intermédiaire.

## 6. Automatiser la réconciliation des paiements

Étudier l'architecture actuelle Django et Celery pour mettre en place une tâche périodique de vérification.

Cette tâche doit notamment :

- Rechercher les transactions en attente depuis une durée définie.
- Interroger FlexPay pour chacune d'elles, en respectant les limites de fréquence de son API.
- Appliquer un délai progressif entre les nouvelles tentatives.
- Éviter les interrogations répétitives inutiles.
- Enregistrer la date de dernière vérification et le nombre de tentatives.
- Arrêter les vérifications lorsqu'un état final fiable est obtenu.
- Prévoir une gestion des transactions qui restent indéterminées trop longtemps.
- Permettre à l'administrateur de retrouver facilement les transactions nécessitant une investigation.

Ne pas lancer de requêtes FlexPay à chaque rafraîchissement de page ou à chaque ouverture de l'application.

## 7. Synchroniser correctement le statut dans l'interface

Le front-end doit récupérer le véritable état de la transaction depuis le back-end.

Pendant l'attente :
- Afficher clairement que la vérification du paiement est en cours.
- Actualiser le statut à intervalle raisonnable.
- Ne pas laisser l'utilisateur bloqué indéfiniment sur un écran d'attente.
- Dès que le back-end confirme le paiement, actualiser automatiquement l'interface.
- Activer l'achat, le résumé ou l'abonnement correspondant uniquement après confirmation fiable.
- Si le paiement a échoué ou a été annulé, afficher le résultat réel.
- Si le statut reste indéterminé, informer l'utilisateur que la vérification continue, sans lui demander de payer une deuxième fois.

La vérification côté interface ne remplace jamais la vérification côté serveur.

## 8. Respecter les différents types de paiements

Identifier les différents parcours FlexPay déjà présents dans l'application, notamment :
- Achat d'un résumé.
- Abonnement QCM.
- Paiement effectué pour un autre étudiant, si ce parcours utilise FlexPay.

La confirmation doit attribuer le service au bon bénéficiaire, sans confondre le payeur et le bénéficiaire.

Réutiliser la logique métier existante d'activation des achats et abonnements. Ne pas créer un deuxième mécanisme d'attribution indépendant.

---

# PARTIE C — AUDIT, TESTS ET NON-RÉGRESSION

## 9. Audit préalable obligatoire

Avant de modifier le code :

- Identifier les fichiers front-end responsables de la navigation et de la lecture audio.
- Identifier les services et dépendances de lecture audio.
- Identifier les modèles Django de transactions FlexPay.
- Identifier les vues, endpoints, callbacks et services de paiement.
- Examiner les tâches Celery et la configuration de Celery Beat.
- Vérifier la documentation FlexPay et confirmer les possibilités réelles de consultation du statut.
- Identifier les mécanismes actuels d'attribution des achats et abonnements.

Ne pas inventer d'endpoint FlexPay ni supposer que le fournisseur autorise une opération qui n'est pas documentée.

## 10. Tests obligatoires

### Front-end

Tester :
- Navigation en mode portrait.
- Navigation en mode paysage.
- Tous les boutons Commencer, Suivant, Passer et Terminer concernés.
- Lecture d'un audio enregistré.
- Lecture d'un audio importé.
- Lecture après retour dans un brouillon.
- Pause, reprise, arrêt et progression.
- Gestion d'un format audio incompatible.

### FlexPay

Tester les scénarios suivants :

1. Paiement réussi avec callback reçu normalement.
2. Paiement réussi avec callback volontairement non reçu.
3. Paiement réussi avec callback reçu en retard.
4. Paiement débité, mais API de statut temporairement indisponible.
5. Paiement réellement échoué.
6. Paiement annulé.
7. Paiement toujours en cours.
8. Callback reçu plusieurs fois.
9. Callback et interrogation du statut confirmant simultanément le même paiement.
10. Vérification qu'un achat ou un abonnement n'est jamais attribué deux fois.

Vérifier également que le payeur et le bénéficiaire restent correctement identifiés.

## 11. Contraintes de réalisation

- Ne pas casser les paiements FlexPay actuellement fonctionnels.
- Préserver les règles métier et les parcours existants.
- Ne pas modifier inutilement les écrans qui fonctionnent déjà.
- Éviter les dépendances supplémentaires non nécessaires.
- Respecter les transactions SQL, l'idempotence et la sécurité des API.
- Prévoir les migrations nécessaires si de nouveaux champs sont requis.
- Fournir les fichiers complets modifiés et expliquer leur rôle.
- Présenter les tests réellement exécutés et leurs résultats.
- Distinguer les tests simulés des tests effectués avec FlexPay en environnement réel.
- Ne procéder à aucun déploiement en production sans autorisation explicite.

**Résultat final attendu :** une navigation front-end fiable, une lecture audio fonctionnelle pour les fichiers enregistrés et importés, et un système de paiement capable de confirmer automatiquement une transaction même lorsque FlexPay n'a pas transmis son callback.