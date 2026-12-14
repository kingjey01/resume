import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/e2ee/backup_crypto.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_core.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_key_service.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;

/// Sauvegarde distante chiffrée côté application.
///
/// La clé est dérivée de l'UMK (HKDF-SHA256), pas du code de récupération :
/// une rotation du code ne rend donc pas les sauvegardes illisibles. Le
/// serveur ne reçoit que le sel, le chiffré et son empreinte.
class BackupService {
  BackupService({ApiService? api, E2eeKeyService? keys})
      : _api = api ?? ApiService(),
        _keys = keys ?? E2eeKeyService();

  final ApiService _api;
  final E2eeKeyService _keys;

  Future<void> sauvegarder() async {
    final umk = await _keys.umkLocale();
    if (umk == null) {
      throw ApiException(
        'Déverrouillez le chiffrement de bout en bout avant de sauvegarder.',
        type: ApiExceptionType.server,
      );
    }
    final cours = await local.listCourses();
    final contenus = await local.listE2eeContents();
    final resumes = await local.listPersonalSummaries();
    final exercices = await local.listPersonalExercises();
    final tentatives = await local.listPersonalAttempts();
    final refs = await local.listPersonalRefs();
    final clair = utf8.encode(jsonEncode({
      'version': 2,
      'saved_at': DateTime.now().toUtc().toIso8601String(),
      'courses': cours,
      // Relations universitaires/filières/promotions personnelles.
      'personal_refs': refs,
      'personal_summaries': resumes,
      'personal_exercises': exercices,
      'personal_attempts': tentatives,
      // Blobs déjà chiffrés (résumés, transcriptions, QCM, tentatives).
      'e2ee_contents': contenus,
    }));

    final sel = randomBytes(16);
    final paquet = await chiffrerSauvegarde(clair, umk, sel);
    final empreinte = await Sha256().hash(paquet);

    await _api.uploadBackup(
      ciphertext: base64Encode(paquet),
      salt: base64Encode(sel),
      sha256: empreinte.bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(),
      version: 1,
    );
  }

  Future<int> restaurer({String? code}) async {
    var umk = await _keys.umkLocale();
    if (umk == null && code != null && code.trim().isNotEmpty) {
      await _keys.deverrouiller(code.trim());
      umk = await _keys.umkLocale();
    }
    if (umk == null) {
      throw ApiException(
        'Déverrouillez le chiffrement avant de restaurer.',
        type: ApiExceptionType.server,
      );
    }

    final sauvegarde = await _api.getBackup();
    if (sauvegarde == null || sauvegarde['exists'] != true) {
      throw ApiException('Aucune sauvegarde trouvée pour ce compte',
          type: ApiExceptionType.server);
    }
    final paquet = base64Decode(sauvegarde['ciphertext'] as String);
    final sel = base64Decode(sauvegarde['salt'] as String);
    final clair = await dechiffrerSauvegarde(
      Uint8List.fromList(paquet),
      umk,
      sel,
    );
    final contenu = jsonDecode(utf8.decode(clair)) as Map<String, dynamic>;
    final cours = (contenu['courses'] as List?) ?? [];
    for (final item in cours) {
      await local.upsertCourse(Map<String, dynamic>.from(item as Map));
    }
    final blobs = (contenu['e2ee_contents'] as List?) ?? [];
    for (final item in blobs) {
      await local.upsertE2eeContent(Map<String, dynamic>.from(item as Map));
    }
    final refs = (contenu['personal_refs'] as List?) ?? [];
    for (final item in refs) {
      await local.upsertPersonalRef(Map<String, dynamic>.from(item as Map));
    }
    final resumes = (contenu['personal_summaries'] as List?) ?? [];
    for (final item in resumes) {
      await local.upsertPersonalSummary(Map<String, dynamic>.from(item as Map));
    }
    final exercices = (contenu['personal_exercises'] as List?) ?? [];
    for (final item in exercices) {
      await local
          .upsertPersonalExercise(Map<String, dynamic>.from(item as Map));
    }
    final tentatives = (contenu['personal_attempts'] as List?) ?? [];
    for (final item in tentatives) {
      await local.upsertPersonalAttempt(Map<String, dynamic>.from(item as Map));
    }
    return cours.length +
        blobs.length +
        refs.length +
        resumes.length +
        exercices.length +
        tentatives.length;
  }
}
