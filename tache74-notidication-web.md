# PWA MUHTASARI+ — ACTIVATION DU SYSTÈME RÉEL DE NOTIFICATIONS PUSH

## 1. Objectif

Finaliser l'implémentation des notifications push dans la version **PWA uniquement** de Muhtasari+.

Actuellement, l'application dispose de boutons de test et de diagnostic des notifications. Il faut maintenant retirer ces éléments de test de l'interface et activer le véritable mécanisme de demande d'autorisation, d'enregistrement des tokens et de réception des notifications push.

## 2. Demande automatique de permission

Dès la première ouverture de la PWA, déclencher le processus de demande d'autorisation des notifications push.

- Déclencher cette demande à l'ouverture de l'application ou dès l'arrivée sur l'écran d'accueil, selon le moment techniquement approprié.
- Vérifier d'abord si l'autorisation a déjà été accordée ou refusée.
- Ne pas redemander inutilement une permission déjà accordée.
- Si l'utilisateur accepte, poursuivre automatiquement l'initialisation des notifications.
- Si l'utilisateur refuse, conserver le fonctionnement normal de l'application sans bloquer son accès.
- Respecter les restrictions des navigateurs concernant les demandes de permission et les interactions utilisateur. Si une interaction explicite est nécessaire, afficher une invitation claire plutôt que de contourner les règles du navigateur.

## 3. Enregistrement réel des tokens FCM

Lorsque l'utilisateur accorde la permission :

- Initialiser Firebase Cloud Messaging dans la PWA.
- Récupérer le véritable token FCM du navigateur.
- Enregistrer ce token dans la base de données via le mécanisme backend déjà existant.
- Associer correctement le token à l'utilisateur authentifié.
- Réutiliser la logique actuelle d'enregistrement des tokens déjà utilisée par la version Android.
- Gérer le renouvellement ou le changement du token afin de maintenir son actualité.
- Éviter les enregistrements en double.
- Ne jamais associer un token au mauvais compte lors d'une déconnexion ou d'un changement d'utilisateur.

## 4. Envoi et réception des notifications

Conserver intégralement le système actuel d'envoi des notifications côté backend.

L'objectif est simplement de permettre à la PWA de s'inscrire correctement au système existant afin que les notifications soient envoyées et reçues comme pour Android.

- Réutiliser les mécanismes existants d'envoi des messages FCM.
- Ne pas créer un deuxième système de notifications indépendant.
- Vérifier la configuration du service worker et la réception des notifications lorsque la PWA est en arrière-plan.
- Vérifier également l'affichage des notifications lorsque la PWA est active, selon les possibilités de la plateforme.
- Respecter les règles de Firebase et les restrictions propres aux navigateurs.

## 5. Nettoyage de l'interface

- Retirer les boutons de test des notifications.
- Retirer les boutons de diagnostic destinés aux tests techniques.
- Supprimer uniquement les éléments de test visibles dans l'interface de la PWA.
- Ne pas supprimer les mécanismes techniques nécessaires au fonctionnement réel des notifications.
- Ne pas toucher aux écrans ou fonctionnalités sans rapport avec cette tâche.

## 6. Périmètre strict : PWA uniquement

Cette intervention doit concerner exclusivement la version Web/PWA.

**Ne pas modifier :**
- Le fonctionnement des notifications Android.
- Le code natif Android.
- Le fonctionnement iOS existant.
- Les mécanismes backend actuels d'envoi des notifications.
- Les autres fonctionnalités de Muhtasari+.
- Les parcours d'authentification, d'achat ou d'abonnement.

Analyser les fichiers partagés entre Flutter Web et les autres plateformes avant toute modification. Isoler les changements avec des conditions de plateforme appropriées afin d'éviter toute régression.

## 7. Vérifications obligatoires

Tester sur la PWA installée et dans le navigateur :

1. Première ouverture avec permission non encore demandée.
2. Acceptation de la permission.
3. Récupération du token FCM.
4. Enregistrement du token dans la base de données avec le bon utilisateur.
5. Envoi d'une vraie notification depuis le système backend existant.
6. Réception lorsque la PWA est au premier plan.
7. Réception lorsque la PWA est en arrière-plan.
8. Fermeture et réouverture de la PWA.
9. Connexion avec un autre compte et vérification de l'association des tokens.
10. Refus de permission et vérification que l'application reste utilisable.

Vérifier également la configuration Firebase, le service worker, les certificats et les conditions HTTPS nécessaires au fonctionnement des notifications Web.

## 8. Qualité du code

Respecter les bonnes pratiques Flutter Web, Firebase et Django :
- Validation des données côté backend.
- Gestion propre des erreurs et des permissions.
- Aucun token exposé inutilement.
- Éviter les requêtes répétitives et les enregistrements en double.
- Préserver les performances et la compatibilité des autres plateformes.
- Ne pas introduire de dépendances inutiles.

**Résultat attendu :** dès sa première utilisation de la PWA, l'utilisateur est invité à autoriser les notifications. Après acceptation, son token FCM est enregistré dans la base de données selon la logique existante d'Android et il peut recevoir les véritables notifications envoyées par le backend.

À la fin, fournir la liste des fichiers modifiés, expliquer le fonctionnement implémenté et présenter les résultats des tests réellement effectués. Ne pas effectuer de déploiement sans autorisation.