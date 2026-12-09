import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

import 'web_tts_chunking.dart';

/// Synthèse vocale Web réelle via l'API SpeechSynthesis du navigateur.
///
/// Ce fichier n'est compilé que sur Web (import conditionnel dans
/// `audio_service.dart`). Android/iOS continuent d'utiliser FlutterTts.
///
/// Deux défauts Safari/iOS sont traités ici :
///  - un texte entier dans une seule utterance est tronqué, répété ou n'émet
///    plus `onend` : le texte est découpé en segments courts ;
///  - `cancel()` immédiatement suivi de `speak()` perd les événements
///    (WebKit #238189) : on ne relance qu'après une courte pause si une
///    lecture était active.
@JS('speechSynthesis')
external JSObject? get _synthesis;

@JS('SpeechSynthesisUtterance')
external JSFunction? get _utteranceCtor;

String? _stringProp(JSObject obj, String name) {
  final value = obj.getProperty(name.toJS);
  if (value == null || value.isUndefinedOrNull) return null;
  return (value as JSString).toDart;
}

bool? _boolProp(JSObject obj, String name) {
  final value = obj.getProperty(name.toJS);
  if (value == null || value.isUndefinedOrNull) return null;
  final dartified = value.dartify();
  return dartified is bool ? dartified : null;
}

class WebAudioService {
  static final WebAudioService _instance = WebAudioService._internal();
  factory WebAudioService() => _instance;
  WebAudioService._internal();

  bool _isInitialized = false;
  bool _isPlaying = false;
  bool _isPaused = false;

  // Segments de la lecture courante et index du segment en cours.
  List<String> _chunks = const [];
  int _chunkIndex = 0;

  // Un appel à speak() invalide tous les callbacks de la lecture précédente.
  int _generation = 0;
  // Jeton propre à CHAQUE segment : un onend/onerror tardif ne peut pas
  // relancer deux fois le même segment.
  int _token = 0;
  bool _startNotified = false;

  double _webRate = 1.0;
  double _pitch = 1.0;
  double _volume = 1.0;
  String _language = 'fr-FR';

  // Safari peut collecter l'utterance si aucune référence Dart ne la retient.
  // Référence volontairement conservée : sans elle, Safari peut collecter
  // l'utterance et couper la lecture. Le champ n'est jamais lu.
  // ignore: unused_field
  JSObject? _currentUtterance;
  Timer? _startTimer;
  Timer? _watchdog;

  VoidCallback? onStart;
  VoidCallback? onComplete;
  VoidCallback? onPause;
  VoidCallback? onResume;
  Function(String)? onError;

  Future<bool> initialize() async {
    if (!kIsWeb) return false;

    final synthesis = _synthesis;
    final constructor = _utteranceCtor;
    if (synthesis == null ||
        synthesis.isUndefinedOrNull ||
        constructor == null ||
        constructor.isUndefinedOrNull) {
      print('❌ WebAudioService: API SpeechSynthesis non disponible');
      _isInitialized = false;
      return false;
    }

    _isInitialized = true;
    print('✅ WebAudioService: API SpeechSynthesis disponible');
    return true;
  }

  bool get isAvailable => kIsWeb && _isInitialized;
  bool get isPlaying => _isPlaying && !_isPaused;
  bool get isPaused => _isPaused;

  Future<void> speak(
    String text, {
    double rate = 1.0,
    double pitch = 1.0,
    double volume = 1.0,
    String language = 'fr-FR',
  }) async {
    if (!isAvailable) {
      onError?.call('Service audio non disponible');
      return;
    }

    final synthesis = _synthesis;
    final constructor = _utteranceCtor;
    if (synthesis == null || constructor == null) {
      onError?.call('Service audio non disponible');
      return;
    }

    final chunks = splitTextForWebSpeech(text);
    if (chunks.isEmpty) {
      onError?.call('Texte vide');
      return;
    }

    final wasActive = _isPlaying || (_boolProp(synthesis, 'speaking') ?? false);

    _generation++;
    _token++;
    _cancelTimers();
    _chunks = chunks;
    _chunkIndex = 0;
    _startNotified = false;
    _webRate = toWebSpeechRate(rate);
    _pitch = pitch;
    _volume = volume;
    _language = language;
    _isPlaying = true;
    _isPaused = false;
    _currentUtterance = null;

    if (wasActive) {
      // WebKit perd les événements si speak() suit immédiatement cancel().
      try {
        synthesis.callMethod('cancel'.toJS);
      } catch (_) {}
      final generation = _generation;
      _startTimer = Timer(const Duration(milliseconds: 180), () {
        if (generation == _generation) _startChunk(generation);
      });
      return;
    }

    // Premier démarrage : appel synchrone, dans le geste utilisateur.
    _startChunk(_generation);
  }

  void _startChunk(int generation) {
    if (generation != _generation || !_isPlaying || _isPaused) return;
    if (_chunkIndex >= _chunks.length) {
      _finish(generation);
      return;
    }

    final synthesis = _synthesis;
    final constructor = _utteranceCtor;
    if (synthesis == null || constructor == null) {
      _fail(generation, 'Service audio non disponible');
      return;
    }

    final token = ++_token;
    final segment = _chunks[_chunkIndex];

    try {
      final utterance = constructor.callAsConstructor(segment.toJS) as JSObject;
      _currentUtterance = utterance;

      utterance.setProperty('rate'.toJS, _webRate.toJS);
      utterance.setProperty('pitch'.toJS, _pitch.toJS);
      utterance.setProperty('volume'.toJS, _volume.toJS);
      utterance.setProperty('lang'.toJS, _language.toJS);

      utterance.setProperty(
        'onstart'.toJS,
        ((JSAny? _) {
          if (generation != _generation || token != _token) return;
          if (!_startNotified) {
            _startNotified = true;
            onStart?.call();
          }
        }).toJS,
      );

      utterance.setProperty(
        'onend'.toJS,
        ((JSAny? _) => _onChunkEnd(generation, token)).toJS,
      );

      utterance.setProperty(
        'onerror'.toJS,
        ((JSAny? event) => _onChunkError(generation, token, event)).toJS,
      );

      // Notifier l'interface avant speak() : certains navigateurs n'émettent
      // pas onstart (ou trop tard) pour le premier segment.
      if (!_startNotified) {
        _startNotified = true;
        onStart?.call();
      }

      synthesis.callMethod('speak'.toJS, utterance);
      _armWatchdog(generation, token, segment.length);
    } catch (e) {
      _onChunkError(generation, token, null);
    }
  }

  void _onChunkEnd(int generation, int token) {
    if (generation != _generation || token != _token || !_isPlaying) return;
    _cancelWatchdog();
    if (_isPaused) return;

    if (_chunkIndex < _chunks.length - 1) {
      _chunkIndex++;
      _startChunk(generation);
    } else {
      _finish(generation);
    }
  }

  void _onChunkError(int generation, int token, JSAny? event) {
    if (generation != _generation || token != _token) return;

    String message = 'Synthèse vocale indisponible.';
    try {
      if (event != null && !event.isUndefinedOrNull) {
        final error = (event as JSObject).getProperty('error'.toJS);
        if (error != null && !error.isUndefinedOrNull) {
          message = (error as JSString).toDart;
        }
      }
    } catch (_) {}

    final lower = message.toLowerCase();
    final benign = lower.contains('interrupted') ||
        lower.contains('canceled') ||
        lower.contains('cancelled') ||
        lower.contains('stopped');

    if (benign) {
      // Interruption système : continuer avec le segment suivant plutôt que
      // de répéter celui-ci ou d'arrêter toute la lecture.
      _onChunkEnd(generation, token);
      return;
    }

    _fail(generation, message);
  }

  /// Filet de sécurité : Safari n'émet parfois jamais `onend`.
  void _armWatchdog(int generation, int token, int segmentLength) {
    _watchdog?.cancel();
    final started = DateTime.now();
    // Large marge : 250 ms par caractère, bornée entre 12 s et 90 s.
    final maxMs = (segmentLength * 250).clamp(12000, 90000);

    _watchdog = Timer.periodic(const Duration(milliseconds: 500), (timer) {
      if (generation != _generation || token != _token) {
        timer.cancel();
        return;
      }
      if (_isPaused) return;

      final synthesis = _synthesis;
      if (synthesis == null) {
        timer.cancel();
        _onChunkEnd(generation, token);
        return;
      }

      final speaking = _boolProp(synthesis, 'speaking') ?? false;
      final pending = _boolProp(synthesis, 'pending') ?? false;
      final elapsed = DateTime.now().difference(started).inMilliseconds;

      if ((!speaking && !pending && elapsed >= 1000) || elapsed > maxMs) {
        timer.cancel();
        _onChunkEnd(generation, token);
      }
    });
  }

  void _finish(int generation) {
    if (generation != _generation) return;
    _cancelTimers();
    _isPlaying = false;
    _isPaused = false;
    _chunks = const [];
    _chunkIndex = 0;
    _currentUtterance = null;
    onComplete?.call();
  }

  void _fail(int generation, String message) {
    if (generation != _generation) return;
    _cancelTimers();
    _isPlaying = false;
    _isPaused = false;
    _chunks = const [];
    _chunkIndex = 0;
    _currentUtterance = null;
    onError?.call(message);
  }

  void _cancelWatchdog() {
    _watchdog?.cancel();
    _watchdog = null;
  }

  void _cancelTimers() {
    _startTimer?.cancel();
    _startTimer = null;
    _cancelWatchdog();
  }

  Future<void> pause() async {
    if (!isAvailable || !_isPlaying || _isPaused) return;
    try {
      _synthesis?.callMethod('pause'.toJS);
      _isPaused = true;
      onPause?.call();
    } catch (e) {
      onError?.call('Erreur lors de la pause: $e');
    }
  }

  Future<void> resume() async {
    if (!isAvailable || !_isPlaying || !_isPaused) return;
    try {
      _isPaused = false;
      // Si la pause est intervenue pendant le délai anti-cancel de 180 ms,
      // aucun segment n'a encore démarré : il faut le lancer maintenant.
      if (_currentUtterance == null) {
        _startChunk(_generation);
      } else {
        _synthesis?.callMethod('resume'.toJS);
      }
      onResume?.call();
    } catch (e) {
      onError?.call('Erreur lors de la reprise: $e');
    }
  }

  Future<void> stop() async {
    if (!isAvailable) return;
    _generation++;
    _token++;
    _cancelTimers();
    try {
      _synthesis?.callMethod('cancel'.toJS);
    } catch (e) {
      onError?.call('Erreur lors de l\'arrêt: $e');
    }
    _isPlaying = false;
    _isPaused = false;
    _chunks = const [];
    _chunkIndex = 0;
    _currentUtterance = null;
  }

  List<Map<String, String>> getAvailableVoices() {
    if (!isAvailable) return [];
    try {
      final raw = _synthesis?.callMethod('getVoices'.toJS);
      if (raw == null || raw.isUndefinedOrNull) return [];
      final array = raw as JSArray<JSAny?>;
      return array.toDart.map((item) {
        final voice = item as JSObject;
        return {
          'name': _stringProp(voice, 'name') ?? '',
          'lang': _stringProp(voice, 'lang') ?? '',
          'localService':
              (_boolProp(voice, 'localService') ?? false).toString(),
        };
      }).toList();
    } catch (e) {
      print('❌ WebAudioService: Erreur getVoices: $e');
      return [];
    }
  }

  List<Map<String, String>> getFrenchVoices() {
    return getAvailableVoices()
        .where((voice) => voice['lang']?.startsWith('fr') == true)
        .toList();
  }

  void dispose() {
    stop();
    onStart = null;
    onComplete = null;
    onPause = null;
    onResume = null;
    onError = null;
  }
}
