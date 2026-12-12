/// Repli pour les plateformes sans stockage local disponible (tests, desktop
/// sans plugin). Les opérations sont conservées en mémoire pour la session.
final List<Map<String, dynamic>> _courses = [];
final List<Map<String, dynamic>> _queue = [];
final Map<String, String> _state = {};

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
