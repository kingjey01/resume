import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/audio_file_validator.dart';

Uint8List _u(List<int> b) => Uint8List.fromList(b);

Uint8List _isoVideo() {
  final ftyp = [
    0,
    0,
    0,
    0x18,
    ...'ftypisom'.codeUnits,
    0,
    0,
    2,
    0,
    ...'isom'.codeUnits,
    ...'mp42'.codeUnits
  ];
  final hdlr = [
    0,
    0,
    0,
    0x21,
    ...'hdlr'.codeUnits,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    ...'vide'.codeUnits,
    ...List.filled(13, 0)
  ];
  return _u([...ftyp, ...hdlr]);
}

Uint8List _isoAudio() {
  final ftyp = [...'ftypM4A '.codeUnits];
  final hdlr = [
    ...'hdlr'.codeUnits,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    ...'soun'.codeUnits,
    ...List.filled(13, 0)
  ];
  return _u([
    0,
    0,
    0,
    0x18,
    ...ftyp,
    0,
    0,
    0,
    0,
    ...'M4A '.codeUnits,
    ...'mp42'.codeUnits,
    ...hdlr
  ]);
}

void main() {
  test('MP3, WAV, M4A et WebM audio acceptés', () {
    expect(
        validateAudioFileForImport(_u([0x49, 0x44, 0x33, 0, 0, 0]), 'cours.mp3')
            .accepted,
        isTrue);
    expect(
        validateAudioFileForImport(
                _u([
                  ...'RIFF'.codeUnits,
                  0,
                  0,
                  0,
                  0,
                  ...'WAVE'.codeUnits,
                  0,
                  0
                ]),
                'cours.wav')
            .accepted,
        isTrue);
    expect(
        validateAudioFileForImport(_isoAudio(), 'cours.m4a').accepted, isTrue);
    final webmAudio = _u([0x1A, 0x45, 0xDF, 0xA3, 0, 0, ...'A_OPUS'.codeUnits]);
    expect(
        validateAudioFileForImport(webmAudio, 'cours.webm').accepted, isTrue);
  });

  test('MP4/MOV vidéo et conteneurs vidéo refusés', () {
    for (final nom in ['film.mp4', 'film.mov', 'film.avi', 'film.mkv']) {
      final r = validateAudioFileForImport(_isoVideo(), nom);
      expect(r.accepted, isFalse, reason: nom);
      expect(r.isVideo, isTrue, reason: nom);
    }
    final avi = _u([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'AVI '.codeUnits]);
    expect(validateAudioFileForImport(avi, 'film.avi').isVideo, isTrue);
    final webmVideo = _u([0x1A, 0x45, 0xDF, 0xA3, ...'V_VP9'.codeUnits]);
    expect(validateAudioFileForImport(webmVideo, 'film.webm').isVideo, isTrue);
  });

  test('vidéo renommée en .mp3 ou MIME vidéo refusée', () {
    final renomme = validateAudioFileForImport(_isoVideo(), 'musique.mp3');
    expect(renomme.accepted, isFalse);
    expect(renomme.isVideo, isTrue);
    final mime = validateAudioFileForImport(_u([1, 2, 3]), 'x.bin',
        mimeType: 'video/mp4');
    expect(mime.isVideo, isTrue);
  });
}
