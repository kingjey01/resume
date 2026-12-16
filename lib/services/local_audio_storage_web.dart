import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

String _cle(String ownerId, int sessionId) =>
    'muhtasari_audio_local_${ownerId}_$sessionId';

Future<String?> saveLocalAudio({
  required String ownerId,
  required int sessionId,
  required Uint8List bytes,
  required String mimeType,
}) async {
  try {
    if (bytes.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final cle = _cle(ownerId, sessionId);
    final ok = await prefs.setString(cle, base64Encode(bytes));
    if (!ok) return null;
    final relu = prefs.getString(cle);
    if (relu == null || base64Decode(relu).length != bytes.length) return null;
    return cle;
  } catch (_) {
    // Quota navigateur insuffisant (fichier volumineux) : on n'affirme pas
    // l'archivage et le serveur conservera le résultat.
    return null;
  }
}

Future<bool> verifyLocalAudio(String? key, {int? expectedSize}) async {
  if (key == null || key.isEmpty) return false;
  try {
    final prefs = await SharedPreferences.getInstance();
    final brut = prefs.getString(key);
    if (brut == null || brut.isEmpty) return false;
    final octets = base64Decode(brut);
    if (octets.isEmpty) return false;
    if (expectedSize != null &&
        expectedSize > 0 &&
        octets.length != expectedSize) {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> deleteLocalAudio(String? key) async {
  if (key == null || key.isEmpty) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  } catch (_) {}
}
