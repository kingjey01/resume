# Mission : Audit et diagnostic des notifications Push de Muhtasari+ (PWA)

Tu as accès au dépôt du projet et au serveur VPS. Je souhaite que tu réalises une investigation complète du système de notifications Push de la version Web/PWA de Muhtasari+.

**URL de la PWA :**
https://resumecours.gestionhospitaliare.site/

**Projet Firebase :**
resumeplus-2d47f

## 1. Problème constaté

La PWA est actuellement déployée et accessible sur le VPS.

Les tests suivants sont déjà concluants :
- La page d'accueil se charge correctement.
- La création de compte fonctionne.
- La connexion fonctionne.
- L'utilisateur peut accéder à l'application.
- Les fichiers Flutter Web et les fichiers du service worker sont accessibles en HTTP 200.
- L'API Django fonctionne.
- Les fichiers statiques et médias Django sont accessibles.

Cependant, les notifications Push ne fonctionnent pas.

Deux problèmes sont constatés :
1. Aucun message ne demande à l'utilisateur l'autorisation de recevoir les notifications.
2. Les notifications Push ne sont pas reçues, même si les clés et configurations Firebase ont déjà été renseignées.

## 2. Première mission : investigation sans modification

Avant de toucher au code, examine intégralement l'implémentation actuelle.

Vérifie notamment :

### A. Flutter Web
- L'initialisation de Firebase sur la plateforme Web.
- La configuration Firebase réellement chargée par la PWA.
- L'utilisation de Firebase Messaging.
- La détection de la plateforme Web.
- L'appel à la demande d'autorisation de notifications.
- La récupération du token FCM.
- L'enregistrement du token auprès du backend Django.
- Les éventuelles conditions empêchant l'exécution de ce processus.

### B. Service Workers
Examine :
- `sw.js`
- `firebase-messaging-sw.js`
- `flutter_service_worker.js`
- `firebase-config.js`
- `flutter_bootstrap.js`
- `index.html`

Vérifie particulièrement :
- Le scope des service workers.
- Leur enregistrement effectif dans le navigateur.
- Les conflits éventuels entre le service worker Flutter et celui de Firebase Messaging.
- Les chemins des fichiers importés.
- La version du SDK Firebase.
- La compatibilité entre les versions Firebase utilisées.
- La gestion des notifications en premier plan et en arrière-plan.

### C. Firebase Console
Vérifie les éléments nécessaires au fonctionnement de Firebase Cloud Messaging sur le Web :
- Configuration de l'application Web.
- Clé VAPID publique.
- Configuration Cloud Messaging.
- Correspondance entre les clés configurées dans Flutter et celles du projet Firebase.
- Autorisations et éventuelles restrictions.

Ne considère pas qu'une clé est correcte simplement parce qu'elle existe dans un fichier. Vérifie sa cohérence avec le projet Firebase.

### D. Backend Django
Examine :
- Les modèles de stockage des tokens FCM.
- Les API d'enregistrement et de suppression des tokens.
- Les permissions d'accès à ces API.
- Le lien entre le token et le compte utilisateur.
- Le système d'envoi des notifications.
- Les erreurs éventuelles dans Celery, les logs Django et Firebase Admin SDK.
- La distinction entre les tokens Android et les tokens Web.

Vérifie également si le backend accepte correctement les tokens générés par une PWA.

## 3. Deuxième mission : réaliser des tests réels

Ne te limite pas à une lecture du code.

Effectue des tests techniques et identifie précisément à quel niveau le processus échoue.

Je veux notamment savoir :

1. Le navigateur détecte-t-il la possibilité de recevoir des notifications ?
2. Le service worker Firebase est-il effectivement enregistré ?
3. Le navigateur peut-il demander l'autorisation ?
4. Un token FCM Web peut-il être généré ?
5. Le token peut-il être enregistré dans Django ?
6. Le backend peut-il envoyer une notification de test à ce token ?
7. La notification arrive-t-elle lorsque l'application est ouverte ?
8. La notification arrive-t-elle lorsque l'application est en arrière-plan ?

Si un test nécessite une interaction humaine, indique précisément la manipulation à effectuer.

Ne simule pas un résultat positif. Distingue clairement les tests réussis, échoués et non réalisables.

## 4. Troisième mission : rapport avant correction

Après les investigations, fournis-moi un rapport structuré avec :

- Les fichiers examinés.
- Les composants Firebase vérifiés.
- Les problèmes réellement identifiés.
- Les preuves techniques et les logs.
- La cause exacte de l'absence de demande d'autorisation.
- La cause exacte de l'échec des notifications Push.
- Les corrections nécessaires, fichier par fichier.
- Les tests qui permettront de confirmer la résolution.

Ne modifie pas encore les fichiers avant de présenter ce diagnostic.

## 5. Contraintes impératives

- Ne touche pas au fonctionnement Android natif.
- Ne modifie pas FlexPay.
- Ne modifie pas les fonctionnalités d'abonnement.
- Ne change pas les configurations de paiement.
- Ne supprime aucune clé Firebase existante.
- Ne modifie pas les données des utilisateurs.
- Ne lance aucune migration de base de données sans justification et autorisation.
- Ne redémarre pas Apache inutilement.
- Ne modifie pas les fichiers de configuration Apache sans nécessité démontrée.

Si une correction est nécessaire, elle devra être ciblée sur la PWA et le système Push Web, sans régression sur Android.

**Important :** la priorité est de comprendre pourquoi la demande d'autorisation ne s'affiche même pas. Il faut ensuite vérifier toute la chaîne allant du navigateur jusqu'à Firebase et Django.

Je veux un diagnostic fondé sur des preuves, pas une correction faite au hasard.