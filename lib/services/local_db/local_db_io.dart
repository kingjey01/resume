import 'dart:async';

import 'package:sqflite/sqflite.dart';

Database? _db;

Future<Database> _open() async {
  if (_db != null) return _db!;
  final chemin = '${await getDatabasesPath()}/muhtasari_local.db';
  _db = await openDatabase(
    chemin,
    version: 1,
    onCreate: (db, version) async {
      await db.execute('''
        CREATE TABLE courses (
          local_id INTEGER PRIMARY KEY AUTOINCREMENT,
          client_id TEXT UNIQUE NOT NULL,
          server_id INTEGER,
          nom TEXT NOT NULL,
          description TEXT NOT NULL DEFAULT '',
          scope TEXT NOT NULL DEFAULT 'personal',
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
  await db.insert('courses', cours, conflictAlgorithm: ConflictAlgorithm.replace);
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
