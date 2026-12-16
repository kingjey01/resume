import 'dart:typed_data';

final Map<String, Uint8List> _audio = {};

Future<String?> saveLocalAudio({
  required String ownerId,
  required int sessionId,
  required Uint8List bytes,
  required String mimeType,
}) async {
  if (bytes.isEmpty) return null;
  final key = 'stub://$ownerId/$sessionId';
  _audio[key] = bytes;
  return key;
}

Future<bool> verifyLocalAudio(String? path, {int? expectedSize}) async {
  if (path == null || !_audio.containsKey(path)) return false;
  final b = _audio[path]!;
  if (b.isEmpty) return false;
  if (expectedSize != null && expectedSize > 0 && b.length != expectedSize) {
    return false;
  }
  return true;
}

Future<void> deleteLocalAudio(String? path) async {
  if (path != null) _audio.remove(path);
}
