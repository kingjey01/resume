import 'dart:async';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

Database? _db;
String? _ownerId;

/// Change le propriétaire de la base locale. Chaque compte possède son propre
/// fichier SQLite : aucune ligne d'un compte ne peut être lue par un autre.
/// La base legacy (sans propriétaire) est copiée au premier compte qui se
/// connecte après la migration, puis mise de côté (jamais supprimée).
Future<void> setOwnerId(String? ownerId) async {
  if (_ownerId == ownerId) return;
  if (_db != null) {
    await _db!.close();
    _db = null;
  }
  _ownerId = ownerId;
  if (ownerId == null || ownerId.isEmpty) return;
  try {
    final dossier = await getDatabasesPath();
    final legacy = File('$dossier/muhtasari_local.db');
    final cible = File('$dossier/muhtasari_local_$ownerId.db');
    if (await legacy.exists() && !await cible.exists()) {
      await legacy.copy(cible.path);
      await legacy.rename('$dossier/muhtasari_local_legacy_archive.db');
    }
  } catch (_) {}
}

Future<Database> _open() async {
  if (_db != null) return _db!;
  final suffixe = (_ownerId == null || _ownerId!.isEmpty) ? '' : '_$_ownerId';
  final chemin = '${await getDatabasesPath()}/muhtasari_local$suffixe.db';
  _db = await openDatabase(
    chemin,
    version: 7,
    onCreate: (db, version) async {
      await db.execute('''
        CREATE TABLE courses (
          local_id INTEGER PRIMARY KEY AUTOINCREMENT,
          client_id TEXT UNIQUE NOT NULL,
          server_id INTEGER,
          nom TEXT NOT NULL,
          description TEXT NOT NULL DEFAULT '',
          scope TEXT NOT NULL DEFAULT 'personal',
          owner_id TEXT,
          updated_at TEXT NOT NULL,
          dirty INTEGER NOT NULL DEFAULT 1,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE sync_queue (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          idempotence_key TEXT UNIQUE NOT NULL,
          entity TEXT NOT NULL,
          action TEXT NOT NULL,
          client_id TEXT NOT NULL,
          payload TEXT NOT NULL,
          client_updated_at TEXT,
          created_at TEXT NOT NULL,
          attempts INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE sync_state (
          cle TEXT PRIMARY KEY,
          valeur TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE e2ee_contents (
          content_id TEXT PRIMARY KEY,
          kind TEXT NOT NULL,
          key_version INTEGER NOT NULL DEFAULT 1,
          blob TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          dirty INTEGER NOT NULL DEFAULT 1,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE e2ee_conflicts (
          content_id TEXT PRIMARY KEY,
          kind TEXT NOT NULL,
          local_blob TEXT NOT NULL,
          server_blob TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE personal_summaries (
          client_id TEXT PRIMARY KEY,
          server_id INTEGER,
          session_server_id INTEGER,
          course_client_id TEXT,
          payload TEXT NOT NULL,
          created_at TEXT NOT NULL,
          dirty INTEGER NOT NULL DEFAULT 1,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE personal_exercises (
          client_id TEXT PRIMARY KEY,
          server_id INTEGER,
          summary_server_id INTEGER,
          payload TEXT NOT NULL,
          created_at TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE personal_attempts (
          client_id TEXT PRIMARY KEY,
          server_id INTEGER,
          exercise_server_id INTEGER,
          payload TEXT NOT NULL,
          created_at TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE personal_sessions (
          session_server_id INTEGER PRIMARY KEY,
          course_server_id INTEGER,
          course_name TEXT NOT NULL DEFAULT '',
          title TEXT NOT NULL DEFAULT '',
          processing_status TEXT NOT NULL DEFAULT 'summarized',
          transcription_text TEXT NOT NULL DEFAULT '',
          transcription_id INTEGER,
          summary_id INTEGER,
          summary_payload TEXT,
          audio_local_path TEXT,
          audio_mime TEXT,
          audio_size INTEGER NOT NULL DEFAULT 0,
          payload TEXT NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE local_notifications (
          server_id INTEGER PRIMARY KEY,
          payload TEXT NOT NULL,
          is_read INTEGER NOT NULL DEFAULT 0,
          pending_read INTEGER NOT NULL DEFAULT 0,
          read_at TEXT,
          created_at TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE personal_refs (
          client_id TEXT PRIMARY KEY,
          type TEXT NOT NULL,
          nom TEXT NOT NULL,
          parent_client_id TEXT,
          created_at TEXT NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
    },
    onUpgrade: (db, ancienne, nouvelle) async {
      if (ancienne < 2) {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS e2ee_contents (
            content_id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            key_version INTEGER NOT NULL DEFAULT 1,
            blob TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            dirty INTEGER NOT NULL DEFAULT 1,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
      }
      if (ancienne < 3) {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS e2ee_conflicts (
            content_id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            local_blob TEXT NOT NULL,
            server_blob TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');
      }
      if (ancienne < 7) {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS personal_sessions (
            session_server_id INTEGER PRIMARY KEY,
            course_server_id INTEGER,
            course_name TEXT NOT NULL DEFAULT '',
            title TEXT NOT NULL DEFAULT '',
            processing_status TEXT NOT NULL DEFAULT 'summarized',
            transcription_text TEXT NOT NULL DEFAULT '',
            transcription_id INTEGER,
            summary_id INTEGER,
            summary_payload TEXT,
            audio_local_path TEXT,
            audio_mime TEXT,
            audio_size INTEGER NOT NULL DEFAULT 0,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
      }
      if (ancienne < 6) {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS local_notifications (
            server_id INTEGER PRIMARY KEY,
            payload TEXT NOT NULL,
            is_read INTEGER NOT NULL DEFAULT 0,
            pending_read INTEGER NOT NULL DEFAULT 0,
            read_at TEXT,
            created_at TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
      }
      if (ancienne < 5) {
        try {
          await db.execute('ALTER TABLE courses ADD COLUMN owner_id TEXT');
        } catch (_) {}
      }
      if (ancienne < 4) {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS personal_summaries (
            client_id TEXT PRIMARY KEY,
            server_id INTEGER,
            session_server_id INTEGER,
            course_client_id TEXT,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL,
            dirty INTEGER NOT NULL DEFAULT 1,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS personal_exercises (
            client_id TEXT PRIMARY KEY,
            server_id INTEGER,
            summary_server_id INTEGER,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS personal_attempts (
            client_id TEXT PRIMARY KEY,
            server_id INTEGER,
            exercise_server_id INTEGER,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS personal_refs (
            client_id TEXT PRIMARY KEY,
            type TEXT NOT NULL,
            nom TEXT NOT NULL,
            parent_client_id TEXT,
            created_at TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
      }
    },
  );
  return _db!;
}

Future<List<Map<String, dynamic>>> listCourses() async {
  final db = await _open();
  return db.query(
    'courses',
    where: 'deleted = 0',
    orderBy: 'updated_at DESC',
  );
}

Future<void> upsertCourse(Map<String, dynamic> cours) async {
  final db = await _open();
  await db.insert('courses', cours,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> deleteLocalCourse(String clientId) async {
  final db = await _open();
  await db.update('courses', {'deleted': 1, 'dirty': 1},
      where: 'client_id = ?', whereArgs: [clientId]);
}

Future<void> enqueue(Map<String, dynamic> operation) async {
  final db = await _open();
  await db.insert('sync_queue', operation,
      conflictAlgorithm: ConflictAlgorithm.ignore);
}

Future<List<Map<String, dynamic>>> pendingOperations() async {
  final db = await _open();
  return db.query('sync_queue', orderBy: 'id ASC');
}

Future<void> removeOperation(int id) async {
  final db = await _open();
  await db.delete('sync_queue', where: 'id = ?', whereArgs: [id]);
}

Future<void> incrementAttempts(int id) async {
  final db = await _open();
  await db.rawUpdate(
      'UPDATE sync_queue SET attempts = attempts + 1 WHERE id = ?', [id]);
}

Future<void> setState(String cle, String valeur) async {
  final db = await _open();
  await db.insert('sync_state', {'cle': cle, 'valeur': valeur},
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<String?> getState(String cle) async {
  final db = await _open();
  final rows = await db.query('sync_state',
      where: 'cle = ?', whereArgs: [cle], limit: 1);
  return rows.isEmpty ? null : rows.first['valeur'] as String?;
}

Future<void> deleteCourseByServerId(int serverId) async {
  final db = await _open();
  await db.update('courses', {'deleted': 1, 'dirty': 0},
      where: 'server_id = ?', whereArgs: [serverId]);
}

Future<List<Map<String, dynamic>>> listE2eeContents() async {
  final db = await _open();
  return db.query('e2ee_contents',
      where: 'deleted = 0', orderBy: 'updated_at DESC');
}

Future<List<Map<String, dynamic>>> listDirtyE2eeContents() async {
  final db = await _open();
  return db.query('e2ee_contents', where: 'dirty = 1');
}

Future<void> upsertE2eeContent(Map<String, dynamic> contenu) async {
  final db = await _open();
  await db.insert('e2ee_contents', contenu,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<void> markE2eeDeleted(String contentId) async {
  final db = await _open();
  await db.update('e2ee_contents', {'deleted': 1, 'dirty': 1},
      where: 'content_id = ?', whereArgs: [contentId]);
}

Future<void> clearE2eeDirty(String contentId) async {
  final db = await _open();
  await db.update('e2ee_contents', {'dirty': 0},
      where: 'content_id = ?', whereArgs: [contentId]);
}

Future<void> deleteE2eeLocal(String contentId) async {
  final db = await _open();
  await db
      .delete('e2ee_contents', where: 'content_id = ?', whereArgs: [contentId]);
}

Future<void> saveE2eeConflict(Map<String, dynamic> conflit) async {
  final db = await _open();
  await db.insert('e2ee_conflicts', conflit,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> listE2eeConflicts() async {
  final db = await _open();
  return db.query('e2ee_conflicts', orderBy: 'created_at DESC');
}

Future<void> deleteE2eeConflict(String contentId) async {
  final db = await _open();
  await db.delete('e2ee_conflicts',
      where: 'content_id = ?', whereArgs: [contentId]);
}

// ─── Contenus personnels (résumés, QCM, tentatives, référentiels) ──────────

Future<void> upsertPersonalSummary(Map<String, dynamic> row) async {
  final db = await _open();
  await db.insert('personal_summaries', row,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> listPersonalSummaries() async {
  final db = await _open();
  return db.query('personal_summaries',
      where: 'deleted = 0', orderBy: 'created_at DESC');
}

Future<void> deletePersonalSummary(int serverId) async {
  final db = await _open();
  await db.update('personal_summaries', {'deleted': 1},
      where: 'server_id = ?', whereArgs: [serverId]);
}

Future<Map<String, dynamic>?> findPersonalSummary(int serverId) async {
  final db = await _open();
  final rows = await db.query('personal_summaries',
      where: 'server_id = ? AND deleted = 0', whereArgs: [serverId], limit: 1);
  return rows.isEmpty ? null : rows.first;
}

Future<void> upsertPersonalExercise(Map<String, dynamic> row) async {
  final db = await _open();
  await db.insert('personal_exercises', row,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<Map<String, dynamic>?> findPersonalExercise(int serverId) async {
  final db = await _open();
  final rows = await db.query('personal_exercises',
      where: 'server_id = ? AND deleted = 0', whereArgs: [serverId], limit: 1);
  return rows.isEmpty ? null : rows.first;
}

Future<List<Map<String, dynamic>>> listPersonalExercises() async {
  final db = await _open();
  return db.query('personal_exercises',
      where: 'deleted = 0', orderBy: 'created_at DESC');
}

Future<void> upsertPersonalAttempt(Map<String, dynamic> row) async {
  final db = await _open();
  await db.insert('personal_attempts', row,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> listPersonalAttempts(
    {int? exerciseServerId}) async {
  final db = await _open();
  return db.query('personal_attempts',
      where: exerciseServerId == null
          ? 'deleted = 0'
          : 'deleted = 0 AND exercise_server_id = ?',
      whereArgs: exerciseServerId == null ? null : [exerciseServerId],
      orderBy: 'created_at DESC');
}

Future<void> upsertPersonalRef(Map<String, dynamic> row) async {
  final db = await _open();
  await db.insert('personal_refs', row,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> listPersonalRefs() async {
  final db = await _open();
  return db.query('personal_refs', where: 'deleted = 0', orderBy: 'type, nom');
}

Future<void> deletePersonalRef(String clientId) async {
  final db = await _open();
  await db.update('personal_refs', {'deleted': 1},
      where: 'client_id = ?', whereArgs: [clientId]);
}

Future<List<Map<String, dynamic>>> listAllCoursesRaw() => listCourses();

// ─── Notifications locales (copie de consultation par compte) ──────────────

Future<void> upsertLocalNotification(Map<String, dynamic> row) async {
  final db = await _open();
  await db.insert('local_notifications', row,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> listLocalNotifications() async {
  final db = await _open();
  return db.query('local_notifications',
      where: 'deleted = 0', orderBy: 'created_at DESC');
}

Future<Map<String, dynamic>?> findLocalNotification(int serverId) async {
  final db = await _open();
  final rows = await db.query('local_notifications',
      where: 'server_id = ? AND deleted = 0', whereArgs: [serverId], limit: 1);
  return rows.isEmpty ? null : rows.first;
}

Future<void> markLocalNotificationRead(int serverId, String readAt,
    {bool pending = true}) async {
  final db = await _open();
  await db.update(
      'local_notifications',
      {
        'is_read': 1,
        'pending_read': pending ? 1 : 0,
        'read_at': readAt,
      },
      where: 'server_id = ?',
      whereArgs: [serverId]);
}

Future<void> clearLocalNotificationPending(int serverId) async {
  final db = await _open();
  await db.update('local_notifications', {'pending_read': 0},
      where: 'server_id = ?', whereArgs: [serverId]);
}

Future<void> markAllLocalNotificationsRead(String readAt) async {
  final db = await _open();
  await db.update('local_notifications',
      {'is_read': 1, 'pending_read': 1, 'read_at': readAt},
      where: 'deleted = 0');
}

Future<void> clearAllLocalNotificationsPending() async {
  final db = await _open();
  await db.update('local_notifications', {'pending_read': 0});
}

Future<void> deleteLocalNotification(int serverId) async {
  final db = await _open();
  await db.update('local_notifications', {'deleted': 1},
      where: 'server_id = ?', whereArgs: [serverId]);
}

// ─── Sessions audio personnelles archivées localement ──────────────────────

Future<void> upsertLocalSession(Map<String, dynamic> row) async {
  final db = await _open();
  await db.insert('personal_sessions', row,
      conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Map<String, dynamic>>> listLocalSessions() async {
  final db = await _open();
  return db.query('personal_sessions',
      where: 'deleted = 0', orderBy: 'updated_at DESC');
}

Future<Map<String, dynamic>?> findLocalSession(int serverId) async {
  final db = await _open();
  final rows = await db.query('personal_sessions',
      where: 'session_server_id = ? AND deleted = 0',
      whereArgs: [serverId],
      limit: 1);
  return rows.isEmpty ? null : rows.first;
}

Future<void> deleteLocalSession(int serverId) async {
  final db = await _open();
  await db.update('personal_sessions', {'deleted': 1},
      where: 'session_server_id = ?', whereArgs: [serverId]);
}
