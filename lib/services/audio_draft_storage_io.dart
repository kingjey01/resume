import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Stockage des brouillons audio sur mobile (fichiers locaux).
Future<String?> storageSaveAudio(
  String id,
  Uint8List bytes,
  String mimeType,
) async {
  final dir = await getApplicationDocumentsDirectory();
  final draftDir = Directory('${dir.path}/drafts');
  if (!await draftDir.exists()) {
    await draftDir.create(recursive: true);
  }

  final file = File('${draftDir.path}/$id.${_extensionFromMime(mimeType)}');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<Uint8List?> storageLoadAudio(String id, String? path) async {
  if (path == null || path.isEmpty) return null;
  final file = File(path);
  if (!await file.exists()) return null;
  return file.readAsBytes();
}

Future<void> storageDeleteAudio(String id, String? path) async {
  if (path == null || path.isEmpty) return;
  final file = File(path);
  if (await file.exists()) {
    await file.delete();
  }
}

String _extensionFromMime(String mime) {
  switch (mime) {
    case 'audio/wav':
    case 'audio/x-wav':
    case 'audio/wave':
      return 'wav';
    case 'audio/mp3':
    case 'audio/mpeg':
      return 'mp3';
    case 'audio/ogg':
    case 'audio/webm':
      return 'ogg';
    case 'audio/aac':
      return 'aac';
    default:
      return 'm4a';
  }
}
