import 'dart:convert';

import 'package:resume_plus_clean/models/summary.dart';

import 'local_db/local_db_io.dart'
    if (dart.library.html) 'local_db/local_db_web.dart' as local_db;

/// Stockage durable des contenus personnels (résumés, QCM, tentatives).
/// Les fichiers audio restent dans le stockage privé de l'application ;
/// seules leurs métadonnées sont conservées ici.
class PersonalContentStore {
  static String _clientId(String prefix, int serverId) => '$prefix-$serverId';

  static Future<void> saveSummary(Map<String, dynamic> json) async {
    final id = (json['id'] as num?)?.toInt();
    if (id == null) return;
    final sessionId =
        json['session'] is num ? (json['session'] as num).toInt() : null;
    await local_db.upsertPersonalSummary({
      'client_id': _clientId('summary', id),
      'server_id': id,
      'session_server_id': sessionId,
      'course_client_id': json['course']?.toString(),
      'payload': jsonEncode(json),
      'created_at':
          (json['created_at'] ?? DateTime.now().toIso8601String()).toString(),
      'dirty': 0,
      'deleted': 0,
    });
  }

  static Future<List<Summary>> listSummaries() async {
    final rows = await local_db.listPersonalSummaries();
    final result = <Summary>[];
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is Map) {
          result.add(Summary.fromJson(Map<String, dynamic>.from(payload)));
        }
      } catch (_) {}
    }
    return result;
  }

  static Future<Summary?> findSummary(int serverId) async {
    final row = await local_db.findPersonalSummary(serverId);
    if (row == null) return null;
    try {
      final payload = jsonDecode(row['payload'] as String);
      if (payload is Map) {
        return Summary.fromJson(Map<String, dynamic>.from(payload));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> saveExercise(Map<String, dynamic> json) async {
    final id = (json['id'] as num?)?.toInt();
    if (id == null) return;
    final summary = json['summary'];
    final summaryId = summary is num
        ? summary.toInt()
        : summary is Map
            ? (summary['id'] as num?)?.toInt()
            : null;
    await local_db.upsertPersonalExercise({
      'client_id': _clientId('exercise', id),
      'server_id': id,
      'summary_server_id': summaryId,
      'payload': jsonEncode(json),
      'created_at':
          (json['created_at'] ?? DateTime.now().toIso8601String()).toString(),
      'deleted': 0,
    });
  }

  static Future<Map<String, dynamic>?> findExercise(int serverId) async {
    final row = await local_db.findPersonalExercise(serverId);
    if (row == null) return null;
    try {
      final payload = jsonDecode(row['payload'] as String);
      return payload is Map ? Map<String, dynamic>.from(payload) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAttempt(Map<String, dynamic> json,
      {int? exerciseServerId}) async {
    final id = (json['id'] as num?)?.toInt();
    if (id == null) return;
    await local_db.upsertPersonalAttempt({
      'client_id': _clientId('attempt', id),
      'server_id': id,
      'exercise_server_id': exerciseServerId ??
          (json['exercise'] is num ? (json['exercise'] as num).toInt() : null),
      'payload': jsonEncode(json),
      'created_at':
          (json['completed_at'] ?? DateTime.now().toIso8601String()).toString(),
      'deleted': 0,
    });
  }

  static Future<List<Map<String, dynamic>>> listAttempts(
      {int? exerciseServerId}) async {
    final rows =
        await local_db.listPersonalAttempts(exerciseServerId: exerciseServerId);
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is Map) result.add(Map<String, dynamic>.from(payload));
      } catch (_) {}
    }
    return result;
  }

  static Future<void> saveRef({
    required String type,
    required String nom,
    String? parentClientId,
  }) async {
    final clientId =
        'ref-${DateTime.now().microsecondsSinceEpoch}-${nom.hashCode}';
    await local_db.upsertPersonalRef({
      'client_id': clientId,
      'type': type,
      'nom': nom,
      'parent_client_id': parentClientId,
      'created_at': DateTime.now().toIso8601String(),
      'deleted': 0,
    });
  }

  static Future<List<Map<String, dynamic>>> listRefs() =>
      local_db.listPersonalRefs();
}
