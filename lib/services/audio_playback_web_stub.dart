import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Remplaçant de `WebAudioPlayback` hors Web (tâche 79).
///
/// Le véritable lecteur HTML5 vit dans `audio_playback_web.dart`, compilé
/// uniquement sur Web. Ce fichier existe pour que la compilation Android/iOS
/// ne référence jamais `package:web`.
class WebAudioPlayback {
  static final WebAudioPlayback instance = WebAudioPlayback._internal();
  WebAudioPlayback._internal();

  bool get isPlaying => false;
  bool get isPaused => false;
  bool get isLoading => false;

  VoidCallback? onStart;
  VoidCallback? onComplete;
  VoidCallback? onPause;
  VoidCallback? onResume;
  Function(String)? onError;
  Function(Duration)? onDurationChanged;
  Function(Duration)? onPositionChanged;
  Function(bool)? onLoadingChanged;

  Future<void> playBytes(Uint8List octets, String? mimeType) async {
    throw UnsupportedError('Lecture HTML5 indisponible hors Web.');
  }

  Future<Duration?> durationOf(Uint8List octets, String? mimeType) async =>
      null;

  Future<void> pause() async {}
  Future<void> resume() async {}
  Future<void> stop() async {}
  Future<void> seek(Duration position) async {}
  Future<void> setVolume(double volume) async {}
  void dispose() {}
}
