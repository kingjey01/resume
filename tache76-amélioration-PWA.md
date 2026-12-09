## Complément — Suivi détaillé et persistant des envois et traitements audio dans la PWA

### 1. Objectif

Améliorer le système d'envoi des enregistrements audio dans la PWA afin de proposer un suivi aussi détaillé que possible, comparable à l'expérience Android et iOS.

L'utilisateur ne doit pas recevoir uniquement une notification indiquant que l'envoi est terminé. Il doit pouvoir consulter visuellement toutes les étapes de l'envoi et du traitement de son audio, depuis le transfert initial jusqu'au résultat final du traitement.

Cette fonctionnalité concerne exclusivement la PWA. Ne pas modifier le fonctionnement Android ou iOS.

### 2. Suivi détaillé du transfert audio

Pendant l'envoi d'un enregistrement, afficher une interface de suivi comprenant, selon les informations disponibles :

- Nom de l'enregistrement.
- Date et heure de soumission.
- Taille totale du fichier.
- Volume déjà transféré.
- Pourcentage de progression.
- Barre de progression actualisée en temps réel.
- Vitesse de transfert, si disponible.
- Temps restant estimé, uniquement si une estimation suffisamment fiable est possible.
- État actuel du transfert.

Les états doivent être clairement différenciés :

- En attente d'envoi.
- Préparation de l'envoi.
- Envoi en cours.
- Envoi interrompu.
- Échec de l'envoi.
- Envoi terminé et réception confirmée par le serveur.

Ne jamais afficher « Envoyé » simplement parce que la requête HTTP a commencé ou que le transfert local semble terminé. Attendre une réponse serveur confirmant la réception et l'enregistrement effectif du fichier.

### 3. Suivi du traitement après réception

Une fois le fichier reçu par le serveur, continuer le suivi au lieu de considérer le processus comme terminé.

Afficher les étapes réellement gérées par le backend, notamment lorsqu'elles s'appliquent :

1. Audio reçu par le serveur.
2. Audio en attente de transcription.
3. Transcription en cours.
4. Transcription terminée.
5. Résumé en attente de génération.
6. Génération du résumé par l'intelligence artificielle.
7. Résumé généré.
8. En attente de validation du professeur.
9. Résumé validé.
10. Résumé publié et disponible aux étudiants.

Adapter les étapes au workflow réel existant. Ne pas créer artificiellement des statuts qui ne correspondent pas aux traitements du backend.

Chaque étape doit afficher son état : en attente, en cours, terminée ou échouée. En cas d'échec, afficher un message compréhensible et, lorsque cela est autorisé, une action de relance.

### 4. Synchronisation avec le backend

Ne pas se limiter à un suivi local côté Flutter.

Analyser les mécanismes déjà utilisés dans Android et iOS ainsi que les modèles, statuts, tâches Celery, endpoints et notifications existants dans Django.

Réutiliser en priorité les données de suivi déjà disponibles côté serveur.

Si nécessaire, mettre en place un mécanisme de consultation périodique de l'état du traitement, avec une fréquence raisonnable et une interruption automatique lorsque le traitement est terminé ou échoué.

La PWA doit pouvoir retrouver le statut réel d'un enregistrement après :

- Une fermeture de l'onglet.
- Une fermeture de la PWA.
- Un rechargement de la page.
- Une déconnexion suivie d'une nouvelle connexion.
- Une interruption temporaire de la connexion Internet.

À la réouverture, récupérer les enregistrements associés au compte connecté et synchroniser leurs statuts avec le serveur.

Ne pas utiliser uniquement les statuts conservés dans IndexedDB comme source de vérité pour les traitements serveur. Le backend Django reste la source de vérité dès que le fichier a été reçu.

### 5. Persistance et reprise des transferts interrompus

Conserver les fichiers audio non encore transmis dans IndexedDB avec leurs métadonnées.

Si la PWA est fermée ou suspendue pendant le transfert, ne pas prétendre que l'envoi continue en arrière-plan.

À la prochaine ouverture :

- Identifier les transferts interrompus.
- Afficher leur état.
- Vérifier auprès du serveur si le fichier a déjà été reçu.
- Éviter tout doublon.
- Proposer de reprendre ou de relancer l'envoi lorsque cela est possible.
- Mettre à jour la progression pendant la nouvelle tentative.

Utiliser un identifiant unique de soumission et, si nécessaire, un mécanisme d'idempotence côté serveur afin d'éviter qu'une même session audio soit enregistrée plusieurs fois.

Si une véritable reprise à partir du dernier octet transféré n'est pas prise en charge par le serveur, effectuer une nouvelle tentative complète de manière contrôlée, sans prétendre proposer une reprise partielle.

Respecter la limite actuelle de cinq enregistrements en attente.

### 6. Interface utilisateur

Créer une interface claire de suivi des enregistrements, cohérente avec le design actuel de Muhtasari+ : Poppins, couleurs existantes et présentation adaptée aux écrans mobiles.

Chaque enregistrement doit présenter :

- Son titre.
- Son professeur et son cours.
- Sa date.
- Son état actuel.
- Sa progression de transfert, lorsqu'il est en cours d'envoi.
- Son avancement dans le traitement serveur.
- Les éventuels messages d'erreur.
- Les actions disponibles selon son état.

Prévoir une présentation chronologique des étapes du traitement, sous forme de timeline ou de liste de progression.

Ne pas afficher une progression fictive. Si le backend ne fournit pas de pourcentage pour une opération, afficher simplement l'étape en cours et son statut.

Distinguer visuellement :
- Les transferts locaux en attente.
- Les transferts en cours.
- Les fichiers reçus par le serveur.
- Les traitements en cours.
- Les traitements terminés.
- Les traitements échoués.

### 7. Notifications et actualisation

Les notifications push peuvent informer l'utilisateur d'un changement important, mais elles ne doivent pas remplacer l'interface de suivi.

Exemples :
- Enregistrement reçu par le serveur.
- Transcription terminée.
- Résumé prêt pour validation.
- Traitement échoué.
- Résumé publié.

Lorsqu'une notification est reçue, actualiser les informations correspondantes dans l'interface.

En cas de PWA ouverte, actualiser également les statuts visibles sans obliger l'utilisateur à recharger manuellement la page.

### 8. Limites techniques à respecter

La PWA ne dispose pas des mêmes garanties qu'un service natif Android utilisant WorkManager ou qu'un mécanisme natif iOS de transfert en arrière-plan.

Ne pas promettre un transfert continu si le navigateur ferme ou suspend la PWA.

En revanche, garantir autant que possible :
- La conservation du brouillon.
- La détection d'un transfert interrompu.
- La reprise ou la relance à la prochaine ouverture.
- La récupération du statut serveur.
- La continuité du suivi du traitement après réception du fichier.

### 9. Sécurité, performance et non-régression

- Vérifier systématiquement que chaque enregistrement appartient à l'utilisateur authentifié.
- Ne jamais permettre de consulter les statuts d'un autre compte.
- Éviter les requêtes répétitives inutiles.
- Arrêter les actualisations périodiques lorsque le suivi n'est plus nécessaire.
- Nettoyer les ressources, abonnements et contrôleurs lors de la fermeture des écrans.
- Gérer les changements de compte sans afficher les anciens enregistrements.
- Conserver les mécanismes de validation et de traitement déjà existants.
- Ne pas dupliquer la logique métier déjà présente dans Django.
- Ne modifier ni les fonctionnalités ni le comportement Android et iOS.

### 10. Tests et compte rendu

Tester séparément :
- Un envoi réussi.
- Un envoi interrompu par une perte de connexion.
- Une fermeture de la PWA pendant le transfert.
- Une réouverture avec un transfert en attente.
- La réception confirmée par le serveur.
- Le suivi de la transcription et de la génération du résumé.
- Un échec de traitement et sa relance.
- Le changement de compte utilisateur.
- L'absence de doublons après plusieurs tentatives.

Présenter un compte rendu indiquant les fonctionnalités réellement implémentées, les tests exécutés, les éventuels blocages et les limites restantes.

Ne pas déclarer une fonctionnalité opérationnelle si elle n'a pas été testée.