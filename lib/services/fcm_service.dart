import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/notification_service.dart';
import 'package:resume_plus_clean/services/notification_store.dart';
import 'package:resume_plus_clean/services/snackbar_service.dart';
// Configuration Firebase Web (lue depuis web/firebase-config.js).
import 'fcm_web_settings_stub.dart'
    if (dart.library.js_interop) 'fcm_web_settings_web.dart';
// Accès direct à l'API Notification (prompt dans le geste utilisateur).
import 'fcm_web_permission_stub.dart'
    if (dart.library.js_interop) 'fcm_web_permission_web.dart';

// ─── Background handler (top-level, hors classe) ─────────────────────────────
// Appelé dans un isolate séparé quand app est en background ou terminée.
// Firebase affiche automatiquement la notification (champ `notification` présent).
// Ce handler traite uniquement les données supplémentaires.
@pragma('vm:entry-point')
Future<void> _firebaseBackgroundHandler(RemoteMessage message) async {
  // Firebase SDK affiche automatiquement la notification en background/killed.
  // Pas besoin de montrer une notification locale ici.
  debugPrint('📨 [FCM BG] Message reçu en background: ${message.messageId}');
}

// ─── FcmService ───────────────────────────────────────────────────────────────

class FcmService {
  static final FcmService _instance = FcmService._internal();
  factory FcmService() => _instance;
  FcmService._internal();

  // Accès paresseux : sur Web, `FirebaseMessaging.instance` exige que Firebase
  // soit déjà initialisé. Le service Web initialise Firebase avant le premier
  // usage du jeton.
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;
  final ApiService _api = ApiService();

  String? _currentToken;
  String? _webVapidKey;
  bool _webInitialized = false;
  bool _mobileInitialized = false;

  // Canal de notifications locales pour foreground
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'resume_plus_notifications',
    'Muhtasari+ Notifications',
    description: 'Notifications pour les nouveaux résumés et exercices',
    importance: Importance.high,
    enableVibration: true,
    playSound: true,
  );

  // Création paresseuse : ce greffon n'a pas d'implémentation Web et son
  // constructeur peut lever dans le navigateur. Il n'est utilisé que par le
  // chemin mobile.
  FlutterLocalNotificationsPlugin? _localNotificationsInstance;
  FlutterLocalNotificationsPlugin get _localNotifications =>
      _localNotificationsInstance ??= FlutterLocalNotificationsPlugin();

  // ─── Init ─────────────────────────────────────────────────────────────────

  /// Initialisation PRE-AUTH : permissions, channels, handlers
  /// NE récupère PAS le token et NE l'envoie PAS au backend
  /// (l'utilisateur n'est pas encore authentifié)
  Future<void> initialize() async {
    // ── Web / PWA ─────────────────────────────────────────────────────────
    // Le Web n'a ni handler de fond Flutter ni notifications locales : le
    // service worker `firebase-messaging-sw.js` affiche les notifications en
    // arrière-plan. On initialise Firebase avec la configuration Web lue dans
    // `web/firebase-config.js`, puis on enregistre le jeton.
    if (kIsWeb) {
      if (_webInitialized) return;
      await _initializeWeb();
      _webInitialized = true;
      return;
    }

    // Sur mobile, `initialize()` est aussi rappelé au démarrage et après
    // login. Sans ce garde, chaque appel ajoutait un nouvel abonnement
    // `onMessage`/`onTokenRefresh` : notifications locales en double et
    // enregistrements de jeton concurrents.
    if (_mobileInitialized) return;

    // 1. Enregistrer le handler background
    FirebaseMessaging.onBackgroundMessage(_firebaseBackgroundHandler);

    // 2. Demander les permissions
    await _requestPermissions();

    // 2 bis. TOKEN APNs (iOS) — tâche 55.
    //
    // Firebase ne peut pas fabriquer de jeton FCM tant qu'iOS ne lui a pas remis
    // le jeton APNs. S'il est absent, tout envoi push échoue SILENCIEUSEMENT
    // (le serveur croit avoir envoyé). On le signale donc au diagnostic, sans
    // imprimer le jeton entier — quelques caractères suffisent à savoir s'il
    // est là.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final apnsToken = await _messaging.getAPNSToken();
        debugPrint(apnsToken == null
            ? '⚠️ [FCM] Token APNs ABSENT : Firebase ne pourra pas remettre de jeton'
            : '📱 [FCM] Token APNs reçu : …${apnsToken.substring(apnsToken.length - 8)}');
      } catch (e) {
        debugPrint('⚠️ [FCM] Token APNs indisponible : $e');
      }
    }

    // 3. Configurer les notifications locales (foreground Android)
    await _setupLocalNotifications();

    // 4. Configurer iOS foreground display
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    // 5. Écouter les refreshes de token (pour mise à jour automatique)
    //    Note: l'envoi au backend ne se fera que si l'utilisateur est connecté
    _messaging.onTokenRefresh.listen((newToken) async {
      debugPrint('🔄 [FCM] Token rafraîchi automatiquement');
      _currentToken = newToken;
      // Tenter d'enregistrer (échouera silencieusement si non authentifié)
      await _api.registerFcmToken(newToken, deviceType: _deviceType());
    });

    // 6. Handlers de messages
    _setupMessageHandlers();
    _mobileInitialized = true;

    debugPrint('✅ [FCM] Service initialisé (pré-auth)');
  }

  Future<void> _initializeWeb() async {
    final settings = FirebaseWebSettings.read();
    if (!settings.configured) {
      debugPrint(
          'ℹ️ [FCM Web] Configuration absente (web/firebase-config.js) — push désactivé.');
      return;
    }

    _webVapidKey = settings.vapidKey;

    // Tâche 74 — ne JAMAIS interroger Firebase.apps avant initializeApp :
    // sur Safari iOS, le global `firebase_core` n'est pas encore chargé et le
    // getter `Firebase.apps` lève « Null check operator used on a null value ».
    // `initializeApp` déclenche le chargement du SDK ; un second appel avec
    // les mêmes options renvoie l'app existante, un conflit réel est signalé
    // par `duplicate-app`.
    try {
      await Firebase.initializeApp(options: settings.options);
    } on FirebaseException catch (e) {
      if (e.code != 'duplicate-app') rethrow;
    }

    // La permission est demandée au moment de l'enregistrement du jeton
    // (après connexion), pas au démarrage : le navigateur associe plus
    // facilement la demande à l'action de l'utilisateur, et l'utilisateur
    // comprend pourquoi on la lui demande.

    // Message reçu application ouverte : rafraîchir le badge / la liste.
    FirebaseMessaging.onMessage.listen((message) async {
      final title =
          message.notification?.title ?? message.data['title']?.toString();
      final body =
          message.notification?.body ?? message.data['body']?.toString();
      // Copie locale immédiate (sans GET) puis badge depuis SQLite.
      await NotificationStore.saveFromFcm(
        Map<String, dynamic>.from(message.data),
        title: title,
        body: body,
      );
      NotificationService()
          .setUnreadCount(await NotificationStore.unreadCount());

      // Tâche 74 — affichage au premier plan. En arrière-plan, c'est
      // firebase-messaging-sw.js qui affiche la notification système.
      if (title != null && title.isNotEmpty) {
        SnackbarService.show(
          body != null && body.isNotEmpty ? '$title\n$body' : title,
          duration: const Duration(seconds: 5),
        );
      }
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) async {
      debugPrint('🖱️ [FCM Web] Notification ouverte: ${message.data}');
      await NotificationStore.instance.syncFromServer(force: true);
      NotificationService()
          .setUnreadCount(await NotificationStore.unreadCount());
    });

    _messaging.onTokenRefresh.listen((newToken) async {
      _currentToken = newToken;
      try {
        await _api.registerFcmToken(newToken, deviceType: 'web');
      } catch (e) {
        debugPrint('⚠️ [FCM Web] Rafraîchissement token non enregistré: $e');
      }
    });

    debugPrint('✅ [FCM Web] Push initialisé.');
  }

  /// Récupère le jeton, avec la clé VAPID sur Web.
  Future<String?> _getToken() async {
    if (kIsWeb) {
      final vapidKey = _webVapidKey;
      if (vapidKey == null) return null;
      try {
        return await _messaging.getToken(vapidKey: vapidKey);
      } catch (e) {
        // Au tout premier appel, le service worker Firebase peut ne pas être
        // encore activé (« no active service worker »). Le plugin réessaie
        // immédiatement ; on ajoute un second essai différé pour laisser
        // l'activation se terminer.
        debugPrint(
          '⚠️ [FCM Web] getToken échoué, nouvel essai après activation: $e',
        );
        await Future<void>.delayed(const Duration(seconds: 2));
        return await _messaging.getToken(vapidKey: vapidKey);
      }
    }
    return _messaging.getToken();
  }

  /// À APPELER APRÈS LE LOGIN.
  ///
  /// - Mobile : comportement inchangé (la permission a été demandée à
  ///   l'initialisation) ;
  /// - Web : n'affiche JAMAIS de demande de permission. Le jeton n'est
  ///   récupéré que si l'utilisateur a déjà accordé les notifications.
  ///   Pour déclencher la demande, utiliser
  ///   [requestWebPushPermissionAndRegister] depuis une action utilisateur.
  Future<bool> registerCurrentUserToken(
      {bool requestWebPermission = false}) async {
    try {
      if (kIsWeb) {
        await initialize();
        if (_webVapidKey == null) {
          debugPrint('ℹ️ [FCM Web] Configuration absente — jeton non demandé.');
          return false;
        }
        var autorise = await _permissionWebAccordee();
        if (!autorise && requestWebPermission) {
          autorise = await _requestPermissions();
        }
        if (!autorise) {
          debugPrint('⚠️ [FCM Web] Permission notifications non accordée.');
          return false;
        }
      }
      return await _enregistrerToken(_deviceType());
    } catch (e) {
      debugPrint('❌ [FCM] Erreur registerCurrentUserToken: $e');
      return false;
    }
  }

  /// Web : enregistre le jeton uniquement si la permission est DÉJÀ accordée.
  ///
  /// Utilisable au démarrage et après l'auto-login : ne déclenche aucun
  /// prompt, donc aucun blocage lié à l'absence de geste utilisateur.
  Future<bool> registerWebTokenIfAlreadyGranted() async {
    if (!kIsWeb) return false;
    try {
      await initialize();
      if (_webVapidKey == null) return false;
      if (!await _permissionWebAccordee()) return false;
      return await _enregistrerToken('web');
    } catch (e) {
      debugPrint('⚠️ [FCM Web] Enregistrement silencieux impossible: $e');
      return false;
    }
  }

  /// Web : demande la permission puis enregistre le jeton.
  ///
  /// À appeler depuis un tap (bouton « Activer les notifications »). Le prompt
  /// navigateur est déclenché DIRECTEMENT, avant tout await réseau, pour que
  /// Safari iOS conserve le geste utilisateur.
  Future<bool> requestWebPushPermissionAndRegister() async {
    if (!kIsWeb) return false;
    try {
      final permission = await requestWebNotificationPermission();
      debugPrint('🔔 [FCM Web] Permission navigateur: $permission');

      if (permission == 'unsupported') {
        debugPrint(
          '⚠️ [FCM Web] API Notification indisponible (PWA non installée ?).',
        );
        return false;
      }
      if (permission != 'granted') {
        debugPrint('⚠️ [FCM Web] Permission non accordée: $permission');
        return false;
      }

      await initialize();
      if (_webVapidKey == null) {
        debugPrint('⚠️ [FCM Web] Configuration Firebase absente.');
        return false;
      }
      return await _enregistrerToken('web');
    } catch (e) {
      debugPrint('❌ [FCM Web] Activation impossible: $e');
      return false;
    }
  }

  /// État de la permission de notifications sur Web (null hors Web).
  Future<AuthorizationStatus?> webNotificationStatus() async {
    if (!kIsWeb) return null;
    switch (webNotificationPermission()) {
      case 'granted':
        return AuthorizationStatus.authorized;
      case 'denied':
        return AuthorizationStatus.denied;
      case 'default':
        return AuthorizationStatus.notDetermined;
      default:
        return null;
    }
  }

  /// Vrai si l'API Notification existe dans ce navigateur/PWA.
  bool get isWebNotificationSupported =>
      kIsWeb && isWebNotificationApiAvailable;

  /// Vrai si le push Web est réellement configuré (Firebase + VAPID).
  bool get isWebPushConfigured => kIsWeb && _webVapidKey != null;

  /// Statut réel de l'autorisation de notifications :
  /// granted | denied | notDetermined | unsupported.
  Future<String> notificationPermissionStatus() async {
    if (kIsWeb) {
      final p = webNotificationPermission();
      if (p == 'granted' || p == 'denied') return p;
      if (p == 'default') return 'notDetermined';
      return 'unsupported';
    }
    try {
      await initialize();
      final s = await _messaging.getNotificationSettings();
      switch (s.authorizationStatus) {
        case AuthorizationStatus.authorized:
        case AuthorizationStatus.provisional:
          return 'granted';
        case AuthorizationStatus.denied:
          return 'denied';
        case AuthorizationStatus.notDetermined:
          return 'notDetermined';
      }
    } catch (_) {}
    return 'unsupported';
  }

  /// Demande l'autorisation (sur geste utilisateur) puis enregistre le jeton.
  Future<String> requestNotificationPermission() async {
    if (kIsWeb) {
      final r = await requestWebNotificationPermission();
      if (r == 'granted') {
        try {
          await registerWebTokenIfAlreadyGranted();
        } catch (_) {}
      }
      return r == 'default' ? 'notDetermined' : r;
    }
    try {
      await initialize();
      final s = await _messaging.requestPermission(
          alert: true, badge: true, sound: true);
      final ok = s.authorizationStatus == AuthorizationStatus.authorized ||
          s.authorizationStatus == AuthorizationStatus.provisional;
      if (ok) {
        try {
          await registerCurrentUserToken();
        } catch (_) {}
        return 'granted';
      }
      if (s.authorizationStatus == AuthorizationStatus.denied) return 'denied';
      return 'notDetermined';
    } catch (_) {
      return 'unsupported';
    }
  }

  bool _permissionWebAccordee() => webNotificationPermission() == 'granted';

  Future<bool> _enregistrerToken(String deviceType) async {
    final token = await _getToken();
    if (token == null) {
      debugPrint('⚠️ [FCM] Aucun token disponible (permissions refusées?)');
      return false;
    }

    _currentToken = token;
    debugPrint(
        '📱 [FCM] Token récupéré: ...${token.substring(token.length - 10)}');

    // Toujours envoyer au backend après login (FORCE)
    // — pas de check token != _currentToken pour gérer le changement d'user
    final success = await _api.registerFcmToken(token, deviceType: deviceType);
    if (success) {
      debugPrint('✅ [FCM] Token enregistré pour le user actuel');
    } else {
      debugPrint('❌ [FCM] Échec enregistrement token');
    }
    return success;
  }

  // ─── Permissions ─────────────────────────────────────────────────────────

  Future<bool> _requestPermissions() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
      announcement: false,
      carPlay: false,
      criticalAlert: false,
    );

    final granted =
        settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;

    debugPrint(granted
        ? '✅ [FCM] Permissions accordées'
        : '⚠️ [FCM] Permissions refusées: ${settings.authorizationStatus}');

    return granted;
  }

  // ─── Token ───────────────────────────────────────────────────────────────

  /// @deprecated Utiliser `registerCurrentUserToken()` à la place
  /// Conservé pour compatibilité — force toujours l'envoi au backend
  Future<String?> refreshToken() async {
    try {
      final token = await _getToken();
      if (token != null) {
        _currentToken = token;
        // FORCE l'envoi (pas de check d'égalité avec _currentToken)
        await _api.registerFcmToken(token, deviceType: _deviceType());
        debugPrint(
            '📱 [FCM] Token enregistré (force): ...${token.substring(token.length - 10)}');
      }
      return token;
    } catch (e) {
      debugPrint('❌ [FCM] Erreur refreshToken: $e');
      return null;
    }
  }

  /// À APPELER AVANT LE LOGOUT (pendant que le JWT est encore valide)
  Future<void> deleteToken() async {
    if (kIsWeb && _webVapidKey == null) return;
    try {
      // 1. D'abord récupérer le token actuel s'il n'est pas en cache
      final token = _currentToken ?? await _getToken();

      // 2. Désactiver côté backend (pendant que le JWT est encore valide)
      if (token != null) {
        debugPrint(
            '🗑️ [FCM] Désactivation token côté backend: ...${token.substring(token.length - 10)}');
        await _api.unregisterFcmToken(token);
      }

      // 3. Supprimer côté Firebase (force la régénération au prochain getToken)
      await _messaging.deleteToken();
      _currentToken = null;
      debugPrint('🗑️ [FCM] Token supprimé localement');
    } catch (e) {
      debugPrint('❌ [FCM] Erreur deleteToken: $e');
    }
  }

  String? get currentToken => _currentToken;

  // ─── Local notifications (foreground Android) ────────────────────────────

  Future<void> _setupLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _localNotifications.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: _onLocalNotificationTap,
    );

    // Créer le canal Android
    final androidPlugin =
        _localNotifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(_channel);
  }

  void _onLocalNotificationTap(NotificationResponse response) {
    debugPrint('🔔 [FCM] Notification locale tapée: ${response.payload}');
    _handleNotificationPayload(response.payload);
  }

  Future<void> _showLocalNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    // Nombre de non lues envoyé par le backend (data['badge_count']) :
    // affiché sur la notification Android 8+ (setNumber) → le lanceur peut
    // l'utiliser pour le badge d'icône, même quand ShortcutBadger n'est pas
    // supporté (stock Android, certains lanceurs).
    final badgeCount = int.tryParse(message.data['badge_count'] ?? '') ?? 0;

    await _localNotifications.show(
      message.hashCode,
      notification.title,
      notification.body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          color: const Color(0xFF1E3A5F), // Brand color
          largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
          playSound: true,
          enableVibration: true,
          number:
              badgeCount, // Compteur de non lues sur la notification (Android 8+)
          styleInformation: BigTextStyleInformation(
            notification.body ?? '',
            htmlFormatBigText: false,
            contentTitle: notification.title,
          ),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: _buildPayload(message.data),
    );
  }

  // ─── Message Handlers ─────────────────────────────────────────────────────

  void _setupMessageHandlers() {
    // Foreground : afficher notification locale + mettre à jour badge
    FirebaseMessaging.onMessage.listen((message) async {
      debugPrint('📩 [FCM FG] Message reçu: ${message.notification?.title}');
      await NotificationStore.saveFromFcm(
        Map<String, dynamic>.from(message.data),
        title: message.notification?.title ?? message.data['title']?.toString(),
        body: message.notification?.body ?? message.data['body']?.toString(),
      );
      await _showLocalNotification(message);
      // Mettre à jour le badge immédiatement avec le compteur envoyé par le backend
      final badgeCount = int.tryParse(message.data['badge_count'] ?? '');
      if (badgeCount != null) {
        NotificationService().setUnreadCount(badgeCount);
      } else {
        // Fallback : rafraîchir le compteur non lues via polling
        NotificationService().refresh();
      }
    });

    // App en arrière-plan → tap sur notification
    FirebaseMessaging.onMessageOpenedApp.listen((message) async {
      debugPrint('🖱️ [FCM BG→FG] Tap sur notification: ${message.data}');
      await NotificationStore.instance.syncFromServer(force: true);
      NotificationService()
          .setUnreadCount(await NotificationStore.unreadCount());
      _handleNotificationPayload(_buildPayload(message.data));
    });

    // App terminée → tap sur notification
    _messaging.getInitialMessage().then((message) async {
      await NotificationService().refresh();
      if (message != null) {
        debugPrint(
            '🚀 [FCM TERMINATED] App ouverte via notification: ${message.data}');
        NotificationService().refresh();
        _handleNotificationPayload(_buildPayload(message.data));
      }
    });
  }

  // ─── Navigation depuis notification ──────────────────────────────────────

  void _handleNotificationPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    // Le payload est formaté : "summary_id:123" ou "course_id:456"
    // La navigation est gérée par le NavigationService ou les routes
    debugPrint('🔀 [FCM] Navigation payload: $payload');
    // TODO: intégrer avec le router de l'app si go_router est utilisé
  }

  String _buildPayload(Map<String, dynamic> data) {
    if (data['summary_id'] != null && data['summary_id'] != '') {
      return 'summary_id:${data['summary_id']}';
    }
    if (data['course_id'] != null && data['course_id'] != '') {
      return 'course_id:${data['course_id']}';
    }
    if (data['user_notification_id'] != null) {
      return 'notification_id:${data['user_notification_id']}';
    }
    return '';
  }

  // ─── Utils ────────────────────────────────────────────────────────────────

  String _deviceType() {
    if (kIsWeb) return 'web';
    if (Platform.isIOS) return 'ios';
    return 'android';
  }
}
