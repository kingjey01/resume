import 'dart:typed_data';

/// Message affiché lorsque le codec/conteneur n'est pas décodable par
/// l'appareil (typiquement un AAC brut ADTS sur Safari).
const String messageAudioNonCompatible =
    "Ce format audio n'est pas compatible avec la lecture sur cet appareil. "
    'Veuillez importer un fichier M4A ou MP3.';

/// Tâche 78 — MIME audio fiable pour le lecteur Web.
///
/// `audioplayers_web` transforme les octets en URI `data:` et utilise
/// `audio/mpeg` par défaut si aucun MIME n'est fourni. Un fichier WebM, MP4,
/// WAV ou Ogg est alors refusé par le navigateur avec `NotSupportedError`.
/// On déduit donc le MIME du contenu (signature) puis de l'extension.

String? extensionAudioDepuisContenu(Uint8List octets) {
  if (octets.length < 12) return null;

  // MP4 / M4A : « ftyp » aux octets 4 à 7.
  if (octets[4] == 0x66 &&
      octets[5] == 0x74 &&
      octets[6] == 0x79 &&
      octets[7] == 0x70) {
    return 'm4a';
  }
  // WAV : « RIFF ».
  if (octets[0] == 0x52 &&
      octets[1] == 0x49 &&
      octets[2] == 0x46 &&
      octets[3] == 0x46) {
    return 'wav';
  }
  // WebM / Matroska : signature EBML.
  if (octets[0] == 0x1A &&
      octets[1] == 0x45 &&
      octets[2] == 0xDF &&
      octets[3] == 0xA3) {
    return 'webm';
  }
  // Ogg / Opus : « OggS ».
  if (octets[0] == 0x4F &&
      octets[1] == 0x67 &&
      octets[2] == 0x67 &&
      octets[3] == 0x53) {
    return 'ogg';
  }
  // FLAC : « fLaC ».
  if (octets[0] == 0x66 &&
      octets[1] == 0x4C &&
      octets[2] == 0x61 &&
      octets[3] == 0x43) {
    return 'flac';
  }
  // CAF : « caff ».
  if (octets[0] == 0x63 &&
      octets[1] == 0x61 &&
      octets[2] == 0x66 &&
      octets[3] == 0x66) {
    return 'caf';
  }
  // AMR : « #!AMR ».
  if (octets[0] == 0x23 &&
      octets[1] == 0x21 &&
      octets[2] == 0x41 &&
      octets[3] == 0x4D) {
    return 'amr';
  }
  // MP3 avec étiquette ID3.
  if (octets[0] == 0x49 && octets[1] == 0x44 && octets[2] == 0x33) {
    return 'mp3';
  }
  // Trame MPEG (MP3/AAC ADTS).
  if (octets[0] == 0xFF && (octets[1] & 0xE0) == 0xE0) {
    return ((octets[1] & 0xF6) == 0xF0) ? 'aac' : 'mp3';
  }
  return null;
}

String extensionAudioDepuisUrl(String url) {
  final sansParametres = url.split('?').first;
  final point = sansParametres.lastIndexOf('.');
  if (point == -1) return 'm4a';
  final extension = sansParametres.substring(point + 1).toLowerCase();
  return (extension.isNotEmpty && extension.length <= 5) ? extension : 'm4a';
}

String mimeAudioDepuisExtension(String? extension) {
  switch ((extension ?? '').toLowerCase().replaceFirst('.', '')) {
    case 'm4a':
    case 'mp4':
      return 'audio/mp4';
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'webm':
      return 'audio/webm';
    case 'ogg':
      return 'audio/ogg';
    case 'opus':
      return 'audio/opus';
    case 'aac':
      return 'audio/aac';
    case 'flac':
      return 'audio/flac';
    case 'caf':
      return 'audio/x-caf';
    case 'amr':
      return 'audio/amr';
    default:
      return 'application/octet-stream';
  }
}

String mimeAudioDepuisUrl(String url) {
  return mimeAudioDepuisExtension(extensionAudioDepuisUrl(url));
}

/// Normalise un MIME fourni par MediaRecorder ou le système.
String normaliserMimeAudio(String? mime) {
  final valeur = (mime ?? '').trim().toLowerCase();
  if (valeur.isEmpty) return 'application/octet-stream';
  final sansParametres = valeur.split(';').first.trim();
  if (sansParametres == 'audio/x-m4a' || sansParametres == 'audio/m4a') {
    return 'audio/mp4';
  }
  if (sansParametres == 'audio/x-wav') return 'audio/wav';
  return sansParametres;
}

/// Extension de fichier correspondant à un MIME audio.
///
/// Sert à nommer le fichier temporaire remis à AVPlayer : l'extension fait
/// partie du contrat du lecteur iOS.
String extensionAudioDepuisMime(String? mime) {
  switch (normaliserMimeAudio(mime)) {
    case 'audio/mp4':
    case 'audio/m4a':
      return 'm4a';
    case 'audio/mpeg':
    case 'audio/mp3':
      return 'mp3';
    case 'audio/aac':
      return 'aac';
    case 'audio/wav':
      return 'wav';
    case 'audio/webm':
      return 'webm';
    case 'audio/ogg':
      return 'ogg';
    case 'audio/opus':
      return 'opus';
    case 'audio/flac':
      return 'flac';
    case 'audio/x-caf':
    case 'audio/caf':
      return 'caf';
    case 'audio/amr':
      return 'amr';
    default:
      return 'm4a';
  }
}

/// MIME réel du fichier : la signature binaire prime sur le type déclaré.
///
/// Un fichier nommé `.aac` peut contenir du MP4/AAC (`ftyp`) : dans ce cas,
/// `audio/aac` est faux et Safari refuse la lecture. Cette fonction renvoie
/// `audio/mp4`, le type que le conteneur impose réellement.
String mimeAudioEffectif(Uint8List octets, String? mimeDeclare) {
  final extension = extensionAudioDepuisContenu(octets);
  if (extension != null) return mimeAudioDepuisExtension(extension);

  final mime = normaliserMimeAudio(mimeDeclare);
  if (mime != 'application/octet-stream') return mime;

  return 'application/octet-stream';
}
