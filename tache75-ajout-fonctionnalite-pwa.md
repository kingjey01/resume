# MUHTASARI+ — MISE À NIVEAU DES FONCTIONNALITÉS AUDIO ET PAIEMENT DANS LA PWA

## Objectif général

Actuellement, plusieurs fonctionnalités disponibles dans les versions Android et iOS ne sont pas encore correctement implémentées dans la version PWA.

L'objectif est d'analyser leur fonctionnement dans les applications mobiles existantes, puis de reproduire les mêmes fonctionnalités dans la PWA, en respectant les particularités techniques du navigateur.

**Périmètre strict : travailler exclusivement sur la version PWA. Ne pas modifier le fonctionnement Android et iOS.**

## 1. Initialisation du lecteur audio dans la PWA

Actuellement, le module de lecture audio n'est pas correctement initialisé dans la PWA.

Analyser son implémentation dans Android et iOS, puis adapter le même fonctionnement à la version Web.

Fonctionnalités attendues :
- Initialisation correcte du lecteur audio dès que nécessaire.
- Possibilité de lire les enregistrements et les fichiers audio associés aux cours.
- Démarrer, mettre en pause et reprendre une lecture.
- Arrêter la lecture.
- Gérer correctement la progression et la durée du fichier audio.
- Permettre la lecture depuis la page ou le contenu actuellement consulté.
- Synchroniser correctement les commandes du lecteur avec l'état réel de lecture.
- Gérer les erreurs de chargement et de lecture.
- Éviter les conflits entre plusieurs lecteurs ou plusieurs lectures simultanées.

Reprendre les comportements et les règles métier de la version Android, sans simplement copier du code natif incompatible avec Flutter Web.

## 2. Enregistrement audio : chargement des professeurs

Dans le formulaire d'enregistrement audio de la PWA, le champ permettant de sélectionner le professeur n'est actuellement pas disponible.

Implémenter le même mécanisme que dans Android et iOS :

- Afficher un champ de sélection du professeur.
- Charger dynamiquement les professeurs depuis les données disponibles dans le backend.
- Respecter les relations existantes entre université, promotion, filière, cours et professeur.
- Appliquer les mêmes filtres et règles de sélection que dans les applications mobiles.
- Conserver correctement l'identifiant du professeur sélectionné.
- Gérer les chargements, les listes vides et les erreurs réseau.
- Ne pas utiliser de données statiques ou de professeurs codés en dur.

Le formulaire PWA doit proposer les mêmes possibilités de sélection que le formulaire Android.

## 3. Implémentation des brouillons audio et de la file d'attente

C'est une fonctionnalité importante qui manque actuellement dans la PWA.

Dans Android, le système permet de conserver jusqu'à cinq enregistrements audio en attente, même lorsque l'utilisateur quitte l'écran ou ferme l'application.

Reproduire ce mécanisme dans la PWA, en tenant compte des possibilités de stockage du navigateur.

### Fonctionnement attendu

- Permettre à l'utilisateur d'enregistrer un audio et de le conserver comme brouillon.
- Enregistrer automatiquement les informations associées à chaque audio.
- Conserver les brouillons même après la fermeture ou le rechargement de la PWA, dans la limite des possibilités du stockage disponible.
- Permettre de retrouver les enregistrements non encore envoyés.
- Autoriser l'utilisateur à reprendre et soumettre un enregistrement ultérieurement.
- Permettre de supprimer un brouillon lorsque cela est autorisé.
- Préserver les informations associées à chaque enregistrement.

### Données à conserver pour chaque brouillon

- Le fichier audio local.
- Le titre de l'enregistrement.
- Le cours sélectionné.
- Le professeur sélectionné.
- Les autres informations obligatoires du formulaire.
- La date de création.
- Le statut de l'enregistrement : brouillon, en attente, en cours d'envoi, envoyé ou échec.

### File d'attente

- Prévoir une capacité de cinq enregistrements en attente, conformément au fonctionnement Android.
- Ne jamais écraser un enregistrement existant lorsqu'un nouvel audio est créé.
- Afficher clairement les enregistrements conservés.
- Permettre de soumettre chaque enregistrement avec toutes ses informations.
- Gérer les interruptions réseau et les échecs d'envoi.
- Permettre de réessayer l'envoi sans devoir refaire l'enregistrement.
- Éviter les doublons lors des nouvelles tentatives.

### Stockage et contraintes PWA

Étudier une solution adaptée au navigateur, notamment IndexedDB pour conserver les fichiers audio et leurs métadonnées.

Ne pas se limiter à SharedPreferences ou à un stockage temporaire qui disparaît à la fermeture de l'application.

Tenir compte des quotas de stockage, de la disponibilité réelle des fichiers et des restrictions du navigateur. Prévoir une gestion propre des erreurs lorsque le stockage est insuffisant ou indisponible.

L'utilisateur ne doit pas perdre silencieusement ses enregistrements.

## 4. Paiement pour un autre étudiant dans la PWA

La fonctionnalité « Payer pour un autre » doit également être disponible dans la PWA, comme dans la version Android.

L'implémenter pour :
- L'achat individuel d'un résumé.
- La souscription à un abonnement QCM.

### Fonctionnement attendu

Proposer deux possibilités :
1. Payer pour moi-même.
2. Payer pour un autre étudiant.

Lorsque l'utilisateur choisit de payer pour un autre :

- Préremplir le numéro du payeur avec celui associé au compte connecté.
- Autoriser la saisie d'un autre numéro Mobile Money.
- Demander le numéro de téléphone du bénéficiaire.
- Vérifier que le bénéficiaire possède un compte étudiant actif.
- Afficher l'identité du bénéficiaire avant confirmation.
- Effectuer le paiement avec le numéro du payeur.
- Attribuer exclusivement le résumé ou l'abonnement au bénéficiaire après confirmation effective du paiement.
- Créer et envoyer la notification au bénéficiaire, et non au payeur.

Conserver toute la traçabilité de la transaction : compte payeur, compte bénéficiaire, numéro Mobile Money utilisé, montant, référence et statut.

Réutiliser les mécanismes backend déjà développés pour cette fonctionnalité. Ne pas créer un second système de paiement indépendant.

La présentation doit être adaptée à la PWA tout en conservant les règles métier et le parcours déjà définis pour Android.

## 5. Architecture et compatibilité

Avant toute modification :

- Examiner les implémentations Android et iOS.
- Identifier les composants Flutter partagés et les parties exclusivement natives.
- Examiner les API Django existantes.
- Réutiliser les services et les modèles déjà disponibles.
- Identifier les adaptations nécessaires pour le navigateur.
- Isoler les modifications propres au Web.

Ne pas copier directement des fonctionnalités natives qui dépendent de services Android ou iOS non disponibles dans un navigateur.

Pour les fonctionnalités audio, tenir compte des restrictions PWA concernant le stockage local, le cycle de vie, la lecture et l'enregistrement audio.

Ne pas prétendre garantir un traitement en arrière-plan que le navigateur ne permet pas réellement.

## 6. Sécurité, optimisation et qualité du code

- Valider toutes les données côté Flutter et côté Django.
- Ne jamais faire confiance aux informations envoyées par le navigateur.
- Vérifier les permissions et l'identité de l'utilisateur.
- Éviter les requêtes SQL répétitives et les problèmes N+1.
- Utiliser correctement les transactions et les mécanismes d'idempotence pour les paiements et les soumissions audio.
- Éviter les doublons de fichiers, de transactions et d'enregistrements.
- Optimiser les transferts de fichiers et la consommation mémoire.
- Libérer correctement les ressources audio.
- Gérer les erreurs réseau et les interruptions sans perte silencieuse de données.
- Éviter les dépendances inutiles et la duplication de code.

## 7. Tests et validation

Effectuer les tests suivants exclusivement sur la PWA :

**Lecture audio**
- Initialisation du lecteur.
- Lecture, pause, reprise et arrêt.
- Lecture depuis les contenus de cours.
- Gestion des erreurs.

**Enregistrement et brouillons**
- Chargement des professeurs.
- Sélection du cours et du professeur.
- Création de plusieurs enregistrements.
- Conservation de cinq brouillons.
- Fermeture et réouverture de la PWA.
- Vérification de la persistance des fichiers et des métadonnées.
- Soumission, échec réseau et nouvelle tentative.
- Vérification de l'absence de doublons et de pertes de fichiers.

**Paiement**
- Paiement personnel.
- Paiement pour un autre étudiant.
- Numéro Mobile Money différent de celui du compte.
- Bénéficiaire inexistant ou inactif.
- Paiement réussi, échoué et annulé.
- Vérification de l'attribution et des notifications au bon compte.

## 8. Consigne finale

Ne pas effectuer de modifications globales inutiles.

Ne pas modifier les versions Android et iOS, leurs fonctionnalités audio, leur file d'attente ou leur paiement.

Travailler uniquement sur la PWA et réutiliser les mécanismes métier déjà existants.

Avant de terminer, fournir :
- La liste des fichiers modifiés.
- Les fonctionnalités effectivement implémentées.
- Les éventuelles limitations techniques propres aux navigateurs.
- Les tests exécutés et leurs résultats.
- Les éventuels problèmes restant à résoudre.

**Résultat attendu : la PWA doit retrouver les mêmes possibilités fonctionnelles qu'Android pour la lecture audio, la sélection des professeurs, les brouillons et la file d'attente de cinq enregistrements, ainsi que le paiement pour un autre étudiant, avec une implémentation adaptée au Web, sécurisée et performante.**