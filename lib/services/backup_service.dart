import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;

/// Sauvegarde distante chiffrée côté application.
///
/// La clé AES-256 est dérivée du code de récupération personnel par PBKDF2.
/// Le serveur reçoit uniquement le sel, le chiffré et son empreinte : il ne
/// peut jamais lire les cours, résumés ou transcriptions.
class BackupService {
  BackupService({ApiService? api}) : _api = api ?? ApiService();

  final ApiService _api;
  static const _iterations = 120000;

  Future<SecretKey> _cle(String code, List<int> sel) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    );
    return pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(code.trim().toUpperCase())),
      nonce: sel,
    );
  }

  Future<void> sauvegarder(String code) async {
    final cours = await local.listCourses();
    final clair = utf8.encode(jsonEncode({
      'version': 1,
      'saved_at': DateTime.now().toUtc().toIso8601String(),
      'courses': cours,
    }));

    final sel = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final nonce = List<int>.generate(12, (_) => Random.secure().nextInt(256));
    final boite = await AesGcm.with256bits().encrypt(
      clair,
      secretKey: await _cle(code, sel),
      nonce: nonce,
    );
    final paquet = Uint8List.fromList([
      ...nonce,
      ...boite.mac.bytes,
      ...boite.cipherText,
    ]);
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

  Future<int> restaurer(String code) async {
    final sauvegarde = await _api.getBackup();
    if (sauvegarde == null || sauvegarde['exists'] != true) {
      throw ApiException('Aucune sauvegarde trouvée pour ce compte',
          type: ApiExceptionType.server);
    }
    final paquet = base64Decode(sauvegarde['ciphertext'] as String);
    final sel = base64Decode(sauvegarde['salt'] as String);
    if (paquet.length < 28) {
      throw ApiException('Sauvegarde corrompue', type: ApiExceptionType.server);
    }
    final nonce = paquet.sublist(0, 12);
    final mac = paquet.sublist(12, 28);
    final cipher = paquet.sublist(28);

    final clair = await AesGcm.with256bits().decrypt(
      SecretBox(cipher, nonce: nonce, mac: Mac(mac)),
      secretKey: await _cle(code, sel),
    );
    final contenu = jsonDecode(utf8.decode(clair)) as Map<String, dynamic>;
    final cours = (contenu['courses'] as List?) ?? [];
    for (final item in cours) {
      await local.upsertCourse(Map<String, dynamic>.from(item as Map));
    }
    return cours.length;
  }
}
