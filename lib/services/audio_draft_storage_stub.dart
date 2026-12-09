import 'dart:typed_data';

/// Version hors Web/IO : ne devrait pas être utilisée.
Future<String?> storageSaveAudio(
  String id,
  Uint8List bytes,
  String mimeType,
) async {
  throw UnsupportedError('Stockage audio indisponible sur cette plateforme.');
}

Future<Uint8List?> storageLoadAudio(String id, String? path) async => null;

Future<void> storageDeleteAudio(String id, String? path) async {}
