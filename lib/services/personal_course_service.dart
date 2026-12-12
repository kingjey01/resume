import 'dart:math';

import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;

/// Espace personnel hors-ligne : cours locaux, file d'attente et
/// synchronisation idempotente avec Django.
///
/// Sur mobile, les données vivent dans SQLite (`local_db_io.dart`).
/// Sur Web/PWA, l'interface est la même mais le stockage s'appuie sur
/// SharedPreferences (repli documenté) en attendant SQLite/WASM.
class PersonalCourseService {
  PersonalCourseService({ApiService? api}) : _api = api ?? ApiService();

  final ApiService _api;
  bool _syncing = false;

  static const _derniereSyncKey = 'last_sync_at';

  Future<List<Map<String, dynamic>>> listCourses() async {
    await sync();
    final locaux = await listCoursesLocal();
    locaux.sort((a, b) => (b['updated_at'] ?? '')
        .toString()
        .compareTo((a['updated_at'] ?? '').toString()));
    return locaux;
  }

  Future<List<Map<String, dynamic>>> listCoursesLocal() => local.listCourses();

  Future<Map<String, dynamic>> createCourse({
    required String nom,
    String description = '',
  }) async {
    final doublon = await trouverDoublon(nom);
    if (doublon != null) {
      throw ApiException(
        'Le cours « ${doublon['nom']} » existe déjà dans votre espace.',
        type: ApiExceptionType.server,
      );
    }

    final clientId = _uuid();
    final maintenant = DateTime.now().toUtc().toIso8601String();
    final cours = <String, dynamic>{
      'client_id': clientId,
      'server_id': null,
      'nom': nom.trim(),
      'description': description.trim(),
      'scope': 'personal',
      'updated_at': maintenant,
      'dirty': 1,
      'deleted': 0,
    };
    await local.upsertCourse(cours);
    await local.enqueue({
      'idempotence_key': _uuid(),
      'entity': 'course',
      'action': 'create',
      'client_id': clientId,
      'payload': {'nom': cours['nom'], 'description': cours['description']},
      'client_updated_at': maintenant,
      'created_at': maintenant,
      'attempts': 0,
    });
    unawaitedSync();
    return cours;
  }

  Future<void> updateCourse({
    required String clientId,
    required String nom,
    String description = '',
  }) async {
    final doublon = await trouverDoublon(nom, exclureClientId: clientId);
    if (doublon != null) {
      throw ApiException(
        'Le cours « ${doublon['nom']} » existe déjà dans votre espace.',
        type: ApiExceptionType.server,
      );
    }
    final maintenant = DateTime.now().toUtc().toIso8601String();
    await local.upsertCourse({
      'client_id': clientId,
      'nom': nom.trim(),
      'description': description.trim(),
      'updated_at': maintenant,
      'dirty': 1,
      'deleted': 0,
    });
    await local.enqueue({
      'idempotence_key': _uuid(),
      'entity': 'course',
      'action': 'update',
      'client_id': clientId,
      'payload': {'nom': nom.trim(), 'description': description.trim()},
      'client_updated_at': maintenant,
      'created_at': maintenant,
      'attempts': 0,
    });
    unawaitedSync();
  }

  Future<void> deleteCourse(String clientId) async {
    final maintenant = DateTime.now().toUtc().toIso8601String();
    await local.deleteLocalCourse(clientId);
    await local.enqueue({
      'idempotence_key': _uuid(),
      'entity': 'course',
      'action': 'delete',
      'client_id': clientId,
      'payload': {},
      'client_updated_at': maintenant,
      'created_at': maintenant,
      'attempts': 0,
    });
    unawaitedSync();
  }

  /// Détection locale, insensible à la casse, aux accents et aux espaces.
  Future<Map<String, dynamic>?> trouverDoublon(String nom,
      {String? exclureClientId}) async {
    final cible = _normaliser(nom);
    if (cible.isEmpty) return null;
    final locaux = await listCoursesLocal();
    for (final cours in locaux) {
      if (exclureClientId != null && cours['client_id'] == exclureClientId) {
        continue;
      }
      if (_normaliser(cours['nom']?.toString() ?? '') == cible) {
        return cours;
      }
    }
    return null;
  }

  void unawaitedSync() {
    sync().catchError((_) {});
  }

  Future<void> sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final operations = await local.pendingOperations();
      if (operations.isNotEmpty) {
        final reponse = await _api.syncPush(operations);
        final resultats = (reponse['results'] as List?) ?? [];
        for (var i = 0; i < resultats.length && i < operations.length; i++) {
          final resultat = resultats[i] as Map<String, dynamic>;
          final operation = operations[i];
          if (resultat['status'] == 'applied' ||
              resultat['status'] == 'conflict') {
            final serveur = resultat['course'] as Map<String, dynamic>?;
            if (serveur != null) {
              await local.upsertCourse({
                'client_id': operation['client_id'],
                'server_id': serveur['id'],
                'nom': serveur['nom'] ?? '',
                'description': serveur['description'] ?? '',
                'scope': 'personal',
                'updated_at':
                    serveur['updated_at'] ?? DateTime.now().toIso8601String(),
                'dirty': 0,
                'deleted': 0,
              });
            }
            await local.removeOperation(operation['id'] as int);
          } else {
            await local.incrementAttempts(operation['id'] as int);
          }
        }
      }

      final depuis = await local.getState(_derniereSyncKey);
      final pull = await _api.syncPull(since: depuis);
      final cours = (pull['courses'] as List?) ?? [];
      for (final item in cours) {
        final serveur = item as Map<String, dynamic>;
        await local.upsertCourse({
          'client_id': serveur['client_id'],
          'server_id': serveur['id'],
          'nom': serveur['nom'] ?? '',
          'description': serveur['description'] ?? '',
          'scope': 'personal',
          'updated_at':
              serveur['updated_at'] ?? DateTime.now().toIso8601String(),
          'dirty': 0,
          'deleted': 0,
        });
      }
      for (final id in (pull['deleted_course_ids'] as List?) ?? []) {
        await local.deleteCourseByServerId(id as int);
      }
      final serverTime = pull['server_time']?.toString();
      if (serverTime != null) {
        await local.setState(_derniereSyncKey, serverTime);
      }
    } catch (_) {
      // Hors ligne : la file reste intacte et sera rejouée plus tard.
    } finally {
      _syncing = false;
    }
  }

  static String _normaliser(String texte) {
    var valeur = texte.trim().toLowerCase();
    const accents = {
      'à': 'a',
      'â': 'a',
      'ä': 'a',
      'á': 'a',
      'ã': 'a',
      'é': 'e',
      'è': 'e',
      'ê': 'e',
      'ë': 'e',
      'í': 'i',
      'ì': 'i',
      'î': 'i',
      'ï': 'i',
      'ó': 'o',
      'ò': 'o',
      'ô': 'o',
      'ö': 'o',
      'õ': 'o',
      'ú': 'u',
      'ù': 'u',
      'û': 'u',
      'ü': 'u',
      'ç': 'c',
      'ñ': 'n',
    };
    accents.forEach((accent, sans) => valeur = valeur.replaceAll(accent, sans));
    valeur = valeur.replaceAll(RegExp(r'\s+'), ' ');
    return valeur;
  }

  static String _uuid() {
    final random = Random.secure();
    final octets = List<int>.generate(16, (_) => random.nextInt(256));
    octets[6] = (octets[6] & 0x0f) | 0x40;
    octets[8] = (octets[8] & 0x3f) | 0x80;
    final hex = octets.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }
}
