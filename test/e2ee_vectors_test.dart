import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_core.dart';

String hex(List<int> octets) =>
    octets.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final vectors = jsonDecode(
    File('test/fixtures/e2ee_vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final content = vectors['content'] as Map<String, dynamic>;
  final blob = Map<String, dynamic>.from(content['blob'] as Map);

  test('normalisation et formatage du secret', () {
    expect(normalizeRecoverySecret(vectors['recovery_secret'] as String),
        vectors['recovery_secret_normalized']);
    expect(formatRecoverySecret(vectors['recovery_secret'] as String),
        vectors['recovery_secret_formatted']);
    expect((vectors['recovery_secret_normalized'] as String).length, 32);
  });

  test('dérivation Argon2id identique à Python', () async {
    final kdf = vectors['kdf'] as Map<String, dynamic>;
    final kek = await deriveKek(
      vectors['recovery_secret'] as String,
      base64Decode(kdf['salt_b64'] as String),
      memoryKib: kdf['memory_kib'] as int,
      iterations: kdf['iterations'] as int,
      parallelism: kdf['parallelism'] as int,
    );
    expect(hex(kek), vectors['kek_hex']);
  });

  test('ouverture de l’enveloppe UMK', () async {
    final umk = await openKeyEnvelope(
      vectors['recovery_secret'] as String,
      Map<String, dynamic>.from(vectors['key_envelope'] as Map),
    );
    expect(hex(umk), vectors['umk_hex']);
  });

  test('preuve de possession identique à Python', () async {
    final umk = _fromHex(vectors['umk_hex'] as String);
    final hash = await Sha256().hash(
      utf8.encode('muhtasari-e2ee-verifier-v1|') + umk,
    );
    final hexHash =
        hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(hexHash, vectors['verifier_hash']);
  });

  test('preuve de rotation identique à Python', () async {
    final umk = _fromHex(vectors['umk_hex'] as String);
    final auth = await deriverRotationAuth(umk);
    expect(base64Encode(auth), vectors['rotation_auth_b64']);
    final hash = await Sha256().hash(auth);
    final hexHash =
        hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(hexHash, vectors['rotation_verifier_hash']);
  });

  test('déchiffrement d’un job IA éphémère (X25519)', () async {
    final job = vectors['job'] as Map<String, dynamic>;
    final seed = _fromHex(job['client_private_key_hex'] as String);
    final paire = await newX25519KeyPairFromSeed(seed);
    final clair = await decryptEphemeralJob(
      {
        'server_public_key': job['server_public_key_b64'],
        'nonce': job['nonce_b64'],
        'ciphertext': job['ciphertext_b64'],
      },
      paire,
      job['job_id'] as String,
    );
    expect(utf8.decode(clair), job['plaintext_utf8']);

    expect(
      () => decryptEphemeralJob(
        {
          'server_public_key': job['server_public_key_b64'],
          'nonce': job['nonce_b64'],
          'ciphertext': job['ciphertext_b64'],
        },
        paire,
        'autre-job-id',
      ),
      throwsA(isA<E2eeException>()),
    );
  });

  test('déchiffrement du blob de référence', () async {
    final umk = List<int>.from(_fromHex(vectors['umk_hex'] as String));
    final clair = await openBlob(blob, umk);
    expect(utf8.decode(clair), content['plaintext_utf8']);
  });

  test('chiffrement reproductible avec les nonces fixes', () async {
    final umk = _fromHex(vectors['umk_hex'] as String);
    final recree = await createBlob(
      plaintext: utf8.encode(content['plaintext_utf8'] as String),
      umk: umk,
      ownerPublicId: vectors['owner_public_id'] as String,
      kind: content['kind'] as String,
      contentId: content['content_id'] as String,
      keyVersion: 1,
      cek: _fromHex(content['cek_hex'] as String),
      nonce: base64Decode(content['nonce_b64'] as String),
      wrapNonce: base64Decode(content['wrap_nonce_b64'] as String),
    );
    expect(recree['ciphertext'], blob['ciphertext']);
    expect(recree['wrapped_cek'], blob['wrapped_cek']);
  });

  test('contenu altéré rejeté', () async {
    final altere = Map<String, dynamic>.from(blob);
    final octets = base64Decode(altere['ciphertext'] as String);
    octets[0] ^= 0x01;
    altere['ciphertext'] = base64Encode(octets);
    expect(
      () => openBlob(altere, _fromHex(vectors['umk_hex'] as String)),
      throwsA(isA<E2eeException>()),
    );
  });

  test('mauvaise clé rejetée', () async {
    expect(
      () => openBlob(blob, List<int>.filled(32, 0)),
      throwsA(isA<E2eeException>()),
    );
  });

  test('AAD altéré rejeté', () async {
    final altere = Map<String, dynamic>.from(blob);
    altere['kind'] = 'transcription';
    expect(
      () => openBlob(altere, _fromHex(vectors['umk_hex'] as String)),
      throwsA(isA<E2eeException>()),
    );
  });
}

List<int> _fromHex(String valeur) {
  final sortie = <int>[];
  for (var i = 0; i < valeur.length; i += 2) {
    sortie.add(int.parse(valeur.substring(i, i + 2), radix: 16));
  }
  return sortie;
}
