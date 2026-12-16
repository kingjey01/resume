/// Repli pour les plateformes sans stockage local disponible (tests, desktop
/// sans plugin). Les opérations sont conservées en mémoire pour la session.
String? _ownerId;
Future<void> setOwnerId(String? ownerId) async {
  _ownerId = ownerId;
}

String get _scope => _ownerId ?? '__default__';
final Map<String, List<Map<String, dynamic>>> _allCourses = {};
final Map<String, List<Map<String, dynamic>>> _allQueue = {};
final Map<String, Map<String, String>> _allState = {};
List<Map<String, dynamic>> get _courses =>
    _allCourses.putIfAbsent(_scope, () => []);
List<Map<String, dynamic>> get _queue =>
    _allQueue.putIfAbsent(_scope, () => []);
Map<String, String> get _state => _allState.putIfAbsent(_scope, () => {});

Future<List<Map<String, dynamic>>> listCourses() async =>
    _courses.where((c) => c['deleted'] != 1).toList();

Future<void> upsertCourse(Map<String, dynamic> cours) async {
  final index =
      _courses.indexWhere((c) => c['client_id'] == cours['client_id']);
  if (index >= 0) {
    _courses[index] = cours;
  } else {
    cours['local_id'] = DateTime.now().microsecondsSinceEpoch;
    _courses.add(cours);
  }
}

Future<void> deleteLocalCourse(String clientId) async {
  for (final c in _courses) {
    if (c['client_id'] == clientId) {
      c['deleted'] = 1;
      c['dirty'] = 1;
    }
  }
}

Future<void> enqueue(Map<String, dynamic> operation) async {
  if (_queue.any((o) => o['idempotence_key'] == operation['idempotence_key'])) {
    return;
  }
  operation['id'] = DateTime.now().microsecondsSinceEpoch;
  _queue.add(operation);
}

Future<List<Map<String, dynamic>>> pendingOperations() async =>
    List<Map<String, dynamic>>.from(_queue);

Future<void> removeOperation(int id) async {
  _queue.removeWhere((o) => o['id'] == id);
}

Future<void> incrementAttempts(int id) async {
  for (final o in _queue) {
    if (o['id'] == id) {
      o['attempts'] = ((o['attempts'] as num?)?.toInt() ?? 0) + 1;
    }
  }
}

Future<void> setState(String cle, String valeur) async => _state[cle] = valeur;

Future<String?> getState(String cle) async => _state[cle];

Future<void> deleteCourseByServerId(int serverId) async {
  for (final c in _courses) {
    if (c['server_id'] == serverId) {
      c['deleted'] = 1;
      c['dirty'] = 0;
    }
  }
}

final Map<String, List<Map<String, dynamic>>> _alle2ee = {};
List<Map<String, dynamic>> get _e2ee => _alle2ee.putIfAbsent(_scope, () => []);

Future<List<Map<String, dynamic>>> listE2eeContents() async =>
    _e2ee.where((c) => c['deleted'] != 1).toList();

Future<List<Map<String, dynamic>>> listDirtyE2eeContents() async =>
    _e2ee.where((c) => c['dirty'] == 1).toList();

Future<void> upsertE2eeContent(Map<String, dynamic> contenu) async {
  final index =
      _e2ee.indexWhere((c) => c['content_id'] == contenu['content_id']);
  if (index >= 0) {
    _e2ee[index] = contenu;
  } else {
    _e2ee.add(contenu);
  }
}

Future<void> markE2eeDeleted(String contentId) async {
  for (final c in _e2ee) {
    if (c['content_id'] == contentId) {
      c['deleted'] = 1;
      c['dirty'] = 1;
    }
  }
}

Future<void> clearE2eeDirty(String contentId) async {
  for (final c in _e2ee) {
    if (c['content_id'] == contentId) c['dirty'] = 0;
  }
}

Future<void> deleteE2eeLocal(String contentId) async {
  _e2ee.removeWhere((c) => c['content_id'] == contentId);
}

final Map<String, List<Map<String, dynamic>>> _alle2eeConflicts = {};
List<Map<String, dynamic>> get _e2eeConflicts =>
    _alle2eeConflicts.putIfAbsent(_scope, () => []);

Future<void> saveE2eeConflict(Map<String, dynamic> conflit) async {
  final index = _e2eeConflicts
      .indexWhere((c) => c['content_id'] == conflit['content_id']);
  if (index >= 0) {
    _e2eeConflicts[index] = conflit;
  } else {
    _e2eeConflicts.add(conflit);
  }
}

Future<List<Map<String, dynamic>>> listE2eeConflicts() async =>
    List<Map<String, dynamic>>.from(_e2eeConflicts);

Future<void> deleteE2eeConflict(String contentId) async {
  _e2eeConflicts.removeWhere((c) => c['content_id'] == contentId);
}

final Map<String, List<Map<String, dynamic>>> _allpersonalSummaries = {};
List<Map<String, dynamic>> get _personalSummaries =>
    _allpersonalSummaries.putIfAbsent(_scope, () => []);
final Map<String, List<Map<String, dynamic>>> _allpersonalExercises = {};
List<Map<String, dynamic>> get _personalExercises =>
    _allpersonalExercises.putIfAbsent(_scope, () => []);
final Map<String, List<Map<String, dynamic>>> _allpersonalAttempts = {};
List<Map<String, dynamic>> get _personalAttempts =>
    _allpersonalAttempts.putIfAbsent(_scope, () => []);
final Map<String, List<Map<String, dynamic>>> _allpersonalRefs = {};
List<Map<String, dynamic>> get _personalRefs =>
    _allpersonalRefs.putIfAbsent(_scope, () => []);

Future<void> _upsertByKey(
    List<Map<String, dynamic>> list, Map<String, dynamic> row) async {
  final index = list.indexWhere((e) => e['client_id'] == row['client_id']);
  if (index >= 0) {
    list[index] = row;
  } else {
    list.add(row);
  }
}

Future<void> upsertPersonalSummary(Map<String, dynamic> row) =>
    _upsertByKey(_personalSummaries, row);
Future<List<Map<String, dynamic>>> listPersonalSummaries() async =>
    _personalSummaries.where((e) => e['deleted'] != 1).toList();
Future<void> deletePersonalSummary(int serverId) async {
  for (final e in _personalSummaries) {
    if (e['server_id'] == serverId) e['deleted'] = 1;
  }
}

Future<Map<String, dynamic>?> findPersonalSummary(int serverId) async {
  for (final e in _personalSummaries) {
    if (e['server_id'] == serverId) return e;
  }
  return null;
}

Future<void> upsertPersonalExercise(Map<String, dynamic> row) =>
    _upsertByKey(_personalExercises, row);
Future<List<Map<String, dynamic>>> listPersonalExercises() async =>
    _personalExercises.where((e) => e['deleted'] != 1).toList();
Future<Map<String, dynamic>?> findPersonalExercise(int serverId) async {
  for (final e in _personalExercises) {
    if (e['server_id'] == serverId) return e;
  }
  return null;
}

Future<void> upsertPersonalAttempt(Map<String, dynamic> row) =>
    _upsertByKey(_personalAttempts, row);
Future<List<Map<String, dynamic>>> listPersonalAttempts(
        {int? exerciseServerId}) async =>
    _personalAttempts
        .where((e) =>
            e['deleted'] != 1 &&
            (exerciseServerId == null ||
                e['exercise_server_id'] == exerciseServerId))
        .toList();

Future<void> upsertPersonalRef(Map<String, dynamic> row) =>
    _upsertByKey(_personalRefs, row);
Future<List<Map<String, dynamic>>> listPersonalRefs() async =>
    _personalRefs.where((e) => e['deleted'] != 1).toList();

Future<void> deletePersonalRef(String clientId) async {
  for (final e in _personalRefs) {
    if (e['client_id'] == clientId) e['deleted'] = 1;
  }
}

Future<List<Map<String, dynamic>>> listAllCoursesRaw() async =>
    _courses.where((c) => c['deleted'] != 1).toList();

final Map<String, List<Map<String, dynamic>>> _allLocalNotifications = {};
List<Map<String, dynamic>> get _localNotifications =>
    _allLocalNotifications.putIfAbsent(_scope, () => []);

Future<void> upsertLocalNotification(Map<String, dynamic> row) async {
  final i =
      _localNotifications.indexWhere((e) => e['server_id'] == row['server_id']);
  if (i >= 0) {
    _localNotifications[i] = row;
  } else {
    _localNotifications.add(row);
  }
}

Future<List<Map<String, dynamic>>> listLocalNotifications() async =>
    _localNotifications.where((e) => e['deleted'] != 1).toList()
      ..sort((a, b) => (b['created_at']?.toString() ?? '')
          .compareTo(a['created_at']?.toString() ?? ''));

Future<Map<String, dynamic>?> findLocalNotification(int serverId) async {
  for (final e in _localNotifications) {
    if (e['server_id'] == serverId && e['deleted'] != 1) return e;
  }
  return null;
}

Future<void> markLocalNotificationRead(int serverId, String readAt,
    {bool pending = true}) async {
  for (final e in _localNotifications) {
    if (e['server_id'] == serverId) {
      e['is_read'] = 1;
      e['pending_read'] = pending ? 1 : 0;
      e['read_at'] = readAt;
    }
  }
}

Future<void> clearLocalNotificationPending(int serverId) async {
  for (final e in _localNotifications) {
    if (e['server_id'] == serverId) e['pending_read'] = 0;
  }
}

Future<void> markAllLocalNotificationsRead(String readAt) async {
  for (final e in _localNotifications) {
    if (e['deleted'] != 1) {
      e['is_read'] = 1;
      e['pending_read'] = 1;
      e['read_at'] = readAt;
    }
  }
}

Future<void> clearAllLocalNotificationsPending() async {
  for (final e in _localNotifications) {
    e['pending_read'] = 0;
  }
}

Future<void> deleteLocalNotification(int serverId) async {
  for (final e in _localNotifications) {
    if (e['server_id'] == serverId) e['deleted'] = 1;
  }
}

final Map<String, List<Map<String, dynamic>>> _allLocalSessions = {};
List<Map<String, dynamic>> get _localSessions =>
    _allLocalSessions.putIfAbsent(_scope, () => []);

Future<void> upsertLocalSession(Map<String, dynamic> row) async {
  final i = _localSessions
      .indexWhere((e) => e['session_server_id'] == row['session_server_id']);
  if (i >= 0) {
    _localSessions[i] = row;
  } else {
    _localSessions.add(row);
  }
}

Future<List<Map<String, dynamic>>> listLocalSessions() async =>
    _localSessions.where((e) => e['deleted'] != 1).toList();

Future<Map<String, dynamic>?> findLocalSession(int serverId) async {
  for (final e in _localSessions) {
    if (e['session_server_id'] == serverId && e['deleted'] != 1) return e;
  }
  return null;
}

Future<void> deleteLocalSession(int serverId) async {
  for (final e in _localSessions) {
    if (e['session_server_id'] == serverId) e['deleted'] = 1;
  }
}
