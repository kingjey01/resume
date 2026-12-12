import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_core.dart';

/// Sauvegarde chiffrée dérivée de l'UMK (et non du code de récupération).
///
/// La clé de sauvegarde est dérivée par HKDF-SHA256 à partir de l'UMK déjà
/// déverrouillée. Une rotation du code de récupération ne casse donc plus les
/// sauvegardes existantes.
const formatBackup = 'muhtasari-e2ee-backup-v1';

String aadBackup(int version) => '$formatBackup|$version';

Future<List<int>> deriverCleSauvegarde(List<int> umk, List<int> sel) async {
  final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final cle = await hkdf.deriveKey(
    secretKey: SecretKey(umk),
    nonce: sel,
    info: utf8.encode('muhtasari-e2ee-backup-hkdf'),
  );
  return cle.extractBytes();
}

Future<Uint8List> chiffrerSauvegarde(
  List<int> clair,
  List<int> umk,
  List<int> sel, {
  List<int>? nonce,
  int version = 1,
}) async {
  final nonceChiffrement = nonce ?? randomBytes(12);
  final cle = await deriverCleSauvegarde(umk, sel);
  final boite = await AesGcm.with256bits().encrypt(
    clair,
    secretKey: SecretKey(cle),
    nonce: nonceChiffrement,
    aad: utf8.encode(aadBackup(version)),
  );
  return Uint8List.fromList([
    ...nonceChiffrement,
    ...boite.mac.bytes,
    ...boite.cipherText,
  ]);
}

Future<Uint8List> dechiffrerSauvegarde(
  List<int> paquet,
  List<int> umk,
  List<int> sel, {
  int version = 1,
}) async {
  if (paquet.length < 28) {
    throw E2eeException('Sauvegarde corrompue');
  }
  final nonce = paquet.sublist(0, 12);
  final mac = paquet.sublist(12, 28);
  final cipher = paquet.sublist(28);
  final cle = await deriverCleSauvegarde(umk, sel);
  final clair = await AesGcm.with256bits().decrypt(
    SecretBox(cipher, nonce: nonce, mac: Mac(mac)),
    secretKey: SecretKey(cle),
    aad: utf8.encode(aadBackup(version)),
  );
  return Uint8List.fromList(clair);
}
