import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/audio_mime.dart';

/// Tâche 79 — le type MIME réel décide de la lecture sur Safari.
///
/// Un fichier `.aac` peut contenir du MP4/AAC : annoncer `audio/aac` fait
/// échouer `HTMLAudioElement` (`NotSupportedError` / `WebAudioError Code 4`).
void main() {
  Uint8List octetsAvec(List<int> prefixe) {
    final octets = Uint8List(32);
    for (var i = 0; i < prefixe.length; i++) {
      octets[i] = prefixe[i];
    }
    return octets;
  }

  group('extensionAudioDepuisContenu', () {
    test('MP4 / M4A reconnu par ftyp', () {
      // ....ftyp
      final octets = octetsAvec([0, 0, 0, 0, 0x66, 0x74, 0x79, 0x70]);
      expect(extensionAudioDepuisContenu(octets), 'm4a');
    });

    test('WAV reconnu par RIFF', () {
      final octets = octetsAvec([0x52, 0x49, 0x46, 0x46]);
      expect(extensionAudioDepuisContenu(octets), 'wav');
    });

    test('MP3 reconnu par ID3', () {
      final octets = octetsAvec([0x49, 0x44, 0x33]);
      expect(extensionAudioDepuisContenu(octets), 'mp3');
    });

    test('AAC ADTS reconnu par sa trame', () {
      final octets = octetsAvec([0xFF, 0xF1]);
      expect(extensionAudioDepuisContenu(octets), 'aac');
    });

    test('WebM reconnu par la signature EBML', () {
      final octets = octetsAvec([0x1A, 0x45, 0xDF, 0xA3]);
      expect(extensionAudioDepuisContenu(octets), 'webm');
    });
  });

  group('mimeAudioEffectif', () {
    test('un .aac qui contient du MP4 est annoncé audio/mp4', () {
      final octets = octetsAvec([0, 0, 0, 0, 0x66, 0x74, 0x79, 0x70]);
      expect(mimeAudioEffectif(octets, 'audio/aac'), 'audio/mp4');
    });

    test('le type déclaré reste utilisé si le contenu est inconnu', () {
      final octets = octetsAvec([1, 2, 3, 4]);
      expect(mimeAudioEffectif(octets, 'audio/mpeg'), 'audio/mpeg');
    });

    test('un type M4A non standard est normalisé', () {
      final octets = octetsAvec([1, 2, 3, 4]);
      expect(mimeAudioEffectif(octets, 'audio/x-m4a'), 'audio/mp4');
    });
  });

  group('extensionAudioDepuisMime', () {
    test('audio/mp4 → m4a', () {
      expect(extensionAudioDepuisMime('audio/mp4'), 'm4a');
    });

    test('audio/mpeg → mp3', () {
      expect(extensionAudioDepuisMime('audio/mpeg'), 'mp3');
    });

    test('un MIME inconnu retombe sur m4a (extension lisible par AVPlayer)', () {
      expect(extensionAudioDepuisMime('application/octet-stream'), 'm4a');
    });
  });

  test('le message AAC ADTS est explicite et propose M4A/MP3', () {
    expect(messageAudioNonCompatible, contains('pas compatible'));
    expect(messageAudioNonCompatible, contains('M4A'));
    expect(messageAudioNonCompatible, contains('MP3'));
    // Aucun code technique dans le message utilisateur.
    expect(messageAudioNonCompatible, isNot(contains('Code')));
    expect(messageAudioNonCompatible, isNot(contains('ADTS')));
  });
}
