import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

String _ext(String mime) {
  if (mime.contains('mp4') || mime.contains('m4a') || mime.contains('aac')) {
    return 'm4a';
  }
  if (mime.contains('webm') || mime.contains('opus')) return 'webm';
  if (mime.contains('wav')) return 'wav';
  if (mime.contains('mpeg') || mime.contains('mp3')) return 'mp3';
  return 'bin';
}

Future<String?> saveLocalAudio({
  required String ownerId,
  required int sessionId,
  required Uint8List bytes,
  required String mimeType,
}) async {
  try {
    if (bytes.isEmpty) return null;
    final docs = await getApplicationDocumentsDirectory();
    final dossier = Directory('${docs.path}/muhtasari_audio_$ownerId');
    if (!await dossier.exists()) await dossier.create(recursive: true);
    final fichier = File(
        '${dossier.path}/session_${sessionId}_${DateTime.now().millisecondsSinceEpoch}.${_ext(mimeType)}');
    await fichier.writeAsBytes(bytes, flush: true);
    final taille = await fichier.length();
    if (!await fichier.exists() || taille != bytes.length) return null;
    return fichier.path;
  } catch (_) {
    return null;
  }
}

Future<bool> verifyLocalAudio(String? path, {int? expectedSize}) async {
  if (path == null || path.isEmpty) return false;
  try {
    final f = File(path);
    if (!await f.exists()) return false;
    final taille = await f.length();
    if (taille <= 0) return false;
    if (expectedSize != null && expectedSize > 0 && taille != expectedSize) {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> deleteLocalAudio(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}
