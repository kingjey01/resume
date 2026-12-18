import 'dart:convert';

import 'package:resume_plus_clean/models/summary.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/local_qcm_scoring.dart';

import 'local_db/local_db_io.dart'
    if (dart.library.html) 'local_db/local_db_web.dart' as local_db;

/// Stockage durable des contenus personnels (résumés, QCM, tentatives).
/// Les fichiers audio restent dans le stockage privé de l'application ;
/// seules leurs métadonnées sont conservées ici.
class PersonalContentStore {
  /// Les tests widget et certains environnements n'ont pas de plugin SQLite :
  /// le cache local doit alors rester silencieusement indisponible.
  static Future<T?> _safe<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (_) {
      return null;
    }
  }

  static String _clientId(String prefix, int serverId) => '$prefix-$serverId';

  static Future<bool> saveSummary(Map<String, dynamic> json) async {
    final id = (json['id'] as num?)?.toInt();
    if (id == null) return false;
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return false;
    if (json['author_user'] != null &&
        json['author_user'].toString() != owner) {
      return false; // résumé d'un autre compte : jamais stocké ici
    }
    final sessionId =
        json['session'] is num ? (json['session'] as num).toInt() : null;
    if (AccountScope.currentOwnerId != owner) return false;
    await _safe(() => local_db.upsertPersonalSummary({
          'client_id': _clientId('summary', id),
          'server_id': id,
          'session_server_id': sessionId,
          'course_client_id': json['course']?.toString(),
          'payload': jsonEncode(json),
          'created_at': (json['created_at'] ?? DateTime.now().toIso8601String())
              .toString(),
          'dirty': 0,
          'deleted': 0,
        }));
    // Confirmation fiable : relire la ligne réellement stockée avant de
    // permettre au serveur de supprimer ses données temporaires.
    final relu = await _safe(() => local_db.findPersonalSummary(id));
    return relu != null &&
        (relu['deleted'] as int? ?? 0) == 0 &&
        (relu['payload'] as String? ?? '').contains('"id"');
  }

  /// Un résumé personnel n'est visible que si la charge serveur désigne
  /// bien le compte actif (protection contre les anciennes copies locales
  /// héritées d'un autre compte avant le cloisonnement Web).
  static bool _resumeAppartientAuCompte(Map<String, dynamic> payload) {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return false;
    final auteur = payload['author_user'];
    if (auteur == null) return false;
    return auteur.toString() == owner;
  }

  static Future<List<Summary>> listSummaries() async {
    final rows = await _safe(() => local_db.listPersonalSummaries()) ?? [];
    final result = <Summary>[];
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is Map &&
            _resumeAppartientAuCompte(Map<String, dynamic>.from(payload))) {
          result.add(Summary.fromJson(Map<String, dynamic>.from(payload)));
        }
      } catch (_) {}
    }
    return result;
  }

  /// Vrai si la charge d'un résumé appartient au cours désigné par son id
  /// serveur ou, à défaut, par son nom (cours local lié tardivement).
  static bool resumeCorrespondAuCours(
      Map<String, dynamic> payload, int? courseId, String? courseTitle) {
    final brut = payload['course'];
    if (courseId != null) {
      if (brut is num && brut.toInt() == courseId) return true;
      if (brut?.toString() == courseId.toString()) return true;
    }
    final titre = (courseTitle ?? '').trim().toLowerCase();
    if (titre.isNotEmpty) {
      final nom =
          (payload['course_name'] ?? '').toString().trim().toLowerCase();
      if (nom.isNotEmpty && nom == titre) return true;
    }
    return false;
  }

  /// Résumés locaux du compte actif rattachés à un cours (par id ou nom).
  static Future<List<Summary>> listSummariesForCourse({
    int? courseId,
    String? courseTitle,
  }) async {
    final rows = await _safe(() => local_db.listPersonalSummaries()) ?? [];
    final result = <Summary>[];
    final vus = <int>{};
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is! Map) continue;
        final map = Map<String, dynamic>.from(payload);
        if (!_resumeAppartientAuCompte(map)) continue;
        if (!resumeCorrespondAuCours(map, courseId, courseTitle)) continue;
        final summary = Summary.fromJson(map);
        if (vus.add(summary.id)) result.add(summary);
      } catch (_) {}
    }
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  static Future<Summary?> findSummary(int serverId) async {
    final row = await _safe(() => local_db.findPersonalSummary(serverId));
    if (row == null) return null;
    try {
      final payload = jsonDecode(row['payload'] as String);
      if (payload is Map &&
          _resumeAppartientAuCompte(Map<String, dynamic>.from(payload))) {
        return Summary.fromJson(Map<String, dynamic>.from(payload));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> saveExercise(Map<String, dynamic> json) async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    final exercise = json['exercise'];
    final id = (json['id'] as num?)?.toInt() ??
        (exercise is Map ? (exercise['id'] as num?)?.toInt() : null);
    if (id == null) return;
    final summary = json['summary'];
    final summaryId = summary is num
        ? summary.toInt()
        : summary is Map
            ? (summary['id'] as num?)?.toInt()
            : (exercise is Map
                ? (exercise['summary_id'] as num?)?.toInt()
                : null);
    final existing = await _safe(() => local_db.findPersonalExercise(id));
    var payload = json;
    if (existing != null) {
      try {
        final ancien = jsonDecode(existing['payload'] as String);
        final anciennesQuestions =
            ancien is Map ? ancien['questions'] as List<dynamic>? : null;
        final nouvelles = json['questions'] as List<dynamic>?;
        final dejaCorrigees = anciennesQuestions != null &&
            anciennesQuestions.any((q) =>
                q is Map && (q['correct_answer'] ?? '').toString().isNotEmpty);
        if (dejaCorrigees &&
            (nouvelles == null ||
                !nouvelles.any((q) =>
                    q is Map &&
                    (q['correct_answer'] ?? '').toString().isNotEmpty))) {
          payload = Map<String, dynamic>.from(ancien as Map);
          payload['exercise'] = exercise ?? ancien['exercise'];
        }
      } catch (_) {}
    }
    if (AccountScope.currentOwnerId != owner) return;
    await _safe(() => local_db.upsertPersonalExercise({
          'client_id': _clientId('exercise', id),
          'server_id': id,
          'summary_server_id': summaryId,
          'payload': jsonEncode(payload),
          'created_at': (json['created_at'] ??
                  (exercise is Map ? exercise['created_at'] : null) ??
                  DateTime.now().toIso8601String())
              .toString(),
          'deleted': 0,
        }));
  }

  static Future<Map<String, dynamic>?> findExerciseForSummary(
      int summaryId, String? difficulty) async {
    final rows = await _safe(() => local_db.listPersonalExercises()) ?? [];
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is! Map) continue;
        final exercise = payload['exercise'];
        final sid = exercise is Map
            ? (exercise['summary_id'] as num?)?.toInt()
            : payload['summary_id'] as num?;
        final diff = exercise is Map
            ? exercise['difficulty']?.toString()
            : payload['difficulty']?.toString();
        if (sid == summaryId &&
            (difficulty == null || diff == difficulty) &&
            (payload['questions'] as List?)?.isNotEmpty == true) {
          return Map<String, dynamic>.from(payload);
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<Map<String, dynamic>> submitLocally({
    required int exerciseId,
    required Map<String, String> answers,
    int timeSpentSeconds = 0,
  }) async {
    final payload = await findExercise(exerciseId);
    if (payload == null) {
      throw StateError('QCM local introuvable.');
    }
    final attempt = evaluerQcmLocal(
      payload: payload,
      answers: answers,
      exerciseId: exerciseId,
      timeSpentSeconds: timeSpentSeconds,
    );
    await saveAttempt(attempt, exerciseServerId: exerciseId);
    return attempt;
  }

  static Future<Map<String, dynamic>?> findExercise(int serverId) async {
    final row = await _safe(() => local_db.findPersonalExercise(serverId));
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
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    final id =
        (json['id'] as num?)?.toInt() ?? (json['attempt_id'] as num?)?.toInt();
    if (id == null) return;
    if (AccountScope.currentOwnerId != owner) return;
    await _safe(() => local_db.upsertPersonalAttempt({
          'client_id': _clientId('attempt', id),
          'server_id': id,
          'exercise_server_id': exerciseServerId ??
              (json['exercise'] is num
                  ? (json['exercise'] as num).toInt()
                  : null),
          'payload': jsonEncode(json),
          'created_at':
              (json['completed_at'] ?? DateTime.now().toIso8601String())
                  .toString(),
          'deleted': 0,
        }));
  }

  static Future<List<Map<String, dynamic>>> listAttempts(
      {int? exerciseServerId}) async {
    final rows = await _safe(() => local_db.listPersonalAttempts(
            exerciseServerId: exerciseServerId)) ??
        [];
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is Map) result.add(Map<String, dynamic>.from(payload));
      } catch (_) {}
    }
    return result;
  }

  static Future<int?> summaryIdForExercise(int exerciseId) async {
    final payload = await findExercise(exerciseId);
    final exercise = payload?['exercise'];
    return exercise is Map
        ? (exercise['summary_id'] as num?)?.toInt()
        : (payload?['summary_id'] as num?)?.toInt();
  }

  static Future<int?> sessionIdForExercise(int exerciseId) async {
    final payload = await findExercise(exerciseId);
    final exercise = payload?['exercise'];
    if (exercise is Map && exercise['session_id'] is num) {
      return (exercise['session_id'] as num).toInt();
    }
    final summaryId = await summaryIdForExercise(exerciseId);
    return summaryId == null ? null : sessionIdForSummary(summaryId);
  }

  static Future<int?> sessionIdForSummary(int summaryId) async {
    final row = await _safe(() => local_db.findPersonalSummary(summaryId));
    return row == null ? null : (row['session_server_id'] as num?)?.toInt();
  }

  /// Vrai lorsque les trois niveaux du QCM sont téléchargés localement.
  static Future<bool> allDifficultiesDownloaded(int summaryId) async {
    final rows = await _safe(() => local_db.listPersonalExercises()) ?? [];
    final niveaux = <String>{};
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload'] as String);
        if (payload is! Map) continue;
        final exercise = payload['exercise'];
        final sid = exercise is Map
            ? (exercise['summary_id'] as num?)?.toInt()
            : (payload['summary_id'] as num?)?.toInt();
        if (sid != summaryId) continue;
        if ((payload['questions'] as List?)?.isEmpty != false) continue;
        final diff = exercise is Map
            ? exercise['difficulty']?.toString()
            : payload['difficulty']?.toString();
        if (diff != null) niveaux.add(diff);
      } catch (_) {}
    }
    return niveaux.containsAll({'easy', 'medium', 'hard'});
  }

  static Future<void> saveRef({
    required String type,
    required String nom,
    String? parentClientId,
  }) async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    final clientId =
        'ref-${DateTime.now().microsecondsSinceEpoch}-${nom.hashCode}';
    if (AccountScope.currentOwnerId != owner) return;
    await _safe(() => local_db.upsertPersonalRef({
          'client_id': clientId,
          'type': type,
          'nom': nom,
          'parent_client_id': parentClientId,
          'created_at': DateTime.now().toIso8601String(),
          'deleted': 0,
        }));
  }

  static Future<List<Map<String, dynamic>>> listRefs() async =>
      await _safe(() => local_db.listPersonalRefs()) ?? [];

  static Future<void> updateRef(String clientId, String nom) async {
    final refs = await listRefs();
    final existant = refs.where((r) => r['client_id'] == clientId).toList();
    if (existant.isEmpty) return;
    await _safe(() => local_db.upsertPersonalRef({
          ...existant.first,
          'nom': nom.trim(),
        }));
  }

  static Future<void> deleteRef(String clientId) async {
    await _safe(() => local_db.deletePersonalRef(clientId));
  }
}
