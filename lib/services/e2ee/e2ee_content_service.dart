import 'dart:convert';

import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_core.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_key_service.dart';
import 'package:resume_plus_clean/utils/text_normalize.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;

/// Blobs E2EE personnels : chiffrement local, stockage SQLite, synchronisation.
///
/// Le serveur ne reçoit que le blob chiffré. Toute lecture passe par l'UMK
/// déverrouillée sur l'appareil.
class E2eeContentService {
  E2eeContentService({ApiService? api, E2eeKeyService? keys})
      : _api = api ?? ApiService(),
        _keys = keys ?? E2eeKeyService();

  final ApiService _api;
  final E2eeKeyService _keys;
  static const _syncKey = 'last_e2ee_content_sync';
  bool _syncing = false;

  Future<String> sauvegarder({
    required String kind,
    required String plaintext,
    String? contentId,
  }) async {
    final umk = await _keys.umkLocale();
    if (umk == null) {
      throw ApiException(
        'Déverrouillez le chiffrement de bout en bout avant d’enregistrer.',
        type: ApiExceptionType.server,
      );
    }
    final existant = contentId == null
        ? null
        : (await local.listE2eeContents())
            .cast<Map<String, dynamic>?>()
            .firstWhere((c) => c?['content_id'] == contentId,
                orElse: () => null);
    final version =
        existant == null ? 1 : (existant['key_version'] as int? ?? 1) + 1;
    final blob = await createBlob(
      plaintext: utf8.encode(plaintext),
      umk: umk,
      ownerPublicId: await _ownerPublicId(),
      kind: kind,
      contentId: contentId,
      keyVersion: version,
    );
    await local.upsertE2eeContent({
      'content_id': blob['content_id'],
      'kind': kind,
      'key_version': version,
      'blob': jsonEncode(blob),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'dirty': 1,
      'deleted': 0,
    });
    await sync();
    return blob['content_id'] as String;
  }

  Future<List<Map<String, dynamic>>> lister({String? kind}) async {
    await sync();
    final umk = await _keys.umkLocale();
    if (umk == null) return [];
    final sortie = <Map<String, dynamic>>[];
    for (final ligne in await local.listE2eeContents()) {
      if (kind != null && ligne['kind'] != kind) continue;
      try {
        final blob =
            jsonDecode(ligne['blob'] as String) as Map<String, dynamic>;
        final clair = await openBlob(blob, umk);
        sortie.add({
          'content_id': ligne['content_id'],
          'kind': ligne['kind'],
          'key_version': ligne['key_version'],
          'plaintext': utf8.decode(clair),
          'updated_at': ligne['updated_at'],
        });
      } catch (_) {
        // Blob altéré ou clé différente : on ne l'expose pas.
      }
    }
    return sortie;
  }

  Future<String?> lire(String contentId) async {
    final umk = await _keys.umkLocale();
    if (umk == null) return null;
    final lignes = await local.listE2eeContents();
    for (final ligne in lignes) {
      if (ligne['content_id'] != contentId) continue;
      final blob = jsonDecode(ligne['blob'] as String) as Map<String, dynamic>;
      return utf8.decode(await openBlob(blob, umk));
    }
    return null;
  }

  Future<void> supprimer(String contentId) async {
    final lignes = await local.listE2eeContents();
    Map<String, dynamic>? ligne;
    for (final c in lignes) {
      if (c['content_id'] == contentId) ligne = c;
    }
    if (ligne == null) return;
    final blob = jsonDecode(ligne['blob'] as String) as Map<String, dynamic>;
    await local.markE2eeDeleted(contentId);
    await _api.pushEncryptedContents([
      {
        'action': 'delete',
        'content_id': contentId,
        'kind': blob['kind'],
        'key_version': blob['key_version'],
      }
    ]);
    await local.deleteE2eeLocal(contentId);
  }

  Future<void> sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final sales = await local.listDirtyE2eeContents();
      if (sales.isNotEmpty) {
        final operations = <Map<String, dynamic>>[];
        for (final ligne in sales) {
          final blob =
              jsonDecode(ligne['blob'] as String) as Map<String, dynamic>;
          if (ligne['deleted'] == 1) {
            operations.add({
              'action': 'delete',
              'content_id': ligne['content_id'],
              'kind': ligne['kind'],
              'key_version': ligne['key_version'],
            });
          } else {
            operations.add({
              'action': 'upsert',
              'content_id': blob['content_id'],
              'kind': blob['kind'],
              'format': blob['format'],
              'key_version': blob['key_version'],
              'nonce': blob['nonce'],
              'ciphertext': blob['ciphertext'],
              'wrapped_cek': blob['wrapped_cek'],
              'wrap_nonce': blob['wrap_nonce'],
            });
          }
        }
        final reponse = await _api.pushEncryptedContents(operations);
        final resultats = (reponse['results'] as List?) ?? [];
        for (var i = 0; i < resultats.length && i < sales.length; i++) {
          final resultat = resultats[i] as Map<String, dynamic>;
          final ligne = sales[i];
          if (resultat['status'] == 'applied') {
            if (ligne['deleted'] == 1) {
              await local.deleteE2eeLocal(ligne['content_id'] as String);
            } else {
              await local.clearE2eeDirty(ligne['content_id'] as String);
            }
          } else if (resultat['status'] == 'conflict' &&
              resultat['content'] != null) {
            final serveur =
                Map<String, dynamic>.from(resultat['content'] as Map);
            await local.saveE2eeConflict({
              'content_id': ligne['content_id'],
              'kind': ligne['kind'],
              'local_blob': ligne['blob'],
              'server_blob': jsonEncode(serveur),
              'created_at': DateTime.now().toUtc().toIso8601String(),
            });
          }
        }
      }

      final depuis = await local.getState(_syncKey);
      final pull = await _api.pullEncryptedContents(since: depuis);
      final locaux = await local.listE2eeContents();
      for (final item in (pull['contents'] as List?) ?? []) {
        final serveur = Map<String, dynamic>.from(item as Map);
        final id = serveur['content_id'] as String;
        Map<String, dynamic>? localLigne;
        for (final c in locaux) {
          if (c['content_id'] == id) localLigne = c;
        }
        if (localLigne != null &&
            localLigne['dirty'] == 1 &&
            localLigne['deleted'] != 1 &&
            localLigne['blob'] != null &&
            _blobDifferent(localLigne['blob'] as String, serveur)) {
          await local.saveE2eeConflict({
            'content_id': id,
            'kind': serveur['kind'],
            'local_blob': localLigne['blob'],
            'server_blob': jsonEncode(serveur),
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        } else {
          await _appliquerServeur(serveur);
        }
      }
      final serverTime = pull['server_time']?.toString();
      if (serverTime != null) await local.setState(_syncKey, serverTime);
    } catch (_) {
      // Hors ligne : la file reste en attente.
    } finally {
      _syncing = false;
    }
  }

  bool _blobDifferent(String localJson, Map<String, dynamic> serveur) {
    try {
      final local = jsonDecode(localJson) as Map<String, dynamic>;
      return local['ciphertext'] != serveur['ciphertext'] ||
          local['key_version'] != serveur['key_version'];
    } catch (_) {
      return true;
    }
  }

  Future<List<Map<String, dynamic>>> rechercher(String requete,
      {String? kind}) async {
    final cible = normaliserRecherche(requete);
    if (cible.isEmpty) return [];
    final documents = await lister(kind: kind);
    return documents
        .where((d) =>
            normaliserRecherche(d['plaintext'] as String).contains(cible))
        .toList();
  }

  Future<List<Map<String, dynamic>>> listerConflits() =>
      local.listE2eeConflicts();

  /// Résolution explicite : garder la version locale (renvoyée au serveur avec
  /// une version supérieure) ou accepter la version serveur.
  Future<void> resoudreConflit(String contentId,
      {required bool garderLocal}) async {
    final conflits = await local.listE2eeConflicts();
    Map<String, dynamic>? conflit;
    for (final c in conflits) {
      if (c['content_id'] == contentId) conflit = c;
    }
    if (conflit == null) return;

    if (!garderLocal) {
      final serveur =
          jsonDecode(conflit['server_blob'] as String) as Map<String, dynamic>;
      await _appliquerServeur(serveur);
      await local.deleteE2eeConflict(contentId);
      return;
    }

    final umk = await _keys.umkLocale();
    if (umk == null) {
      throw ApiException('Déverrouillez le chiffrement avant de résoudre.',
          type: ApiExceptionType.server);
    }
    final localBlob =
        jsonDecode(conflit['local_blob'] as String) as Map<String, dynamic>;
    final serveur =
        jsonDecode(conflit['server_blob'] as String) as Map<String, dynamic>;
    final clair = await openBlob(localBlob, umk);
    final nouvelleVersion = ((serveur['key_version'] as int?) ?? 1) + 1;
    final nouveauBlob = await createBlob(
      plaintext: clair,
      umk: umk,
      ownerPublicId: await _ownerPublicId(),
      kind: localBlob['kind'] as String,
      contentId: contentId,
      keyVersion: nouvelleVersion,
    );
    await local.upsertE2eeContent({
      'content_id': contentId,
      'kind': nouveauBlob['kind'],
      'key_version': nouvelleVersion,
      'blob': jsonEncode(nouveauBlob),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'dirty': 1,
      'deleted': 0,
    });
    await local.deleteE2eeConflict(contentId);
    await sync();
  }

  Future<void> _appliquerServeur(Map<String, dynamic> serveur) async {
    final id = serveur['content_id'] as String;
    if (serveur['deleted'] == true) {
      await local.deleteE2eeLocal(id);
      return;
    }
    final blob = {
      'format': serveur['format'],
      'content_id': id,
      'kind': serveur['kind'],
      'owner_public_id': await _ownerPublicId(),
      'key_version': serveur['key_version'],
      'nonce': serveur['nonce'],
      'ciphertext': serveur['ciphertext'],
      'wrapped_cek': serveur['wrapped_cek'],
      'wrap_nonce': serveur['wrap_nonce'],
    };
    await local.upsertE2eeContent({
      'content_id': id,
      'kind': serveur['kind'],
      'key_version': serveur['key_version'],
      'blob': jsonEncode(blob),
      'updated_at': serveur['updated_at'],
      'dirty': 0,
      'deleted': 0,
    });
  }

  Future<String> _ownerPublicId() async {
    final profil = await _api.getUserProfile();
    final id = profil['profile']?['public_id']?.toString();
    if (id == null || id.isEmpty) {
      throw ApiException('Identifiant public indisponible',
          type: ApiExceptionType.server);
    }
    return id;
  }
}
