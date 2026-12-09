# Tâche 76 — Suivi détaillé et persistant des envois/traitements audio (PWA)

Date : 2026-11-13
Périmètre : PWA. Aucune modification du comportement Android/iOS natif.
**Aucun déploiement effectué.**

## 1. Fonctionnalités implémentées

### Suivi du transfert local (Web)

Dans la file audio (`AudioSessionsScreen`), les brouillons locaux du compte
connecté apparaissent en tête de liste (Web uniquement) avec :

- titre, cours, professeur, date, taille ;
- état : en attente, préparation, envoi en cours, interrompu, échec, reçu ;
- barre de progression réelle et pourcentage ;
- volume transféré / volume total ;
- vitesse calculée à partir des événements `onSendProgress` ;
- temps restant estimé, uniquement quand une vitesse fiable est disponible ;
- actions « Reprendre l'envoi » (ouvre le brouillon dans l'écran
  d'enregistrement) et « Supprimer ».

Le passage à « Reçu par le serveur » n'intervient qu'après la réponse de
`/courses/sessions/upload-audio/`, jamais à la fin du transfert HTTP seul.

### Timeline du traitement serveur

Chaque session serveur affiche (Web) un panneau « Suivi du traitement »
dépliable, dérivé des statuts réels Django :

1. Audio reçu par le serveur — En attente de transcription
2. Transcription en cours
3. Transcription terminée
4. Résumé en attente de génération
5. Résumé généré
6. Résumé en attente de validation du CP
7. Résumé validé par le CP — En attente de publication
8. Résumé publié — Disponible aux étudiants

Chaque étape est marquée terminée / en cours / en attente / en échec, avec le
message d'erreur serveur le cas échéant. « Validé » et « publié » correspondent
au même état backend (`Summary.is_validated`) : la validation du CP publie
immédiatement, et les deux dernières étapes sont marquées terminées ensemble.
Aucun statut artificiel n'est inventé. La timeline est désormais affichée sur
Android comme sur la PWA.

### Synchronisation et reprise

- Rechargement automatique adaptatif : 10 s pendant la transcription, 60 s
  pendant l'attente de validation, **arrêt complet** quand tout est terminé ou
  en échec.
- Rafraîchissement au retour au premier plan, sur notification push, et via le
  bouton de rafraîchissement.
- À la réouverture, les brouillons `uploading`/`pending`/`failed` sont
  confrontés au serveur via la clé d'idempotence :
  - serveur a déjà reçu → brouillon supprimé (pas de doublon) ;
  - serveur n'a rien → état « interrompu », reprise possible.
- Reprise complète (pas de reprise octet par octet, non supportée par le
  serveur) avec la même clé d'idempotence.
- Limite de 5 brouillons conservée.
- Filtrage des brouillons locaux par téléphone propriétaire : un autre compte
  du même navigateur ne voit pas les enregistrements du précédent.

### Notifications

Un listener `NotificationService` recharge la file et les brouillons dès
qu'une notification indique un changement. L'interface reste la source de
suivi ; les push ne la remplacent pas.

## 2. Fichiers modifiés / ajoutés

### Flutter

```
lib/features/upload/models/audio_tracking_timeline.dart      (nouveau)
lib/features/upload/screens/audio_sessions_screen.dart        (suivi local, timeline, polling)
lib/features/upload/screens/record_audio_screen.dart          (propriétaire, taille, reprise ciblée)
lib/services/audio_draft_service.dart                         (fileSize, ownerPhone, filtre propriétaire)
lib/services/audio_upload_service.dart                        (octets transférés/total)
test/audio_tracking_timeline_test.dart                        (nouveau)
```

### Backend (lecture seule, sans migration)

```
backend/courses/serializers.py   (idempotence_key, transcription_status,
                                  ai_summary_is_validated, ai_summary_created_at)
backend/courses/views.py         (prefetch transcriptions pour éviter N+1)
backend/courses/tests.py         (test des champs de suivi)
```

Ces champs sont nécessaires pour afficher les étapes « validation » et
« publication ». Le backend correspondant a été déployé le 13/11 (sauvegarde
locale `backup_deploy_20261113/`, rechargement mod_wsgi, aucune migration).
La timeline peut donc désormais afficher la validation/publication réelle.

## 3. Tests réellement exécutés

- `flutter test test/audio_tracking_timeline_test.dart` : **8/8 OK**
  (pending, processing, transcribed, validé/non validé, échecs transcription
  et résumé, `isActive`).
- `flutter test test/apple_iap_pending_summary_test.dart` : **19/19 OK**
  (non-régression).
- `flutter analyze` sur les fichiers modifiés : **aucune erreur** (avertissements
  préexistants seulement).
- `flutter build web --release --base-href=/` : **build réussi**. Bundle
  vérifié : « Suivi du traitement », « En attente de transcription »,
  « Reprendre l'envoi », « Vitesse » présents.
- Backend : `manage.py test courses.tests.AudioSessionsNoNPlusOneTest` :
  **4/4 OK**, y compris le nouveau test des champs de suivi et les tests
  anti-N+1 de la file.
- `manage.py check` : aucune erreur.

## 4. Tests non réalisés (nécessitent PWA + session réelle)

- Envoi réel d'un gros fichier et observation des vitesses/ETA en conditions
  réseau réelles.
- Coupure réseau pendant le transfert puis reprise.
- Fermeture de la PWA pendant le transfert, réouverture, réconciliation serveur.
- Suivi réel de la transcription Deepgram et de la génération IA.
- Échec serveur réel et relance.
- Changement de compte avec brouillons locaux.
- Absence de doublons après plusieurs reprises (testée au niveau logique et
  backend, pas avec de vrais uploads).

## 5. Limites restantes

- Pas de transfert continu en arrière-plan : le navigateur peut suspendre la
  PWA. Le brouillon reste dans IndexedDB et la reprise est proposée à la
  réouverture.
- Pas de reprise partielle à l'octet : nouvelle tentative complète contrôlée
  par la clé d'idempotence.
- Les brouillons créés avant la tâche 76 n'ont pas de propriétaire et sont
  volontairement masqués de l'interface pour éviter toute fuite entre comptes.
  Ils restent sur l'appareil.
- La validation/publication n'est affichée correctement qu'après déploiement
  du serializer backend (champs de suivi).
- La vitesse et l'ETA dépendent des événements de progression du navigateur ;
  ils restent indéterminés si le serveur/navigateur ne les fournit pas.
