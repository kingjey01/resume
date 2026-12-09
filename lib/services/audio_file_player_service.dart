import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:resume_plus_clean/services/api_service.dart';

import 'audio_mime.dart';
import 'audio_playback_web_stub.dart'
    if (dart.library.js_interop) 'audio_playback_web.dart';

/// Lecture des fichiers audio (enregistrements, imports, brouillons, serveur).
///
/// Tâche 79 — deux moteurs selon la plateforme :
///  • Web : `HTMLAudioElement` + URL `blob:` (`WebAudioPlayback`). Le fichier
///    est streamé, avec type MIME réel, durée issue des métadonnées et erreurs
///    explicites (codec non supporté, réseau, autoplay).
///  • Android/iOS : `audioplayers` sur un fichier temporaire POSSÉDANT UNE
///    EXTENSION (AVPlayer déduit le codec du nom ; sans extension il refuse).
///
/// Un seul lecteur à la fois : le service est un singleton et chaque nouvelle
/// lecture arrête la précédente.
class AudioFilePlayerService {
  static final AudioFilePlayerService _instance =
      AudioFilePlayerService._internal();
  factory AudioFilePlayerService() => _instance;
  AudioFilePlayerService._internal();

  AudioPlayer? _audioPlayer;
  bool _isInitialized = false;
  bool _isPlaying = false;
  bool _isPaused = false;
  bool _isLoading = false;
  String? _currentUrl;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  File? _fichierTemporaire;

  // Callbacks
  VoidCallback? onStart;
  VoidCallback? onComplete;
  VoidCallback? onPause;
  VoidCallback? onResume;
  Function(String)? onError;
  Function(Duration)? onDurationChanged;
  Function(Duration)? onPositionChanged;
  Function(bool)? onLoadingChanged;

  /// Initialise le moteur de lecture de la plateforme.
  Future<bool> initialize() async {
    if (_isInitialized) return true;

    try {
      if (kIsWeb) {
        _brancherCallbacksWeb();
        _isInitialized = true;
        return true;
      }

      _audioPlayer = AudioPlayer();
      _brancherCallbacksNatifs();
      _isInitialized = true;
      return true;
    } catch (e) {
      debugPrint('❌ AudioFilePlayerService: initialisation: $e');
      return false;
    }
  }

  void _brancherCallbacksWeb() {
    final lecteur = WebAudioPlayback.instance;
    lecteur.onStart = () {
      _isPlaying = true;
      _isPaused = false;
      _isLoading = false;
      onStart?.call();
    };
    lecteur.onComplete = () {
      _isPlaying = false;
      _isPaused = false;
      _position = Duration.zero;
      onComplete?.call();
    };
    lecteur.onPause = () {
      _isPaused = true;
      onPause?.call();
    };
    lecteur.onResume = () {
      _isPaused = false;
      _isPlaying = true;
      onResume?.call();
    };
    lecteur.onError = (message) {
      _isPlaying = false;
      _isPaused = false;
      _isLoading = false;
      debugPrint('❌ AudioFilePlayerService (Web): $message');
      onError?.call(message);
    };
    lecteur.onDurationChanged = (duree) {
      _duration = duree;
      onDurationChanged?.call(duree);
    };
    lecteur.onPositionChanged = (position) {
      _position = position;
      onPositionChanged?.call(position);
    };
    lecteur.onLoadingChanged = (chargement) {
      _isLoading = chargement;
      onLoadingChanged?.call(chargement);
    };
  }

  void _brancherCallbacksNatifs() {
    final lecteur = _audioPlayer;
    if (lecteur == null) return;

    lecteur.onPlayerStateChanged.listen((state) {
      switch (state) {
        case PlayerState.playing:
          _isPlaying = true;
          _isPaused = false;
          _isLoading = false;
          onStart?.call();
          break;
        case PlayerState.paused:
          _isPaused = true;
          onPause?.call();
          break;
        case PlayerState.stopped:
        case PlayerState.completed:
          _isPlaying = false;
          _isPaused = false;
          _currentUrl = null;
          onComplete?.call();
          break;
        default:
          break;
      }
    });

    lecteur.onDurationChanged.listen((duree) {
      _duration = duree;
      onDurationChanged?.call(duree);
    });

    lecteur.onPositionChanged.listen((position) {
      _position = position;
      onPositionChanged?.call(position);
    });
  }

  /// Charge et lit un fichier audio depuis une URL (fichier serveur).
  Future<void> playFromUrl(String url) async {
    if (!_isInitialized && !await initialize()) {
      onError?.call('Lecteur audio non initialisé');
      return;
    }

    try {
      final urlComplete = url.startsWith('http')
          ? url
          : '${ApiService.baseUrl.replaceAll('/api', '')}$url';
      final octets = await ApiService().telechargerFichier(urlComplete);
      if (octets.isEmpty) {
        throw Exception('le serveur a renvoyé un fichier vide');
      }
      await playBytes(
        octets,
        mimeAudioDepuisExtension(
          extensionAudioDepuisContenu(octets) ??
              extensionAudioDepuisUrl(urlComplete),
        ),
      );
      _currentUrl = url;
    } catch (e) {
      _signalerErreur(e);
    }
  }

  /// Lit des octets audio (enregistrement, import, brouillon, fichier serveur).
  Future<void> playBytes(Uint8List octets, String? mimeType) async {
    if (!_isInitialized && !await initialize()) {
      onError?.call('Lecteur audio non initialisé');
      return;
    }
    if (octets.isEmpty) {
      onError?.call('Le fichier audio est vide.');
      return;
    }

    // Arrêter le lecteur précédent AVANT d'écraser son fichier temporaire.
    await stop();
    _preparerNouvelleLecture();

    try {
      if (kIsWeb) {
        final mime = mimeAudioEffectif(octets, mimeType);
        await WebAudioPlayback.instance.playBytes(octets, mime);
      } else {
        final fichier = await _ecrireFichierTemporaire(octets, mimeType);
        await _jouerFichierNatif(fichier.path);
      }
    } catch (e) {
      _signalerErreur(e);
    }
  }

  /// Lit un fichier déjà présent sur le disque (cache de session, import).
  Future<void> playFile(String path, {String? mimeType}) async {
    if (!_isInitialized && !await initialize()) {
      onError?.call('Lecteur audio non initialisé');
      return;
    }

    await stop();
    _preparerNouvelleLecture();

    try {
      if (kIsWeb) {
        final fichier = File(path);
        if (!fichier.existsSync()) {
          throw Exception('fichier local introuvable');
        }
        final octets = await fichier.readAsBytes();
        await playBytes(octets, mimeType);
      } else {
        await _jouerFichierNatif(path);
      }
    } catch (e) {
      _signalerErreur(e);
    }
  }

  void _preparerNouvelleLecture() {
    _isPlaying = false;
    _isPaused = false;
    _isLoading = true;
    _duration = Duration.zero;
    _position = Duration.zero;
    onLoadingChanged?.call(true);
    onPositionChanged?.call(Duration.zero);
    onDurationChanged?.call(Duration.zero);
  }

  Future<void> _jouerFichierNatif(String path) async {
    final lecteur = _audioPlayer;
    if (lecteur == null) throw StateError('Lecteur natif indisponible.');

    await lecteur.setSource(DeviceFileSource(path));
    // Certains codecs (M4A, AAC) ne publient pas la durée tant que le média
    // n'est pas réellement ouvert : on la force après `setSource`.
    final duree = await lecteur.getDuration();
    if (duree != null && duree > Duration.zero) {
      _duration = duree;
      onDurationChanged?.call(duree);
    }
    await lecteur.resume();
  }

  Future<File> _ecrireFichierTemporaire(
    Uint8List octets,
    String? mimeType,
  ) async {
    _supprimerFichierTemporaire();
    final extension = extensionAudioDepuisContenu(octets) ??
        extensionAudioDepuisMime(mimeType);
    final fichier = File(
      '${Directory.systemTemp.path}/lecture_'
      '${DateTime.now().millisecondsSinceEpoch}.$extension',
    );
    await fichier.writeAsBytes(octets, flush: true);
    _fichierTemporaire = fichier;
    return fichier;
  }

  /// Durée réelle d'un fichier, sans démarrer la lecture.
  ///
  /// Utilisé à l'import : une durée `null` signifie « métadonnées illisibles »,
  /// jamais « fichier vide ». L'utilisateur peut tout de même envoyer le
  /// fichier ; le serveur revalidera la durée.
  Future<Duration?> durationOf(Uint8List octets, String? mimeType) async {
    if (octets.isEmpty) return null;
    if (kIsWeb) {
      return WebAudioPlayback.instance.durationOf(
        octets,
        mimeAudioEffectif(octets, mimeType),
      );
    }

    AudioPlayer? lecteur;
    File? fichier;
    try {
      // Fichier dédié : ne jamais toucher au fichier temporaire du lecteur
      // principal, qui peut être en cours de lecture.
      final extension = extensionAudioDepuisContenu(octets) ??
          extensionAudioDepuisMime(mimeType);
      fichier = File(
        '${Directory.systemTemp.path}/duree_'
        '${DateTime.now().millisecondsSinceEpoch}.$extension',
      );
      await fichier.writeAsBytes(octets, flush: true);
      lecteur = AudioPlayer();
      await lecteur.setSource(DeviceFileSource(fichier.path));
      return await lecteur.getDuration();
    } catch (_) {
      return null;
    } finally {
      await lecteur?.dispose();
      try {
        if (fichier != null && fichier.existsSync()) fichier.deleteSync();
      } catch (_) {}
    }
  }

  void _signalerErreur(Object e) {
    _isPlaying = false;
    _isPaused = false;
    _isLoading = false;
    onLoadingChanged?.call(false);

    if (e is PlatformException) {
      // Le fichier est lisible mais le décodeur de l'appareil le refuse
      // (AAC brut ADTS sur iOS, conteneur exotique…). Message utilisateur,
      // pas un code technique.
      onError?.call(messageAudioNonCompatible);
      return;
    }
    final detail = (e is DioException && e.response?.statusCode != null)
        ? 'le serveur a répondu ${e.response!.statusCode}'
        : '$e';
    onError?.call('Erreur de lecture : $detail');
  }

  /// Met en pause.
  Future<void> pause() async {
    if (!_isInitialized) return;
    try {
      if (kIsWeb) {
        await WebAudioPlayback.instance.pause();
      } else if (_isPlaying && !_isPaused) {
        await _audioPlayer!.pause();
      }
    } catch (e) {
      onError?.call('Erreur de pause : $e');
    }
  }

  /// Reprend la lecture.
  Future<void> resume() async {
    if (!_isInitialized) return;
    try {
      if (kIsWeb) {
        await WebAudioPlayback.instance.resume();
      } else if (_isPlaying && _isPaused) {
        await _audioPlayer!.resume();
      }
    } catch (e) {
      onError?.call('Erreur de reprise : $e');
    }
  }

  /// Arrête la lecture et remet la position à zéro.
  Future<void> stop() async {
    if (!_isInitialized) return;
    try {
      if (kIsWeb) {
        await WebAudioPlayback.instance.stop();
      } else {
        await _audioPlayer!.stop();
      }
      _isPlaying = false;
      _isPaused = false;
      _isLoading = false;
      _currentUrl = null;
      _position = Duration.zero;
      onPositionChanged?.call(Duration.zero);
    } catch (e) {
      debugPrint('❌ AudioFilePlayerService: arrêt: $e');
    }
  }

  Future<void> seek(Duration position) async {
    if (!_isInitialized) return;
    try {
      if (kIsWeb) {
        await WebAudioPlayback.instance.seek(position);
      } else {
        await _audioPlayer!.seek(position);
      }
    } catch (e) {
      onError?.call('Erreur de navigation : $e');
    }
  }

  Future<void> setVolume(double volume) async {
    if (!_isInitialized) return;
    try {
      if (kIsWeb) {
        await WebAudioPlayback.instance.setVolume(volume);
      } else {
        await _audioPlayer!.setVolume(volume.clamp(0.0, 1.0));
      }
    } catch (e) {
      debugPrint('❌ AudioFilePlayerService: volume: $e');
    }
  }

  void _supprimerFichierTemporaire() {
    final fichier = _fichierTemporaire;
    _fichierTemporaire = null;
    if (fichier != null) {
      try {
        if (fichier.existsSync()) fichier.deleteSync();
      } catch (_) {}
    }
  }

  // Getters
  bool get isAvailable => _isInitialized;
  bool get isPlaying => _isPlaying && !_isPaused;
  bool get isPaused => _isPaused;
  bool get isLoading => _isLoading;
  String? get currentUrl => _currentUrl;
  Duration get duration => _duration;
  Duration get position => _position;

  /// Libère le lecteur. Le widget ne l'appelle pas (service partagé) ; il est
  /// disponible pour un arrêt applicatif complet.
  void dispose() {
    stop();
    _supprimerFichierTemporaire();
    if (kIsWeb) {
      WebAudioPlayback.instance.dispose();
    } else {
      _audioPlayer?.dispose();
    }
    _audioPlayer = null;
    _isInitialized = false;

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
