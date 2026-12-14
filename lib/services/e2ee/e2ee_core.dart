import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Primitives E2EE Mutasari Plus — format v1.
///
/// Aucune dépendance à l'application : ce fichier est la référence Dart des
/// vecteurs communs et sera utilisé par le futur coffre local.
class E2eeException implements Exception {
  E2eeException(this.message);
  final String message;
  @override
  String toString() => 'E2eeException: $message';
}

const formatKey = 'muhtasari-e2ee-key-v1';
const formatContent = 'muhtasari-e2ee-content-v1';
const formatWrap = 'muhtasari-e2ee-wrap-v1';

const alphabetBase32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

const kdfDefaults = {
  'name': 'argon2id',
  'memory_kib': 65536,
  'iterations': 3,
  'parallelism': 1,
};

List<int> randomBytes(int length) {
  final random = Random.secure();
  return List<int>.generate(length, (_) => random.nextInt(256));
}

String _base32Encode(List<int> bytes) {
  final sortie = StringBuffer();
  var tampon = 0;
  var bits = 0;
  for (final octet in bytes) {
    tampon = (tampon << 8) | octet;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      sortie.write(alphabetBase32[(tampon >> bits) & 0x1f]);
    }
  }
  if (bits > 0) {
    sortie.write(alphabetBase32[(tampon << (5 - bits)) & 0x1f]);
  }
  return sortie.toString();
}

String generateRecoverySecret() {
  final encode = _base32Encode(randomBytes(20));
  return [
    for (var i = 0; i < 32; i += 4) encode.substring(i, i + 4),
  ].join('-');
}

String normalizeRecoverySecret(String secret) {
  final valeur = secret.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (valeur.length != 32 ||
      valeur.split('').any((c) => !alphabetBase32.contains(c))) {
    throw E2eeException('Secret de récupération invalide');
  }
  return valeur;
}

String formatRecoverySecret(String secret) {
  final valeur = normalizeRecoverySecret(secret);
  return [
    for (var i = 0; i < 32; i += 4) valeur.substring(i, i + 4),
  ].join('-');
}

Future<Uint8List> deriveKek(
  String secret,
  List<int> salt, {
  int memoryKib = 65536,
  int iterations = 3,
  int parallelism = 1,
}) async {
  if (salt.length < 16) {
    throw E2eeException('Sel Argon2id trop court');
  }
  final argon = Argon2id(
    memory: memoryKib,
    iterations: iterations,
    parallelism: parallelism,
    hashLength: 32,
  );
  final cle = await argon.deriveKey(
    secretKey: SecretKey(utf8.encode(normalizeRecoverySecret(secret))),
    nonce: salt,
  );
  return Uint8List.fromList(await cle.extractBytes());
}

String aadKey(String ownerPublicId, int keyVersion) =>
    '$formatKey|$ownerPublicId|$keyVersion';

String aadContent(String contentId, String kind, int keyVersion) =>
    '$formatContent|$contentId|$kind|$keyVersion';

String aadWrap(String contentId, String kind, int keyVersion) =>
    '$formatWrap|$contentId|$kind|$keyVersion';

/// Chiffre et concatène ciphertext || tag (format AES-GCM de Python).
Future<List<int>> deriverRotationAuth(List<int> umk) async {
  final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final cle = await hkdf.deriveKey(
    secretKey: SecretKey(umk),
    info: utf8.encode('muhtasari-e2ee-rotation-auth'),
  );
  return cle.extractBytes();
}

String aadJob(String jobId) => 'muhtasari-e2ee-job-v1|$jobId';

Future<SimpleKeyPair> newX25519KeyPairFromSeed(List<int> seed) =>
    X25519().newKeyPairFromSeed(seed);

Future<Uint8List> decryptEphemeralJob(
  Map<String, dynamic> resultat,
  SimpleKeyPair clientKeyPair,
  String jobId,
) async {
  final remote = SimplePublicKey(
    base64Decode(resultat['server_public_key'] as String),
    type: KeyPairType.x25519,
  );
  final partage = await X25519().sharedSecretKey(
    keyPair: clientKeyPair,
    remotePublicKey: remote,
  );
  final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final cle = await hkdf.deriveKey(
    secretKey: partage,
    info: utf8.encode('muhtasari-e2ee-job-hkdf'),
  );
  return aesGcmDecrypt(
    base64Decode(resultat['ciphertext'] as String),
    await cle.extractBytes(),
    utf8.encode(aadJob(jobId)),
    base64Decode(resultat['nonce'] as String),
  );
}

Future<Uint8List> aesGcmEncrypt(
  List<int> plaintext,
  List<int> key,
  List<int> aad,
  List<int> nonce,
) async {
  final boite = await AesGcm.with256bits().encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: nonce,
    aad: aad,
  );
  return Uint8List.fromList([...boite.cipherText, ...boite.mac.bytes]);
}

Future<Uint8List> aesGcmDecrypt(
  List<int> paquet,
  List<int> key,
  List<int> aad,
  List<int> nonce,
) async {
  if (paquet.length < 16) {
    throw E2eeException('Contenu chiffré trop court');
  }
  final cipher = paquet.sublist(0, paquet.length - 16);
  final tag = paquet.sublist(paquet.length - 16);
  try {
    final clair = await AesGcm.with256bits().decrypt(
      SecretBox(cipher, nonce: nonce, mac: Mac(tag)),
      secretKey: SecretKey(key),
      aad: aad,
    );
    return Uint8List.fromList(clair);
  } catch (_) {
    throw E2eeException('Contenu altéré ou clé invalide');
  }
}

Future<Map<String, dynamic>> createKeyEnvelope({
  required String secret,
  required List<int> umk,
  required String ownerPublicId,
  int keyVersion = 1,
  List<int>? salt,
  List<int>? wrapNonce,
  Map<String, dynamic>? kdf,
}) async {
  final parametres = Map<String, dynamic>.from(kdf ?? kdfDefaults);
  final sel = salt ?? randomBytes(16);
  final nonce = wrapNonce ?? randomBytes(12);
  final kek = await deriveKek(
    secret,
    sel,
    memoryKib: parametres['memory_kib'] as int,
    iterations: parametres['iterations'] as int,
    parallelism: parametres['parallelism'] as int,
  );
  final emballe = await aesGcmEncrypt(
    umk,
    kek,
    utf8.encode(aadKey(ownerPublicId, keyVersion)),
    nonce,
  );
  return {
    'format': formatKey,
    'owner_public_id': ownerPublicId,
    'key_version': keyVersion,
    'kdf': {
      ...parametres,
      'salt': base64Encode(sel),
    },
    'wrapped_umk': base64Encode(emballe),
    'wrap_nonce': base64Encode(nonce),
  };
}

Future<Uint8List> openKeyEnvelope(
  String secret,
  Map<String, dynamic> enveloppe,
) async {
  if (enveloppe['format'] != formatKey) {
    throw E2eeException('Format d’enveloppe inconnu');
  }
  final kdf = Map<String, dynamic>.from(enveloppe['kdf'] as Map);
  final sel = base64Decode(kdf['salt'] as String);
  final kek = await deriveKek(
    secret,
    sel,
    memoryKib: kdf['memory_kib'] as int,
    iterations: kdf['iterations'] as int,
    parallelism: kdf['parallelism'] as int,
  );
  return aesGcmDecrypt(
    base64Decode(enveloppe['wrapped_umk'] as String),
    kek,
    utf8.encode(aadKey(
      enveloppe['owner_public_id'] as String,
      enveloppe['key_version'] as int,
    )),
    base64Decode(enveloppe['wrap_nonce'] as String),
  );
}

Future<Map<String, dynamic>> createBlob({
  required List<int> plaintext,
  required List<int> umk,
  required String ownerPublicId,
  required String kind,
  String? contentId,
  int keyVersion = 1,
  List<int>? cek,
  List<int>? nonce,
  List<int>? wrapNonce,
}) async {
  if (!const ['summary', 'transcription', 'exercise', 'attempt']
      .contains(kind)) {
    throw E2eeException('Type de contenu inconnu');
  }
  final id = contentId ?? _uuid();
  final cle = cek ?? randomBytes(32);
  final nonceChiffrement = nonce ?? randomBytes(12);
  final chiffre = await aesGcmEncrypt(
    plaintext,
    cle,
    utf8.encode(aadContent(id, kind, keyVersion)),
    nonceChiffrement,
  );
  final nonceEmballage = wrapNonce ?? randomBytes(12);
  final cekEmballee = await aesGcmEncrypt(
    cle,
    umk,
    utf8.encode(aadWrap(id, kind, keyVersion)),
    nonceEmballage,
  );
  return {
    'format': formatContent,
    'content_id': id,
    'kind': kind,
    'owner_public_id': ownerPublicId,
    'key_version': keyVersion,
    'nonce': base64Encode(nonceChiffrement),
    'ciphertext': base64Encode(chiffre),
    'wrapped_cek': base64Encode(cekEmballee),
    'wrap_nonce': base64Encode(nonceEmballage),
  };
}

Future<Uint8List> openBlob(Map<String, dynamic> blob, List<int> umk) async {
  if (blob['format'] != formatContent) {
    throw E2eeException('Format de contenu inconnu');
  }
  final id = blob['content_id'] as String;
  final kind = blob['kind'] as String;
  final version = blob['key_version'] as int;
  final cek = await aesGcmDecrypt(
    base64Decode(blob['wrapped_cek'] as String),
    umk,
    utf8.encode(aadWrap(id, kind, version)),
    base64Decode(blob['wrap_nonce'] as String),
  );
  return aesGcmDecrypt(
    base64Decode(blob['ciphertext'] as String),
    cek,
    utf8.encode(aadContent(id, kind, version)),
    base64Decode(blob['nonce'] as String),
  );
}

String _uuid() {
  final octets = randomBytes(16);
  octets[6] = (octets[6] & 0x0f) | 0x40;
  octets[8] = (octets[8] & 0x3f) | 0x80;
  final hex = octets.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
