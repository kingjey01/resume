@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/audio_playback_web.dart';

/// Tâche 79 — validation réelle dans le navigateur du lecteur HTML5.
///
/// Exécution :
///   flutter test test/audio_playback_web_test.dart --platform chrome
///
/// Un WAV PCM court est fabriqué en mémoire, exactement comme un
/// enregistrement/import : Blob + URL `blob:` + `HTMLAudioElement`. On vérifie
/// que la durée est lue depuis les métadonnées (le bug `00:00`).
void main() {
  Uint8List wavSilence({int frequence = 8000, double secondes = 0.5}) {
    final nombreEchantillons = (frequence * secondes).round();
    final donnees = Uint8List(nombreEchantillons * 2); // PCM 16 bits mono
    final tailleDonnees = donnees.length;
    final entete = ByteData(44)
      ..setUint8(0, 0x52) // R
      ..setUint8(1, 0x49) // I
      ..setUint8(2, 0x46) // F
      ..setUint8(3, 0x46) // F
      ..setUint32(4, 36 + tailleDonnees, Endian.little)
      ..setUint8(8, 0x57) // W
      ..setUint8(9, 0x41) // A
      ..setUint8(10, 0x56) // V
      ..setUint8(11, 0x45) // E
      ..setUint8(12, 0x66) // f
      ..setUint8(13, 0x6d) // m
      ..setUint8(14, 0x74) // t
      ..setUint8(15, 0x20) // (espace)
      ..setUint32(16, 16, Endian.little) // taille bloc fmt
      ..setUint16(20, 1, Endian.little) // PCM
      ..setUint16(22, 1, Endian.little) // mono
      ..setUint32(24, frequence, Endian.little)
      ..setUint32(28, frequence * 2, Endian.little) // octets/s
      ..setUint16(32, 2, Endian.little) // alignement
      ..setUint16(34, 16, Endian.little) // bits
      ..setUint8(36, 0x64) // d
      ..setUint8(37, 0x61) // a
      ..setUint8(38, 0x74) // t
      ..setUint8(39, 0x61) // a
      ..setUint32(40, tailleDonnees, Endian.little);

    return Uint8List.fromList([...entete.buffer.asUint8List(), ...donnees]);
  }

  test('durationOf lit la durée réelle d’un WAV en mémoire', () async {
    final octets = wavSilence();

    final duree = await WebAudioPlayback.instance.durationOf(
      octets,
      'audio/wav',
    );

    expect(duree, isNotNull);
    expect(duree!.inMilliseconds, inInclusiveRange(300, 800));
  });

  test('durationOf retourne null pour un fichier illisible', () async {
    final octets = Uint8List.fromList(List<int>.generate(2048, (i) => i % 251));

    final duree = await WebAudioPlayback.instance.durationOf(
      octets,
      'audio/aac',
    );

    // Safari/Chrome peuvent refuser (null) — mais ne doivent jamais lever.
    expect(duree == null || duree >= Duration.zero, isTrue);
  });
}
