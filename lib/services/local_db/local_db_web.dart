import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Repli Web (PWA) : IndexedDB/localStorage via SharedPreferences.
/// L'interface est identique au stockage SQLite mobile, pour que la
/// synchronisation et la détection de doublons restent hors ligne.
String? _ownerId;

Future<void> setOwnerId(String? ownerId) async {
  final nouveau = (ownerId == null || ownerId.isEmpty) ? null : ownerId;
  if (_ownerId == nouveau) return;
  _ownerId = nouveau;
  if (nouveau == null) return;
  // Reprend une seule fois les anciennes clés non cloisonnées.
  final prefs = await SharedPreferences.getInstance();
  // Les anciennes clés non cloisonnées ne doivent être reprises qu'UNE fois
  // globalement, par le premier compte : sinon chaque nouveau compte hérite
  // des cours du précédent (et envoie leur client_id sous une autre identité).
  if (prefs.getBool('muhtasari_legacy_claimed_global') == true) return;
  for (final cle in const [
    'muhtasari_local_courses',
    'muhtasari_sync_queue',
    'muhtasari_e2ee_contents',
    'muhtasari_e2ee_conflicts',
    'muhtasari_personal_summaries',
    'muhtasari_personal_exercises',
    'muhtasari_personal_attempts',
    'muhtasari_personal_refs',
  ]) {
    final ancien = prefs.getString(cle);
    if (ancien != null && !prefs.containsKey(_prefixer(cle))) {
      await prefs.setString(_prefixer(cle), ancien);
    }
  }
  await prefs.setBool('muhtasari_legacy_claimed_global', true);
}

String _prefixer(String cle) =>
    _ownerId == null ? cle : 'muhtasari_u_${_ownerId}_$cle';

const _coursesKey = 'muhtasari_local_courses';
const _queueKey = 'muhtasari_sync_queue';
const _statePrefix = 'muhtasari_sync_state:';

Future<List<dynamic>> _lireListe(String cle) async {
  final prefs = await SharedPreferences.getInstance();
  final brut = prefs.getString(_prefixer(cle));
  if (brut == null || brut.isEmpty) return [];
  final decode = jsonDecode(brut);
  return decode is List ? decode : [];
}

Future<void> _ecrireListe(String cle, List<dynamic> valeurs) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_prefixer(cle), jsonEncode(valeurs));
}

Future<List<Map<String, dynamic>>> listCourses() async {
  final valeurs = await _lireListe(_coursesKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((c) => c['deleted'] != 1)
      .toList();
}

Future<void> upsertCourse(Map<String, dynamic> cours) async {
  final valeurs = await _lireListe(_coursesKey);
  final clientId = cours['client_id'];
  final index = valeurs.indexWhere((c) => c['client_id'] == clientId);
  if (index >= 0) {
    valeurs[index] = cours;
  } else {
    cours['local_id'] = DateTime.now().microsecondsSinceEpoch;
    valeurs.add(cours);
  }
  await _ecrireListe(_coursesKey, valeurs);
}

Future<void> deleteLocalCourse(String clientId) async {
  final valeurs = await _lireListe(_coursesKey);
  for (final c in valeurs) {
    if (c is Map && c['client_id'] == clientId) {
      c['deleted'] = 1;
      c['dirty'] = 1;
    }
  }
  await _ecrireListe(_coursesKey, valeurs);
}

Future<void> enqueue(Map<String, dynamic> operation) async {
  final valeurs = await _lireListe(_queueKey);
  final existe = valeurs.any(
      (o) => o is Map && o['idempotence_key'] == operation['idempotence_key']);
  if (!existe) {
    operation['id'] = DateTime.now().microsecondsSinceEpoch;
    valeurs.add(operation);
    await _ecrireListe(_queueKey, valeurs);
  }
}

Future<List<Map<String, dynamic>>> pendingOperations() async {
  final valeurs = await _lireListe(_queueKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
}

Future<void> removeOperation(int id) async {
  final valeurs = await _lireListe(_queueKey);
  valeurs.removeWhere((o) => o is Map && o['id'] == id);
  await _ecrireListe(_queueKey, valeurs);
}

Future<void> incrementAttempts(int id) async {
  final valeurs = await _lireListe(_queueKey);
  for (final o in valeurs) {
    if (o is Map && o['id'] == id) {
      o['attempts'] = ((o['attempts'] as num?)?.toInt() ?? 0) + 1;
    }
  }
  await _ecrireListe(_queueKey, valeurs);
}

Future<void> setState(String cle, String valeur) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_prefixer('$_statePrefix$cle'), valeur);
}

Future<String?> getState(String cle) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_prefixer('$_statePrefix$cle'));
}

Future<void> deleteCourseByServerId(int serverId) async {
  final valeurs = await _lireListe(_coursesKey);
  for (final c in valeurs) {
    if (c is Map && c['server_id'] == serverId) {
      c['deleted'] = 1;
      c['dirty'] = 0;
    }
  }
  await _ecrireListe(_coursesKey, valeurs);
}

const _e2eeKey = 'muhtasari_e2ee_contents';

Future<List<Map<String, dynamic>>> listE2eeContents() async {
  final valeurs = await _lireListe(_e2eeKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((c) => c['deleted'] != 1)
      .toList();
}

Future<List<Map<String, dynamic>>> listDirtyE2eeContents() async {
  final valeurs = await _lireListe(_e2eeKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((c) => c['dirty'] == 1)
      .toList();
}

Future<void> upsertE2eeContent(Map<String, dynamic> contenu) async {
  final valeurs = await _lireListe(_e2eeKey);
  final index = valeurs
      .indexWhere((c) => c is Map && c['content_id'] == contenu['content_id']);
  if (index >= 0) {
    valeurs[index] = contenu;
  } else {
    valeurs.add(contenu);
  }
  await _ecrireListe(_e2eeKey, valeurs);
}

Future<void> markE2eeDeleted(String contentId) async {
  final valeurs = await _lireListe(_e2eeKey);
  for (final c in valeurs) {
    if (c is Map && c['content_id'] == contentId) {
      c['deleted'] = 1;
      c['dirty'] = 1;
    }
  }
  await _ecrireListe(_e2eeKey, valeurs);
}

Future<void> clearE2eeDirty(String contentId) async {
  final valeurs = await _lireListe(_e2eeKey);
  for (final c in valeurs) {
    if (c is Map && c['content_id'] == contentId) {
      c['dirty'] = 0;
    }
  }
  await _ecrireListe(_e2eeKey, valeurs);
}

Future<void> deleteE2eeLocal(String contentId) async {
  final valeurs = await _lireListe(_e2eeKey);
  valeurs.removeWhere((c) => c is Map && c['content_id'] == contentId);
  await _ecrireListe(_e2eeKey, valeurs);
}

const _e2eeConflictsKey = 'muhtasari_e2ee_conflicts';

Future<void> saveE2eeConflict(Map<String, dynamic> conflit) async {
  final valeurs = await _lireListe(_e2eeConflictsKey);
  final index = valeurs
      .indexWhere((c) => c is Map && c['content_id'] == conflit['content_id']);
  if (index >= 0) {
    valeurs[index] = conflit;
  } else {
    valeurs.add(conflit);
  }
  await _ecrireListe(_e2eeConflictsKey, valeurs);
}

Future<List<Map<String, dynamic>>> listE2eeConflicts() async {
  final valeurs = await _lireListe(_e2eeConflictsKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
}

Future<void> deleteE2eeConflict(String contentId) async {
  final valeurs = await _lireListe(_e2eeConflictsKey);
  valeurs.removeWhere((c) => c is Map && c['content_id'] == contentId);
  await _ecrireListe(_e2eeConflictsKey, valeurs);
}

// ─── Contenus personnels (mêmes signatures que SQLite mobile) ──────────────
const _summariesKey = 'muhtasari_personal_summaries';
const _exercisesKey = 'muhtasari_personal_exercises';
const _attemptsKey = 'muhtasari_personal_attempts';
const _refsKey = 'muhtasari_personal_refs';

Future<void> _upsertByKey(String key, Map<String, dynamic> row) async {
  final valeurs = await _lireListe(key);
  final index =
      valeurs.indexWhere((e) => e is Map && e['client_id'] == row['client_id']);
  if (index >= 0) {
    valeurs[index] = row;
  } else {
    valeurs.add(row);
  }
  await _ecrireListe(key, valeurs);
}

Future<void> upsertPersonalSummary(Map<String, dynamic> row) =>
    _upsertByKey(_summariesKey, row);

Future<List<Map<String, dynamic>>> listPersonalSummaries() async {
  final valeurs = await _lireListe(_summariesKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => e['deleted'] != 1)
      .toList();
}

Future<void> deletePersonalSummary(int serverId) async {
  final valeurs = await _lireListe(_summariesKey);
  for (final e in valeurs) {
    if (e is Map && e['server_id'] == serverId) e['deleted'] = 1;
  }
  await _ecrireListe(_summariesKey, valeurs);
}

Future<Map<String, dynamic>?> findPersonalSummary(int serverId) async {
  final valeurs = await listPersonalSummaries();
  for (final e in valeurs) {
    if (e['server_id'] == serverId) return e;
  }
  return null;
}

Future<void> upsertPersonalExercise(Map<String, dynamic> row) =>
    _upsertByKey(_exercisesKey, row);

Future<Map<String, dynamic>?> findPersonalExercise(int serverId) async {
  final valeurs = await _lireListe(_exercisesKey);
  for (final e in valeurs.whereType<Map>()) {
    if (e['server_id'] == serverId && e['deleted'] != 1) {
      return Map<String, dynamic>.from(e);
    }
  }
  return null;
}

Future<List<Map<String, dynamic>>> listPersonalExercises() async {
  final valeurs = await _lireListe(_exercisesKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => e['deleted'] != 1)
      .toList();
}

Future<void> upsertPersonalAttempt(Map<String, dynamic> row) =>
    _upsertByKey(_attemptsKey, row);

Future<List<Map<String, dynamic>>> listPersonalAttempts(
    {int? exerciseServerId}) async {
  final valeurs = await _lireListe(_attemptsKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) =>
          e['deleted'] != 1 &&
          (exerciseServerId == null ||
              e['exercise_server_id'] == exerciseServerId))
      .toList();
}

Future<void> upsertPersonalRef(Map<String, dynamic> row) =>
    _upsertByKey(_refsKey, row);

Future<List<Map<String, dynamic>>> listPersonalRefs() async {
  final valeurs = await _lireListe(_refsKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => e['deleted'] != 1)
      .toList();
}

Future<void> deletePersonalRef(String clientId) async {
  final valeurs = await _lireListe(_refsKey);
  for (final e in valeurs) {
    if (e is Map && e['client_id'] == clientId) e['deleted'] = 1;
  }
  await _ecrireListe(_refsKey, valeurs);
}

Future<List<Map<String, dynamic>>> listAllCoursesRaw() async {
  final valeurs = await _lireListe(_coursesKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((c) => c['deleted'] != 1)
      .toList();
}

// ─── Notifications locales ─────────────────────────────────────────────────
const _notificationsKey = 'muhtasari_local_notifications';

Future<void> upsertLocalNotification(Map<String, dynamic> row) async {
  final valeurs = await _lireListe(_notificationsKey);
  final index =
      valeurs.indexWhere((e) => e is Map && e['server_id'] == row['server_id']);
  if (index >= 0) {
    valeurs[index] = row;
  } else {
    valeurs.add(row);
  }
  await _ecrireListe(_notificationsKey, valeurs);
}

Future<List<Map<String, dynamic>>> listLocalNotifications() async {
  final valeurs = await _lireListe(_notificationsKey);
  final out = valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => e['deleted'] != 1)
      .toList();
  out.sort((a, b) => (b['created_at']?.toString() ?? '')
      .compareTo(a['created_at']?.toString() ?? ''));
  return out;
}

Future<Map<String, dynamic>?> findLocalNotification(int serverId) async {
  for (final e in await listLocalNotifications()) {
    if (e['server_id'] == serverId) return e;
  }
  return null;
}

Future<void> markLocalNotificationRead(int serverId, String readAt,
    {bool pending = true}) async {
  final valeurs = await _lireListe(_notificationsKey);
  for (final e in valeurs) {
    if (e is Map && e['server_id'] == serverId) {
      e['is_read'] = 1;
      e['pending_read'] = pending ? 1 : 0;
      e['read_at'] = readAt;
    }
  }
  await _ecrireListe(_notificationsKey, valeurs);
}

Future<void> clearLocalNotificationPending(int serverId) async {
  final valeurs = await _lireListe(_notificationsKey);
  for (final e in valeurs) {
    if (e is Map && e['server_id'] == serverId) e['pending_read'] = 0;
  }
  await _ecrireListe(_notificationsKey, valeurs);
}

Future<void> markAllLocalNotificationsRead(String readAt) async {
  final valeurs = await _lireListe(_notificationsKey);
  for (final e in valeurs) {
    if (e is Map && e['deleted'] != 1) {
      e['is_read'] = 1;
      e['pending_read'] = 1;
      e['read_at'] = readAt;
    }
  }
  await _ecrireListe(_notificationsKey, valeurs);
}

Future<void> clearAllLocalNotificationsPending() async {
  final valeurs = await _lireListe(_notificationsKey);
  for (final e in valeurs) {
    if (e is Map) e['pending_read'] = 0;
  }
  await _ecrireListe(_notificationsKey, valeurs);
}

Future<void> deleteLocalNotification(int serverId) async {
  final valeurs = await _lireListe(_notificationsKey);
  for (final e in valeurs) {
    if (e is Map && e['server_id'] == serverId) e['deleted'] = 1;
  }
  await _ecrireListe(_notificationsKey, valeurs);
}

// ─── Sessions audio archivées localement ───────────────────────────────────
const _sessionsKey = 'muhtasari_personal_sessions';

Future<void> upsertLocalSession(Map<String, dynamic> row) async {
  final valeurs = await _lireListe(_sessionsKey);
  final index = valeurs.indexWhere(
      (e) => e is Map && e['session_server_id'] == row['session_server_id']);
  if (index >= 0) {
    valeurs[index] = row;
  } else {
    valeurs.add(row);
  }
  await _ecrireListe(_sessionsKey, valeurs);
}

Future<List<Map<String, dynamic>>> listLocalSessions() async {
  final valeurs = await _lireListe(_sessionsKey);
  return valeurs
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => e['deleted'] != 1)
      .toList();
}

Future<Map<String, dynamic>?> findLocalSession(int serverId) async {
  for (final e in await listLocalSessions()) {
    if (e['session_server_id'] == serverId) return e;
  }
  return null;
}

Future<void> deleteLocalSession(int serverId) async {
  final valeurs = await _lireListe(_sessionsKey);
  for (final e in valeurs) {
    if (e is Map && e['session_server_id'] == serverId) e['deleted'] = 1;
  }
  await _ecrireListe(_sessionsKey, valeurs);
}
