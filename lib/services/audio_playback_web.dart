import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'audio_mime.dart';

/// Lecture audio Web réelle, basée sur `HTMLAudioElement` (tâche 79).
///
/// POURQUOI PAS `audioplayers` SUR LE WEB :
///  • `BytesSource` fait décoder le fichier entier par WebAudio ; sur Safari
///    iOS, un MP4/AAC ou un WebM/Opus peut être refusé d'emblée
///    (`WebAudioError Code 4` = `MEDIA_ERR_SRC_NOT_SUPPORTED`) ;
///  • la durée n'est pas toujours remontée (`00:00` sur un fichier de 63 Mo) ;
///  • les erreurs sont réduites à un code opaque.
///
/// `HTMLAudioElement` + URL `blob:` avec le type MIME réel :
///  • streame le fichier au lieu de le décoder d'un bloc ;
///  • expose `duration`, `currentTime`, `volume`, `seek` et `error.code` ;
///  • fonctionne sur Safari iOS (PWA), Chrome et desktop.
///
/// Ce fichier n'est compilé que sur Web (import conditionnel).
class WebAudioPlayback {
  static final WebAudioPlayback instance = WebAudioPlayback._internal();
  WebAudioPlayback._internal();

  web.HTMLAudioElement? _element;
  String? _blobUrl;
  String _mimeCourant = '';
  bool _changementDeSource = false;
  final List<StreamSubscription<dynamic>> _abonnements = [];

  bool _isPlaying = false;
  bool _isPaused = false;
  bool _isLoading = false;

  VoidCallback? onStart;
  VoidCallback? onComplete;
  VoidCallback? onPause;
  VoidCallback? onResume;
  Function(String)? onError;
  Function(Duration)? onDurationChanged;
  Function(Duration)? onPositionChanged;
  Function(bool)? onLoadingChanged;

  bool get isPlaying => _isPlaying && !_isPaused;
  bool get isPaused => _isPaused;
  bool get isLoading => _isLoading;

  web.HTMLAudioElement _obtenirElement() {
    final existant = _element;
    if (existant != null) return existant;

    final element = web.HTMLAudioElement();
    element.preload = 'metadata';
    _element = element;
    _brancherEvenements(element);
    return element;
  }

  void _brancherEvenements(web.HTMLAudioElement element) {
    _abonnements.add(
      web.EventStreamProviders.loadedMetadataEvent
          .forTarget(element)
          .listen((_) => _emettreDuree(element)),
    );
    _abonnements.add(
      web.EventStreamProviders.durationChangeEvent
          .forTarget(element)
          .listen((_) => _emettreDuree(element)),
    );
    _abonnements.add(
      web.EventStreamProviders.timeUpdateEvent.forTarget(element).listen((_) {
        final secondes = element.currentTime;
        if (secondes.isFinite) {
          onPositionChanged?.call(
            Duration(milliseconds: (secondes * 1000).round()),
          );
        }
      }),
    );
    _abonnements.add(
      web.EventStreamProviders.playingEvent.forTarget(element).listen((_) {
        _isPlaying = true;
        _isPaused = false;
        _chargement(false);
        onStart?.call();
      }),
    );
    _abonnements.add(
      web.EventStreamProviders.playEvent
          .forTarget(element)
          .listen((_) => _chargement(false)),
    );
    _abonnements.add(
      web.EventStreamProviders.pauseEvent.forTarget(element).listen((_) {
        if (_changementDeSource || element.ended) return;
        _isPaused = true;
        onPause?.call();
      }),
    );
    _abonnements.add(
      web.EventStreamProviders.endedEvent.forTarget(element).listen((_) {
        _isPlaying = false;
        _isPaused = false;
        onComplete?.call();
      }),
    );
    _abonnements.add(
      web.EventStreamProviders.waitingEvent
          .forTarget(element)
          .listen((_) => _chargement(true)),
    );
    _abonnements.add(
      web.EventStreamProviders.stalledEvent
          .forTarget(element)
          .listen((_) => _chargement(true)),
    );
    _abonnements.add(
      web.EventStreamProviders.canPlayEvent
          .forTarget(element)
          .listen((_) => _chargement(false)),
    );
    _abonnements.add(
      web.EventStreamProviders.errorEvent.forTarget(element).listen((_) {
        if (_changementDeSource) return;
        _isPlaying = false;
        _isPaused = false;
        _chargement(false);
        onError?.call(_messageErreur(element.error?.code));
      }),
    );
  }

  void _emettreDuree(web.HTMLAudioElement element) {
    final secondes = element.duration;
    if (secondes.isFinite && secondes > 0) {
      onDurationChanged?.call(
        Duration(milliseconds: (secondes * 1000).round()),
      );
    }
  }

  void _chargement(bool actif) {
    if (_isLoading == actif) return;
    _isLoading = actif;
    onLoadingChanged?.call(actif);
  }

  String _messageErreur(int? code) {
    switch (code) {
      case web.MediaError.MEDIA_ERR_ABORTED:
        return 'Lecture interrompue.';
      case web.MediaError.MEDIA_ERR_NETWORK:
        return 'Erreur réseau pendant la lecture du fichier.';
      case web.MediaError.MEDIA_ERR_DECODE:
        return 'Fichier audio corrompu ou codec illisible.';
      case web.MediaError.MEDIA_ERR_SRC_NOT_SUPPORTED:
      default:
        return messageAudioNonCompatible;
    }
  }

  String _messagePlay(Object erreur) {
    final texte = erreur.toString();
    if (texte.contains('NotAllowedError')) {
      return 'Le navigateur a bloqué la lecture. Touchez de nouveau « Écouter ».';
    }
    if (texte.contains('NotSupportedError')) {
      return messageAudioNonCompatible;
    }
    return 'Lecture impossible : $erreur';
  }

  Future<void> _preparerSource(Uint8List octets, String mimeType) async {
    final element = _obtenirElement();
    _changementDeSource = true;
    try {
      await stop();
      _revokeBlobUrl();

      _mimeCourant = mimeType;
      final blob = web.Blob(
        [octets.toJS].toJS,
        web.BlobPropertyBag(type: mimeType),
      );
      _blobUrl = web.URL.createObjectURL(blob);
      element.src = _blobUrl!;
      element.load();
    } finally {
      _changementDeSource = false;
    }
  }

  /// Charge les octets et démarre la lecture. L'erreur éventuelle est
  /// remontée par [onError] (codec, réseau, autoplay bloqué).
  Future<void> playBytes(Uint8List octets, String? mimeType) async {
    final mime = (mimeType ?? '').trim().isEmpty
        ? 'application/octet-stream'
        : mimeType!;
    try {
      // Détection AVANT lecture : Safari renvoie une chaîne vide pour un
      // conteneur qu'il ne sait pas décoder (ex. AAC brut ADTS). On affiche
      // alors un message clair, sans tenter une lecture vouée à l'échec.
      final element = _obtenirElement();
      if (element.canPlayType(mime).isEmpty) {
        onError?.call(messageAudioNonCompatible);
        return;
      }

      await _preparerSource(octets, mime);
      // `_preparerSource` appelle `stop()` (qui coupe l'état de chargement) :
      // on le réactive juste avant de demander la lecture.
      _chargement(true);
      await element.play().toDart;
    } catch (e) {
      _chargement(false);
      onError?.call(_messagePlay(e));
    }
  }

  Future<void> pause() async {
    final element = _element;
    if (element == null || !_isPlaying || _isPaused) return;
    element.pause();
    _isPaused = true;
    onPause?.call();
  }

  Future<void> resume() async {
    final element = _element;
    if (element == null || !_isPaused) return;
    try {
      await element.play().toDart;
      _isPaused = false;
      _isPlaying = true;
      onResume?.call();
    } catch (e) {
      onError?.call(_messagePlay(e));
    }
  }

  Future<void> stop() async {
    final element = _element;
    if (element == null) return;
    try {
      element.pause();
      element.currentTime = 0;
    } catch (_) {}
    _isPlaying = false;
    _isPaused = false;
    _chargement(false);
  }

  Future<void> seek(Duration position) async {
    final element = _element;
    if (element == null) return;
    element.currentTime = position.inMilliseconds / 1000.0;
  }

  Future<void> setVolume(double volume) async {
    final element = _element;
    if (element == null) return;
    element.volume = volume.clamp(0.0, 1.0);
  }

  /// Durée réelle d'un fichier, sans le charger dans le lecteur principal.
  /// Retourne `null` si les métadonnées ne sont pas lisibles (format non
  /// supporté, fichier incomplet) — la durée n'est alors PAS considérée comme
  /// un fichier vide.
  Future<Duration?> durationOf(Uint8List octets, String? mimeType) async {
    final mime = (mimeType ?? '').trim().isEmpty
        ? 'application/octet-stream'
        : mimeType!;
    final element = web.HTMLAudioElement();
    element.preload = 'metadata';

    final completer = Completer<Duration?>();
    final abonnements = <StreamSubscription<dynamic>>[];

    void terminer(Duration? duree) {
      if (!completer.isCompleted) completer.complete(duree);
    }

    abonnements.add(
      web.EventStreamProviders.loadedMetadataEvent
          .forTarget(element)
          .listen((_) {
        final s = element.duration;
        if (s.isFinite && s > 0) {
          terminer(Duration(milliseconds: (s * 1000).round()));
        }
      }),
    );
    abonnements.add(
      web.EventStreamProviders.durationChangeEvent
          .forTarget(element)
          .listen((_) {
        final s = element.duration;
        if (s.isFinite && s > 0) {
          terminer(Duration(milliseconds: (s * 1000).round()));
        }
      }),
    );
    abonnements.add(
      web.EventStreamProviders.errorEvent.forTarget(element).listen((_) {
        terminer(null);
      }),
    );

    String? url;
    try {
      final blob = web.Blob(
        [octets.toJS].toJS,
        web.BlobPropertyBag(type: mime),
      );
      url = web.URL.createObjectURL(blob);
      element.src = url;
      element.load();
      return await completer.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    } finally {
      for (final abonnement in abonnements) {
        await abonnement.cancel();
      }
      try {
        element.removeAttribute('src');
        element.load();
      } catch (_) {}
      if (url != null) web.URL.revokeObjectURL(url);
    }
  }

  void _revokeBlobUrl() {
    final url = _blobUrl;
    _blobUrl = null;
    if (url != null) {
      try {
        web.URL.revokeObjectURL(url);
      } catch (_) {}
    }
  }

  void dispose() {
    for (final abonnement in _abonnements) {
      abonnement.cancel();
    }
    _abonnements.clear();
    final element = _element;
    if (element != null) {
      try {
        element.pause();
        element.removeAttribute('src');
        element.load();
      } catch (_) {}
    }
    _element = null;
    _revokeBlobUrl();
    _isPlaying = false;
    _isPaused = false;
    _isLoading = false;
    onStart = null;
    onComplete = null;
    onPause = null;
    onResume = null;
    onError = null;
    onDurationChanged = null;
    onPositionChanged = null;
    onLoadingChanged = null;
  }
}
