import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Repli Web (PWA) : IndexedDB/localStorage via SharedPreferences.
/// L'interface est identique au stockage SQLite mobile, pour que la
/// synchronisation et la détection de doublons restent hors ligne.
const _coursesKey = 'muhtasari_local_courses';
const _queueKey = 'muhtasari_sync_queue';
const _statePrefix = 'muhtasari_sync_state:';

Future<List<dynamic>> _lireListe(String cle) async {
  final prefs = await SharedPreferences.getInstance();
  final brut = prefs.getString(cle);
  if (brut == null || brut.isEmpty) return [];
  final decode = jsonDecode(brut);
  return decode is List ? decode : [];
}

Future<void> _ecrireListe(String cle, List<dynamic> valeurs) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(cle, jsonEncode(valeurs));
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
  final existe = valeurs.any((o) =>
      o is Map && o['idempotence_key'] == operation['idempotence_key']);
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
  await prefs.setString('$_statePrefix$cle', valeur);
}

Future<String?> getState(String cle) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString('$_statePrefix$cle');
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
