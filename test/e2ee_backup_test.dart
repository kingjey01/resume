import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/e2ee/backup_crypto.dart';

void main() {
  final umk = List<int>.generate(32, (i) => i);
  final sel = List<int>.generate(16, (i) => 0x10 + i);
  final nonce = List<int>.generate(12, (i) => 0x20 + i);
  final clair = utf8.encode('Sauvegarde personnelle — test');

  test('aller-retour de sauvegarde avec l’UMK', () async {
    final paquet = await chiffrerSauvegarde(
      clair, umk, sel, nonce: nonce);
    final dechiffre = await dechiffrerSauvegarde(paquet, umk, sel);
    expect(utf8.decode(dechiffre), 'Sauvegarde personnelle — test');
  });

  test('mauvaise UMK rejetée', () async {
    final paquet = await chiffrerSauvegarde(clair, umk, sel, nonce: nonce);
    final autre = List<int>.generate(32, (i) => 0x40 + i);
    expect(
      () => dechiffrerSauvegarde(paquet, autre, sel),
      throwsA(isA<Exception>()),
    );
  });

  test('sauvegarde altérée rejetée', () async {
    final paquet = await chiffrerSauvegarde(clair, umk, sel, nonce: nonce);
    paquet[paquet.length - 1] ^= 0x01;
    expect(
      () => dechiffrerSauvegarde(paquet, umk, sel),
      throwsA(isA<Exception>()),
    );
  });

  test('mauvais sel rejeté', () async {
    final paquet = await chiffrerSauvegarde(clair, umk, sel, nonce: nonce);
    final autreSel = List<int>.generate(16, (i) => 0x30 + i);
    expect(
      () => dechiffrerSauvegarde(paquet, umk, autreSel),
      throwsA(isA<Exception>()),
    );
  });
}
