import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_core.dart';
import 'package:resume_plus_clean/services/storage_service.dart';

/// Gestion de l'enveloppe de clé E2EE (étape 2).
///
/// La clé maître (UMK) est générée sur l'appareil, emballée par la KEK dérivée
/// du secret de récupération, puis publiée. Le serveur ne voit que l'enveloppe.
class E2eeKeyService {
  E2eeKeyService({ApiService? api, StorageService? storage})
      : _api = api ?? ApiService(),
        _storage = storage ?? StorageService();

  final ApiService _api;
  final StorageService _storage;
  static const _umkKey = 'e2ee_umk_v1';
  static const _verifierPrefix = 'muhtasari-e2ee-verifier-v1|';

  Future<bool> estActiveSurServeur() async {
    final enveloppe = await _api.getKeyEnvelope();
    return enveloppe['exists'] == true;
  }

  Future<bool> aUneCleLocale() async {
    final valeur = await _storage.readSecure(_umkKey);
    return valeur != null && valeur.isNotEmpty;
  }

  Future<Map<String, dynamic>> activer(String secret) async {
    final umk = randomBytes(32);
    final enveloppe = await createKeyEnvelope(
      secret: secret,
      umk: umk,
      ownerPublicId: await _publicId(),
    );
    final verifier = await _verifier(umk);
    final rotationVerifier = await _rotationVerifier(umk);
    final publiee = await _api.putKeyEnvelope({
      ...enveloppe,
      'verifier_hash': verifier,
      'rotation_verifier_hash': rotationVerifier,
    });
    await _storage.writeSecure(_umkKey, base64Encode(umk));
    return publiee;
  }

  /// Rotation complète : preuve de l'ancienne UMK, rewrap de toutes les CEK,
  /// publication de la nouvelle enveloppe, stockage de la nouvelle UMK.
  Future<Map<String, dynamic>> rotationComplete(String secret) async {
    final ancienne = await umkLocale();
    if (ancienne == null) {
      throw ApiException(
        'Déverrouillez la clé actuelle avant la rotation.',
        type: ApiExceptionType.server,
      );
    }
    final serveur = await _api.getKeyEnvelope();
    if (serveur['exists'] != true) {
      throw ApiException('Aucune enveloppe à faire tourner',
          type: ApiExceptionType.server);
    }
    final version = (serveur['key_version'] as int?) ?? 1;
    final nouvelle = randomBytes(32);
    final nouvelleVersion = version + 1;

    final pull = await _api.pullEncryptedContents();
    final rewraps = <Map<String, dynamic>>[];
    for (final item in (pull['contents'] as List?) ?? []) {
      final contenu = Map<String, dynamic>.from(item as Map);
      if (contenu['deleted'] == true) continue;
      final contentId = contenu['content_id'] as String;
      final kind = contenu['kind'] as String;
      final contentVersion = contenu['key_version'] as int;
      final cek = await aesGcmDecrypt(
        base64Decode(contenu['wrapped_cek'] as String),
        ancienne,
        utf8.encode(aadWrap(contentId, kind, contentVersion)),
        base64Decode(contenu['wrap_nonce'] as String),
      );
      final nonce = randomBytes(12);
      final emballee = await aesGcmEncrypt(
        cek,
        nouvelle,
        utf8.encode(aadWrap(contentId, kind, contentVersion)),
        nonce,
      );
      rewraps.add({
        'content_id': contentId,
        'wrapped_cek': base64Encode(emballee),
        'wrap_nonce': base64Encode(nonce),
        'key_version': contentVersion,
      });
    }

    final enveloppe = await createKeyEnvelope(
      secret: secret,
      umk: nouvelle,
      ownerPublicId: await _publicId(),
      keyVersion: nouvelleVersion,
    );
    final proof = await deriverRotationAuth(ancienne);
    final resultat = await _api.rotateKeyEnvelope({
      'rotation_proof': base64Encode(proof),
      'new_envelope': {
        ...enveloppe,
        'verifier_hash': await _verifier(nouvelle),
        'rotation_verifier_hash': await _rotationVerifier(nouvelle),
      },
      'rewrapped_contents': rewraps,
    });
    await _storage.writeSecure(_umkKey, base64Encode(nouvelle));
    return resultat;
  }

  Future<String> _rotationVerifier(List<int> umk) async {
    final auth = await deriverRotationAuth(umk);
    final hash = await Sha256().hash(auth);
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Déverrouille l'UMK sur cet appareil avec le secret de récupération.
  Future<bool> deverrouiller(String secret) async {
    final enveloppe = await _api.getKeyEnvelope();
    if (enveloppe['exists'] != true) return false;
    final umk = await openKeyEnvelope(secret, enveloppe);
    final verifier = await _verifier(umk);
    if (verifier != enveloppe['verifier_hash']) {
      throw ApiException('Preuve de clé invalide',
          type: ApiExceptionType.server);
    }
    await _storage.writeSecure(_umkKey, base64Encode(umk));
    return true;
  }

  Future<List<int>?> umkLocale() async {
    final valeur = await _storage.readSecure(_umkKey);
    if (valeur == null || valeur.isEmpty) return null;
    return base64Decode(valeur);
  }

  Future<void> oublierCleLocale() => _storage.deleteSecure(_umkKey);

  Future<String> _publicId() async {
    final profil = await _api.getUserProfile();
    final id = profil['profile']?['public_id']?.toString();
    if (id == null || id.isEmpty) {
      throw ApiException('Identifiant public indisponible',
          type: ApiExceptionType.server);
    }
    return id;
  }

  Future<String> _verifier(List<int> umk) async {
    final hash = await Sha256().hash(
      utf8.encode(_verifierPrefix) + umk,
    );
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
