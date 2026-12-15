# Notifications : stockage local par compte et synchronisation — rapport

Date : 2026-12-15

## Fonctionnement

- Le serveur reste la source de référence : `AppNotification` /
  `UserNotification`, FCM et endpoints inchangés.
- Chaque compte possède sa copie SQLite (base par `User.id` sur mobile, clés
  préfixées sur Web) : table `local_notifications` (IO v6) avec `server_id`
  unique, `payload`, `is_read`, `pending_read`, `read_at`, `created_at`,
  `deleted`.
- **FCM** : à la réception au premier plan, la notification est enregistrée
  localement (déduplication par `user_notification_id`) sans GET serveur, puis
  le badge est recalculé depuis SQLite. Au tap (ou lancement depuis une
  notification), une synchronisation forcée récupère les notifications
  manquées.
- **Affichage** : `NotificationsNotifier` lit SQLite immédiatement (recherche,
  filtres type/lu restent locaux) ; aucun GET pour afficher la liste. Le détail
  lit SQLite puis marque lu localement.
- **Synchronisation** : `NotificationStore.syncFromServer` pousse les lectures
  en attente vers le serveur, puis récupère les notifications manquées
  (page 1, 50 max ; toutes les pages jusqu'à 10 lors d'un pull-to-refresh
  forcé). Délai anti-sollicitation de 2 min pour le polling automatique.
- **Lu / non lu** : marquage local immédiat + `pending_read` ; si le serveur
  répond, le drapeau est levé ; hors ligne, la lecture est poussée à la
  synchro suivante. `markAllRead` idem.
- **Isolation** : le stockage étant par compte, le compte B ne voit jamais les
  notifications de A ; le compteur en mémoire est remis à zéro à chaque
  changement de compte.
- Suppressions : aucun endpoint de suppression n’existe côté serveur ; la
  suppression locale (`deleteLocal`) est prévue.

## Fichiers modifiés

```
lib/services/local_db/local_db_io.dart (v6 + méthodes notifications)
lib/services/local_db/local_db_web.dart / local_db_stub.dart
lib/services/notification_store.dart (nouveau)
lib/services/notification_service.dart
lib/services/fcm_service.dart
lib/services/api_service.dart (mark read renvoie bool)
lib/features/auth/providers/auth_provider.dart (reset badge)
lib/features/notifications/providers/notification_provider.dart
lib/features/notifications/screens/notifications_screen.dart
lib/features/notifications/screens/notification_detail_screen.dart
test/local_notifications_isolation_test.dart (nouveau)
```

## Tests

- Flutter : **177/177 OK**, dont 2 tests d’isolation locale A/B, absence de
  doublon et états lu/non lu.
- Backend : non modifié (266/266 lors de la dernière suite).
- Tests réels FCM Android/iOS/PWA et hors ligne : à dérouler sur appareils.

## Limite

- En arrière-plan application tuée, l’enregistrement local immédiat par le
  handler FCM n’est pas garanti (isolate sans compte actif) : la notification
  est récupérée à la réouverture via la synchronisation serveur (source de
  référence), sans doublon.
- La synchronisation de suppression serveur n’est pas applicable : aucun
  endpoint de suppression n’existe aujourd’hui.


## Déploiement

- PWA **1.1.63+113** publiée et vérifiée (`version.json`, accueil 200).
- Backend inchangé pour cette tâche.
