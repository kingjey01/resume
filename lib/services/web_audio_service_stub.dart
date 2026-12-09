import 'package:flutter/foundation.dart';

/// Version non-Web : la synthèse vocale du navigateur n'existe pas.
/// Le service reste sans effet sur Android/iOS (qui utilisent FlutterTts).
class WebAudioService {
  static final WebAudioService _instance = WebAudioService._internal();
  factory WebAudioService() => _instance;
  WebAudioService._internal();

  VoidCallback? onStart;
  VoidCallback? onComplete;
  VoidCallback? onPause;
  VoidCallback? onResume;
  Function(String)? onError;

  Future<bool> initialize() async => false;

  bool get isAvailable => false;
  bool get isPlaying => false;
  bool get isPaused => false;

  Future<void> speak(
    String text, {
    double rate = 1.0,
    double pitch = 1.0,
    double volume = 1.0,
    String language = 'fr-FR',
  }) async {
    onError?.call('Service audio Web indisponible.');
  }

  Future<void> pause() async {}
  Future<void> resume() async {}
  Future<void> stop() async {}

  List<Map<String, String>> getAvailableVoices() => [];
  List<Map<String, String>> getFrenchVoices() => [];

  void dispose() {
    onStart = null;
    onComplete = null;
    onPause = null;
    onResume = null;
    onError = null;
  }
}
