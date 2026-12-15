import 'dart:convert';

import 'package:resume_plus_clean/models/app_notification.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;

/// Copie locale SQLite des notifications du compte actif.
/// Le serveur reste la source de référence ; SQLite sert à l'affichage rapide
/// et hors ligne, avec synchronisation des notifications manquées et des états
/// lu/non lu. Cloisonnement assuré par la base par compte.
class NotificationStore {
  NotificationStore._();
  static final NotificationStore instance = NotificationStore._();
  final ApiService _api = ApiService();
  static const _syncKey = 'notifications_last_sync';
  static const _syncInterval = Duration(minutes: 2);

  /// Sans plugin SQLite (tests widget), le stockage local est indisponible
  /// sans faire échouer l'interface.
  static Future<T?> _safe<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _payload(Map<String, dynamic> row) {
    try {
      final p = jsonDecode(row['payload'] as String);
      return Map<String, dynamic>.from(p as Map);
    } catch (_) {
      return {};
    }
  }

  static UserNotification _decode(Map<String, dynamic> row) {
    final payload = _payload(row);
    payload['is_read'] = (row['is_read'] as int? ?? 0) == 1;
    payload['read_at'] = row['read_at'];
    if (payload['notification'] is! Map) {
      payload['notification'] = {
        'id': payload['id'] ?? row['server_id'],
        'title': payload['title'] ?? '',
        'body': payload['body'] ?? '',
        'notification_type': payload['notification_type'] ?? 'general',
        'created_at': payload['created_at'] ?? row['created_at'],
      };
    }
    return UserNotification.fromJson(payload);
  }

  static Future<void> _saveRaw(Map<String, dynamic> raw,
      {bool preserveRead = true}) async {
    final id = (raw['id'] as num?)?.toInt();
    if (id == null) return;
    final notif = raw['notification'] is Map
        ? Map<String, dynamic>.from(raw['notification'] as Map)
        : <String, dynamic>{};
    final existing = await _safe(() => local.findLocalNotification(id));
    final serverRead = raw['is_read'] == true;
    int isRead = serverRead ? 1 : 0;
    int pending = 0;
    String? readAt = raw['read_at']?.toString();
    if (existing != null && preserveRead) {
      if (existing['pending_read'] == 1 || existing['is_read'] == 1) {
        isRead = 1;
        pending = existing['pending_read'] as int? ?? 0;
        readAt = existing['read_at']?.toString() ?? readAt;
      }
    }
    await _safe(() => local.upsertLocalNotification({
          'server_id': id,
          'payload': jsonEncode(raw),
          'is_read': isRead,
          'pending_read': pending,
          'read_at': readAt,
          'created_at':
              (raw['created_at'] ?? DateTime.now().toUtc().toIso8601String())
                  .toString(),
          'deleted': 0,
        }));
  }

  static Future<void> saveFromApiList(List<dynamic> items) async {
    for (final item in items) {
      if (item is Map) {
        await _saveRaw(Map<String, dynamic>.from(item));
      }
    }
  }

  /// Enregistre une notification reçue par FCM sans GET supplémentaire.
  static Future<void> saveFromFcm(
    Map<String, dynamic> data, {
    String? title,
    String? body,
  }) async {
    final id = int.tryParse(data['user_notification_id']?.toString() ?? '');
    if (id == null) return;
    final existing = await _safe(() => local.findLocalNotification(id));
    if (existing != null) return; // déjà connue : pas de doublon
    final now = DateTime.now().toUtc().toIso8601String();
    await _saveRaw({
      'id': id,
      'is_read': false,
      'read_at': null,
      'created_at': now,
      'notification': {
        'id': id,
        'title': title ?? data['title']?.toString() ?? '',
        'body': body ?? data['body']?.toString() ?? '',
        'notification_type': data['notification_type']?.toString() ?? 'general',
        'summary_id': int.tryParse(data['summary_id']?.toString() ?? ''),
        'course_id': int.tryParse(data['course_id']?.toString() ?? ''),
        'session_id': int.tryParse(data['session_id']?.toString() ?? ''),
        'created_at': now,
      },
    }, preserveRead: false);
  }

  static Future<List<UserNotification>> list({
    String search = '',
    String type = '',
    bool unreadOnly = false,
  }) async {
    final rows = await _safe(() => local.listLocalNotifications()) ?? [];
    final q = search.trim().toLowerCase();
    final types = type
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final out = <UserNotification>[];
    for (final row in rows) {
      final n = _decode(row);
      if (unreadOnly && n.isRead) continue;
      if (types.isNotEmpty &&
          !types.contains(n.notification.notificationType)) {
        continue;
      }
      if (q.isNotEmpty &&
          !n.notification.title.toLowerCase().contains(q) &&
          !n.notification.body.toLowerCase().contains(q)) {
        continue;
      }
      out.add(n);
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  static Future<UserNotification?> find(int id) async {
    final row = await _safe(() => local.findLocalNotification(id));
    return row == null ? null : _decode(row);
  }

  static Future<int> unreadCount() async {
    final rows = await _safe(() => local.listLocalNotifications()) ?? [];
    return rows.where((r) => (r['is_read'] as int? ?? 0) == 0).length;
  }

  static Future<void> markRead(int id) async {
    await _safe(() => local.markLocalNotificationRead(
        id, DateTime.now().toUtc().toIso8601String()));
    final ok = await NotificationStore.instance._api.markNotificationRead(id);
    if (ok) await _safe(() => local.clearLocalNotificationPending(id));
  }

  static Future<void> markAllRead() async {
    await _safe(() => local.markAllLocalNotificationsRead(
        DateTime.now().toUtc().toIso8601String()));
    final ok = await NotificationStore.instance._api.markAllNotificationsRead();
    if (ok) await _safe(() => local.clearAllLocalNotificationsPending());
  }

  static Future<void> deleteLocal(int id) => local.deleteLocalNotification(id);

  /// Pousse les lectures en attente et récupère les notifications manquées.
  /// [force] ignore le délai anti-sollicitation (pull-to-refresh explicite).
  Future<void> syncFromServer({bool force = false}) async {
    if (AccountScope.currentOwnerId == null) return;
    try {
      if (!force) {
        final last = await local.getState(_syncKey);
        if (last != null) {
          final t = DateTime.tryParse(last);
          if (t != null &&
              DateTime.now().toUtc().difference(t.toUtc()) < _syncInterval) {
            return;
          }
        }
      }

      // 1) Lectures faites localement pendant une coupure → serveur.
      final rows = await local.listLocalNotifications();
      for (final row in rows) {
        if (row['pending_read'] == 1) {
          final id = row['server_id'] as int;
          if (await _api.markNotificationRead(id)) {
            await local.clearLocalNotificationPending(id);
          }
        }
      }

      // 2) Notifications manquées depuis le serveur (dédoublonnage par id).
      try {
        final first = await _api.getNotifications(page: 1, pageSize: 50);
        var page = NotificationsPage.fromJson(first);
        await saveFromApiList(first['results'] as List? ?? const []);
        if (force) {
          var current = 1;
          while (current < page.totalPages && current < 10) {
            current++;
            final next =
                await _api.getNotifications(page: current, pageSize: 50);
            await saveFromApiList(next['results'] as List? ?? const []);
          }
        }
        await local.setState(
            _syncKey, DateTime.now().toUtc().toIso8601String());
      } catch (_) {
        // Hors ligne : la copie locale reste la référence de consultation.
      }
    } catch (_) {
      // Stockage local indisponible (tests) : ne rien casser.
    }
  }
}
