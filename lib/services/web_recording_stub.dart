import 'dart:typed_data';

/// Version non-Web : jamais utilisée.
class WebRecordingSession {
  bool get isActive => false;
  bool get captureActive => false;
  bool get isPaused => false;
  String get mimeType => 'audio/webm';
  int get chunksCount => 0;
  String? get lastError => null;

  Future<void> start() async {}
  Future<Uint8List?> stop() async => null;
  void pause() {}
  void resume() {}
  void dispose() {}
}
