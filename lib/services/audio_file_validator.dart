import 'dart:typed_data';

/// Résultat de validation d'un fichier importé pour transcription.
class AudioFileValidation {
  final bool accepted;
  final bool isVideo;
  final String? reason;
  const AudioFileValidation.accepted()
      : accepted = true,
        isVideo = false,
        reason = null;
  const AudioFileValidation.video(this.reason)
      : accepted = false,
        isVideo = true;
  const AudioFileValidation.unsupported(this.reason)
      : accepted = false,
        isVideo = false;
}

const Set<String> _audioExtensions = {
  'mp3',
  'm4a',
  'aac',
  'wav',
  'ogg',
  'opus',
  'amr',
  'flac',
  'caf',
  'webm',
};
const Set<String> _videoExtensions = {
  'mp4',
  'mov',
  'avi',
  'mkv',
  'flv',
  'wmv',
  'm4v',
  '3gp',
  'ts',
  'ogv',
  'mpg',
  'mpeg',
};

bool _contient(Uint8List b, String motif) {
  final m = motif.codeUnits;
  if (m.isEmpty || b.length < m.length) return false;
  final last = b.length - m.length;
  for (var i = 0; i <= last; i++) {
    var ok = true;
    for (var j = 0; j < m.length; j++) {
      if (b[i + j] != m[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

bool _estIsoBmff(Uint8List b) =>
    b.length >= 12 &&
    b[4] == 0x66 &&
    b[5] == 0x74 &&
    b[6] == 0x79 &&
    b[7] == 0x70; // ftyp

bool _estEbml(Uint8List b) =>
    b.length >= 4 &&
    b[0] == 0x1A &&
    b[1] == 0x45 &&
    b[2] == 0xDF &&
    b[3] == 0xA3;

bool _estAvi(Uint8List b) =>
    b.length >= 12 &&
    _contient(Uint8List.sublistView(b, 0, 4), 'RIFF') &&
    // 'AVI ' est le type de forme RIFF (offset 8).
    b[8] == 0x41 &&
    b[9] == 0x56 &&
    b[10] == 0x49 &&
    b[11] == 0x20;

/// Détecte une piste vidéo dans un conteneur ISO BMFF (MP4/MOV/M4A) :
/// les boîtes `hdlr` portent le type de piste `vide` (vidéo) ou `soun` (audio).
bool _isoContientVideo(Uint8List b) {
  if (!_estIsoBmff(b)) return false;
  // Chercher les handlers hdlr : octets 'hdlr' puis version/drapeaux (4),
  // pre_defined (4), puis handler_type (4) = 'vide' ou 'soun'.
  final marque = 'hdlr'.codeUnits;
  for (var i = 0; i + 20 <= b.length; i++) {
    if (b[i] == marque[0] &&
        b[i + 1] == marque[1] &&
        b[i + 2] == marque[2] &&
        b[i + 3] == marque[3]) {
      final h = i + 12;
      if (h + 4 <= b.length &&
          b[h] == 0x76 && // v
          b[h + 1] == 0x69 && // i
          b[h + 2] == 0x64 && // d
          b[h + 3] == 0x65) {
        // e
        return true;
      }
    }
  }
  return false;
}

/// Détecte une piste vidéo dans un conteneur Matroska/WebM (codec ID V_…).
bool _ebmlContientVideo(Uint8List b) {
  if (!_estEbml(b)) return false;
  return _contient(b, 'V_VP') ||
      _contient(b, 'V_AV') ||
      _contient(b, 'V_MPEG') ||
      _contient(b, 'V_JPEG') ||
      _contient(b, 'V_THEORA') ||
      _contient(b, 'V_MS/');
}

AudioFileValidation validateAudioFileForImport(Uint8List bytes, String fileName,
    {String? mimeType}) {
  final nom = fileName.toLowerCase().trim();
  final ext = nom.contains('.') ? nom.split('.').last : '';
  final mime = (mimeType ?? '').toLowerCase().trim();

  if (mime.startsWith('video/')) {
    return const AudioFileValidation.video('mime_video');
  }
  if (_estAvi(bytes)) {
    return const AudioFileValidation.video('conteneur_avi');
  }
  if (_estIsoBmff(bytes) && _isoContientVideo(bytes)) {
    return const AudioFileValidation.video('piste_video_iso_bmff');
  }
  if (_ebmlContientVideo(bytes)) {
    return const AudioFileValidation.video('piste_video_webm_mkv');
  }
  if (_videoExtensions.contains(ext)) {
    // Conteneur vidéo sans piste vidéo détectable : on reste strict pour
    // les extensions clairement vidéo (MP4/MOV/AVI/MKV…).
    return const AudioFileValidation.video('extension_video');
  }
  if (!_audioExtensions.contains(ext) &&
      !mime.startsWith('audio/') &&
      mime != 'application/octet-stream') {
    return AudioFileValidation.unsupported(
        "Format de fichier non pris en charge ($ext).");
  }
  return const AudioFileValidation.accepted();
}
