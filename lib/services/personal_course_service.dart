import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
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
    // Les cours personnels vivent uniquement dans SQLite : aucune
    // synchronisation automatique vers Django. Migration unique des cours
    // personnels historiquement enregistrés côté serveur.
    await _migrerCoursServeurUneFois();
    final locaux = await _coursAutorises();
    locaux.sort((a, b) => (b['updated_at'] ?? '')
        .toString()
        .compareTo((a['updated_at'] ?? '').toString()));
    return locaux;
  }

  /// Filtre strict par compte : seules les lignes dont `owner_id` correspond
  /// au compte actif sont exposées (jamais de comparaison globale).
  static List<Map<String, dynamic>> filtrerCoursDuCompte(
      List<Map<String, dynamic>> rows, String? owner) {
    if (owner == null || owner.isEmpty) return [];
    return rows.where((r) => r['owner_id']?.toString() == owner).toList();
  }

  Future<List<Map<String, dynamic>>> listCoursesLocal() async {
    final rows = await local.listCourses();
    return filtrerCoursDuCompte(rows, AccountScope.currentOwnerId);
  }

  /// Lie le cours local (créé sur le téléphone) à son cours temporaire serveur
  /// après l'envoi d'un audio : les résumés et sessions référencent
  /// l'identifiant serveur et restent ainsi retrouvés dans toutes les rubriques.
  Future<void> linkServerCourse(String clientId, int serverId) async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    final rows = await listCoursesLocal();
    for (final row in rows) {
      if (row['client_id']?.toString() == clientId &&
          row['owner_id']?.toString() == owner) {
        await local.upsertCourse({
          ...row,
          'server_id': serverId,
          'owner_id': row['owner_id'] ?? AccountScope.currentOwnerId,
          'deleted': 0,
        });
        return;
      }
    }
  }

  /// Ne retourne que les cours dont le compte actif est réellement
  /// propriétaire. Les anciennes copies locales d'un autre compte (héritées
  /// avant le cloisonnement Web) sont conservées mais masquées.
  Future<List<Map<String, dynamic>>> _coursAutorises() async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return [];
    var rows = await local.listAllCoursesRaw();
    // Réconciliation : une ancienne version créait une copie `legacy-<id>`
    // en plus du cours local d'origine après l'archivage. On relie le cours
    // d'origine (même nom, sans server_id) et on retire la copie technique.
    for (final legacy in [...rows]) {
      final sid = (legacy['server_id'] as num?)?.toInt();
      final cid = legacy['client_id']?.toString() ?? '';
      if (sid == null || cid != 'legacy-$sid') continue;
      final nom = (legacy['nom'] ?? '').toString().trim().toLowerCase();
      for (final original in rows) {
        if (identical(original, legacy)) continue;
        if (original['client_id'] == cid) continue;
        if ((original['server_id'] as num?) != null) continue;
        if ((original['nom'] ?? '').toString().trim().toLowerCase() != nom) {
          continue;
        }
        await local.upsertCourse({
          ...original,
          'server_id': sid,
          'owner_id': original['owner_id'] ?? AccountScope.currentOwnerId,
          'deleted': 0,
        });
        await local.deleteLocalCourse(cid);
        rows = await local.listAllCoursesRaw();
        break;
      }
    }
    // Preuves locales d'appartenance : sessions archivées et résumés locaux
    // du compte courant rattachés au cours (même si le cours temporaire
    // serveur a été purgé après confirmation).
    final coursSessions = <int>{};
    for (final s in await local.listLocalSessions()) {
      final cid = (s['course_server_id'] as num?)?.toInt();
      if (cid != null) coursSessions.add(cid);
    }
    final coursResumes = <int>{};
    try {
      for (final r in await PersonalContentStore.listSummaries()) {
        if (r.courseId != null) coursResumes.add(r.courseId!);
      }
    } catch (_) {}
    Set<int>? idsServeur;
    final autorises = <Map<String, dynamic>>[];
    for (final row in rows) {
      final rowOwner = row['owner_id']?.toString();
      final serverId = (row['server_id'] as num?)?.toInt();
      if (rowOwner == owner) {
        autorises.add(row);
        continue;
      }
      if (serverId != null &&
          (coursSessions.contains(serverId) ||
              coursResumes.contains(serverId))) {
        final copie = {...row, 'owner_id': owner};
        await local.upsertCourse(copie);
        autorises.add(copie);
        continue;
      }
      if (serverId != null && !kIsWeb) {
        // Mobile : fichier SQLite déjà propre au compte.
        final copie = {...row, 'owner_id': owner};
        await local.upsertCourse(copie);
        autorises.add(copie);
        continue;
      }
      if (serverId != null) {
        // Web : vérifier la propriété réelle côté serveur avant d'afficher.
        try {
          idsServeur ??= await _api.getMyPersonalCourseIds();
          if (idsServeur.contains(serverId)) {
            final copie = {...row, 'owner_id': owner};
            await local.upsertCourse(copie);
            autorises.add(copie);
          }
          // Absent du serveur (cours temporaire purgé après archivage) :
          // on ne marque PAS la ligne « foreign » de façon définitive ; elle
          // pourra être réclamée par une preuve locale ultérieure.
        } catch (_) {
          // Hors ligne : sans preuve, on n'expose pas une donnée incertaine.
        }
      }
    }
    return autorises;
  }

  Future<void> _migrerCoursServeurUneFois() async {
    if (await local.getState('migration_cours_serveur_v1') == '1') return;
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    try {
      final serveur = await _api.getCourses();
      if (AccountScope.currentOwnerId != owner) return;
      for (final item in serveur) {
        if (item['scope']?.toString() != 'personal') continue;
        final serverId = (item['id'] as num?)?.toInt();
        if (serverId == null) continue;
        final clientId = item['client_id']?.toString().isNotEmpty == true
            ? item['client_id'].toString()
            : 'legacy-$serverId';
        final existants = await listCoursesLocal();
        if (existants.any((c) =>
            c['client_id'] == clientId ||
            (c['server_id'] as num?)?.toInt() == serverId)) {
          continue;
        }
        await local.upsertCourse({
          'client_id': clientId,
          'server_id': serverId,
          'nom': item['nom'] ?? 'Cours personnel',
          'description': item['description'] ?? '',
          'scope': 'personal',
          'owner_id': owner,
          'updated_at':
              item['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          'dirty': 0,
          'deleted': 0,
        });
      }
      await local.setState('migration_cours_serveur_v1', '1');
    } catch (_) {
      // Hors ligne : nouvelle tentative au prochain lancement.
    }
  }

  Future<Map<String, dynamic>> createCourse({
    required String nom,
    String description = '',
  }) async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) {
      throw ApiException('Session expirée. Reconnectez-vous.',
          type: ApiExceptionType.unauthorized);
    }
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
      'owner_id': owner,
      'updated_at': maintenant,
      'dirty': 1,
      'deleted': 0,
    };
    // Ne jamais écrire si le compte a changé pendant l'opération.
    if (AccountScope.currentOwnerId != owner) {
      throw ApiException('Compte modifié pendant la création.',
          type: ApiExceptionType.unauthorized);
    }
    await local.upsertCourse(cours);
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
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    final maintenant = DateTime.now().toUtc().toIso8601String();
    final existants = await listCoursesLocal();
    final ancien = existants.firstWhere(
      (c) => c['client_id'] == clientId,
      orElse: () => <String, dynamic>{'client_id': clientId},
    );
    if (ancien['client_id'] == null) return;
    if (AccountScope.currentOwnerId != owner) return;
    await local.upsertCourse({
      ...ancien,
      'client_id': clientId,
      'nom': nom.trim(),
      'description': description.trim(),
      'owner_id': ancien['owner_id'] ?? owner,
      'updated_at': maintenant,
      'dirty': 0,
      'deleted': 0,
    });
  }

  Future<void> deleteCourse(String clientId) async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return;
    final autorises = await listCoursesLocal();
    if (!autorises.any((c) =>
        c['client_id']?.toString() == clientId &&
        c['owner_id']?.toString() == owner)) {
      return; // n'appartient pas au compte actif
    }
    if (AccountScope.currentOwnerId != owner) return;
    await local.deleteLocalCourse(clientId);
  }

  /// Détection locale, insensible à la casse, aux accents et aux espaces.
  Future<Map<String, dynamic>?> trouverDoublon(String nom,
      {String? exclureClientId}) async {
    final cible = _normaliser(nom);
    if (cible.isEmpty) return null;
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return null;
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

  /// Purge les anciennes opérations de synchronisation de cours : un cours
  /// personnel ne doit jamais être recréé sur le serveur.
  Future<void> sync() async {
    final operations = await local.pendingOperations();
    for (final operation in operations) {
      if (operation['entity'] == 'course') {
        await local.removeOperation(operation['id'] as int);
      }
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
