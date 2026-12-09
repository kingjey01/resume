### Exigence complémentaire — Continuité du transfert audio en arrière-plan et avertissements utilisateur

L'objectif est de rapprocher autant que possible le comportement de la PWA de celui des applications Android et iOS lors de l'envoi des enregistrements audio.

**1. Continuité du transfert**

- Le transfert doit pouvoir continuer lorsque l'utilisateur quitte l'écran d'enregistrement et navigue dans les autres pages de Muhtasari+.
- Étudier et exploiter les mécanismes disponibles dans les navigateurs mobiles pour maintenir le transfert actif lorsque la PWA passe en arrière-plan.
- Étudier la compatibilité avec les mécanismes de transfert en arrière-plan disponibles sur les navigateurs, notamment Background Fetch lorsque celui-ci est pris en charge.
- Ne pas interrompre volontairement le transfert lors d'un simple changement d'écran ou d'une navigation interne.
- Maintenir un suivi visible de l'envoi tant que la PWA reste active.
- Si le navigateur suspend ou interrompt le transfert, conserver le brouillon et proposer sa reprise à la prochaine ouverture.

Ne pas annoncer une garantie de transfert lorsque l'application est fermée ou que le système suspend son exécution. Implémenter le meilleur mécanisme réellement compatible avec les navigateurs ciblés.

**2. Avertissements visibles pendant le transfert**

Afficher un message clair avant et pendant l'envoi, sur le modèle des consignes déjà présentes dans Android et iOS.

Texte à afficher :

« Votre enregistrement est en cours d'envoi. Vous pouvez continuer à utiliser les autres fonctionnalités de l'application. Toutefois, pour éviter toute interruption du transfert, veuillez garder Muhtasari+ ouvert et ne pas fermer l'application ni l'onglet du navigateur avant la fin de l'envoi. Évitez également de verrouiller votre téléphone pendant le transfert. »

Afficher ce message :
- Avant le démarrage de l'envoi, après validation de l'enregistrement.
- Pendant toute la durée du transfert.
- Dans l'écran ou la liste de suivi des enregistrements en cours.

**3. Distinction entre transfert et traitement serveur**

Lorsque le serveur confirme la réception complète du fichier, afficher clairement :

« Votre enregistrement a été envoyé avec succès. Vous pouvez maintenant quitter l'application. Le traitement se poursuit sur nos serveurs. »

À partir de cette confirmation, l'utilisateur n'a plus besoin de garder la PWA ouverte pour la transcription et la génération du résumé, sous réserve du fonctionnement normal du backend.

**4. Suivi et protection**

- Afficher la progression réelle du transfert.
- Ne pas afficher une confirmation de réussite avant la réception effective par le serveur.
- En cas d'interruption, afficher un avertissement et conserver le brouillon.
- Éviter les doubles soumissions avec la clé d'idempotence existante.
- Ne pas supprimer le fichier local avant confirmation de réception serveur et application des règles de conservation prévues.

**5. Compatibilité et tests**

Tester sur Safari iOS et Chrome Android, notamment :
- Navigation vers une autre page de la PWA pendant l'envoi.
- Passage en arrière-plan.
- Verrouillage de l'écran.
- Retour dans la PWA.
- Fermeture de l'onglet ou de l'application.

Documenter précisément les comportements réellement obtenus selon le navigateur et le système.

Ne pas modifier les transferts natifs Android et iOS. Cette amélioration concerne exclusivement la PWA.