import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'web_blob_reader_stub.dart'
    if (dart.library.js_interop) 'web_blob_reader_web.dart';
import 'wake_lock_service.dart';
import 'web_recording_stub.dart'
    if (dart.library.js_interop) 'web_recording_web.dart' as web_rec;

/// Service d'enregistrement audio universel (Mobile + Web)
/// Utilise le package 'record' version 5.x
class MobileAudioRecorder {
  static final MobileAudioRecorder _instance = MobileAudioRecorder._internal();
  factory MobileAudioRecorder() => _instance;
  MobileAudioRecorder._internal();

  final AudioRecorder _recorder = AudioRecorder();
  final web_rec.WebRecordingSession _webSession = web_rec.WebRecordingSession();
  bool _isRecording = false;
  bool _isPaused = false;
  String? _currentPath;
  DateTime? _recordingStartTime;
  String _webMimeType = 'audio/webm';

  // Callbacks
  VoidCallback? onStart;
  VoidCallback? onStop;
  VoidCallback? onPause;
  VoidCallback? onResume;
  Function(String)? onError;
  Function(String)? onDebug;
  Function(Uint8List, String)? onRecordingComplete;

  /// Vérifier et demander les permissions microphone
  Future<bool> _checkAndRequestPermissions() async {
    if (kIsWeb) {
      onDebug?.call('🌐 Web: Permissions gérées par le navigateur');
      return true;
    }

    try {
      var status = await Permission.microphone.status;
      onDebug?.call('📱 Permission microphone actuelle: $status');

      if (status.isGranted) {
        return true;
      }

      // ON DEMANDE TOUJOURS, QUEL QUE SOIT L'ÉTAT DE DÉPART.
      //
      // Avant, la demande n'était faite que si le statut valait EXACTEMENT
      // `isDenied`. Sur iOS, un accès jamais demandé peut remonter autre chose
      // — `restricted`, par exemple — et le code retombait alors sur le
      // `return false` final SANS avoir rien demandé. Résultat sur le
      // téléphone : aucune boîte de dialogue, et l'écran affichait seulement
      // « Impossible de démarrer l'enregistrement » — l'utilisateur n'avait
      // aucune chance d'accorder l'accès.
      //
      // `request()` est sûr dans tous les cas : si l'accès est déjà accordé il
      // ne fait rien, s'il est refusé définitivement il rend la main
      // immédiatement sans dialogue.
      onDebug?.call('📱 Demande de permission microphone...');
      status = await Permission.microphone.request();
      onDebug?.call('📱 Résultat de la demande: $status');

      if (status.isGranted) {
        return true;
      }

      // RECOURS : LE GREFFON QUI ENREGISTRE RÉELLEMENT.
      //
      // Sur iOS 17 et suivants, `permission_handler` interroge encore
      // `AVAudioSession.recordPermission`, une API DÉPRÉCIÉE : elle peut
      // répondre « refusé » sans jamais présenter la demande — ce qui donne
      // exactement ce qui a été constaté, « Permission microphone non
      // accordée » alors qu'aucune boîte de dialogue n'a été montrée.
      //
      // Le greffon `record` (record_darwin), lui, passe par l'API moderne
      // `AVAudioApplication.requestRecordPermission`. Et c'est de toute façon
      // LUI qui enregistrera : c'est donc à lui de demander l'accès.
      try {
        onDebug?.call(
            '📱 Recours : demande d\'accès par le greffon d\'enregistrement');
        if (await _recorder.hasPermission()) {
          onDebug?.call('📱 Accès accordé par le greffon d\'enregistrement');
          return true;
        }
      } catch (e) {
        onDebug?.call('📱 Le greffon n\'a pas pu demander l\'accès: $e');
      }

      onError?.call(status.isPermanentlyDenied
          ? 'Accès au microphone refusé. Autorisez-le dans Réglages → '
              'Muhtasari+ → Microphone.'
          : 'Permission microphone non accordée.');
      return false;
    } catch (e) {
      onError?.call('Erreur permissions: $e');
      return false;
    }
  }

  /// Obtenir le chemin du fichier d'enregistrement
  Future<String> _getRecordingPath() async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    if (kIsWeb) {
      return 'recording_$timestamp.wav';
    }

    // LES DOCUMENTS, PAS LE TEMPORAIRE (tâche 40, §4).
    //
    // L'enregistrement allait dans le dossier TEMPORAIRE, que le système peut
    // purger à tout moment — au moindre manque de place, ou après quelques
    // jours. Un enregistrement de cours interrompu, ou dont l'envoi échoue,
    // pouvait donc disparaître sans que personne ne l'ait demandé.
    //
    // Les documents de l'application ne sont jamais purgés par le système :
    // le fichier survit à une interruption, et il est encore là pour la
    // reprise d'envoi de l'étape C.
    final dossier = await getApplicationDocumentsDirectory();
    return '${dossier.path}/recording_$timestamp.m4a';
  }

  /// Diagnostic des capacités d'enregistrement
  Future<Map<String, dynamic>> diagnose() async {
    final diagnosis = <String, dynamic>{};

    try {
      onDebug?.call('🔍 Début du diagnostic...');

      diagnosis['platform'] = kIsWeb ? 'Web' : 'Mobile';
      diagnosis['isWeb'] = kIsWeb;

      final hasPermission = await _recorder.hasPermission();
      diagnosis['hasPermission'] = hasPermission;

      // Tester les encodeurs disponibles. Sur Web, MediaRecorder supporte
      // généralement Opus/WebM (Chrome, Android) et AAC/MP4 (Safari).
      final supportedEncoders = <String>[];
      final encoders = kIsWeb
          ? [AudioEncoder.opus, AudioEncoder.aacLc, AudioEncoder.wav]
          : [AudioEncoder.wav, AudioEncoder.aacLc];

      for (final encoder in encoders) {
        try {
          if (await _recorder.isEncoderSupported(encoder)) {
            supportedEncoders.add(encoder.name);
          }
        } catch (_) {}
      }

      diagnosis['supportedEncoders'] = supportedEncoders;
      diagnosis['success'] = true;
      diagnosis['canRecord'] = hasPermission && supportedEncoders.isNotEmpty;

      onDebug?.call(
          '✅ Diagnostic terminé: canRecord=${diagnosis['canRecord']}, encoders=$supportedEncoders');
    } catch (e) {
      diagnosis['success'] = false;
      diagnosis['error'] = e.toString();
      diagnosis['canRecord'] = false;
      onError?.call('Erreur de diagnostic: $e');
    }

    return diagnosis;
  }

  /// Démarrer l'enregistrement
  Future<bool> startRecording() async {
    if (kIsWeb) return _startWebRecording();
    try {
      onDebug?.call('🎤 Démarrage de l\'enregistrement...');

      // 1. Vérifier les permissions
      final hasPermission = await _checkAndRequestPermissions();
      if (!hasPermission) {
        onError?.call('Permission microphone non accordée');
        return false;
      }

      // 2. Diagnostic
      final diagnosis = await diagnose();
      if (!diagnosis['canRecord']) {
        onError?.call(
            'Impossible d\'enregistrer: ${diagnosis['error'] ?? 'Système incompatible'}');
        return false;
      }

      // 3. Arrêter tout enregistrement en cours
      if (await _recorder.isRecording()) {
        onDebug?.call('⏹️ Arrêt de l\'enregistrement précédent...');
        await _recorder.stop();
      }

      // 4. Préparer le chemin du fichier
      _currentPath = await _getRecordingPath();
      onDebug?.call('📁 Chemin d\'enregistrement: $_currentPath');

      // 5. Configuration - Record 5.x API
      //
      // Sur Web, choisir un encodeur réellement supporté par MediaRecorder :
      // Opus/WebM (Chrome, Edge, Android), puis AAC/MP4 (Safari), puis WAV.
      var encoder = AudioEncoder.aacLc;
      if (kIsWeb) {
        encoder = AudioEncoder.opus;
        _webMimeType = 'audio/webm';
        if (!await _recorder.isEncoderSupported(encoder)) {
          encoder = AudioEncoder.aacLc;
          _webMimeType = 'audio/mp4';
          if (!await _recorder.isEncoderSupported(encoder)) {
            encoder = AudioEncoder.wav;
            _webMimeType = 'audio/wav';
          }
        }
        onDebug?.call('🌐 Encodeur Web: $encoder ($_webMimeType)');
      }

      final config = RecordConfig(
        encoder: encoder,
        // Tâche 79 §12 — 128 kbps mono produisait ~60-80 Mo pour un cours de
        // 90 minutes, dont l'envoi mobile durait plusieurs minutes et était
        // interrompu par la suspension du navigateur/app. 48 kbps mono suffit
        // largement à la transcription (Deepgram) et réduit le fichier de
        // moitié sans changer le format ni la compatibilité.
        bitRate: 48000,
        sampleRate: 44100,
        numChannels: 1,
        // Désactiver les fonctionnalités qui peuvent causer des problèmes
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
      );

      onDebug?.call('🎙️ Démarrage enregistrement...');

      await _recorder.start(config, path: _currentPath!);

      // Vérifier que l'enregistrement a démarré
      await Future.delayed(const Duration(milliseconds: 300));
      final isActuallyRecording = await _recorder.isRecording();

      if (!isActuallyRecording) {
        onError?.call('L\'enregistrement n\'a pas pu démarrer');
        return false;
      }

      _isRecording = true;
      _isPaused = false;
      _recordingStartTime = DateTime.now();

      onDebug?.call('✅ Enregistrement démarré avec succès');
      onStart?.call();

      return true;
    } catch (e) {
      onError?.call('Erreur lors du démarrage: $e');
      onDebug?.call('❌ Erreur: $e');
      return false;
    }
  }

  Future<bool> _startWebRecording() async {
    try {
      onDebug?.call('🌐 Démarrage MediaRecorder Web (chunks conservés)');
      if (_webSession.isActive) {
        await _webSession.stop();
      }
      // Wake Lock avant le micro : l'écran reste allumé si le navigateur
      // l'autorise. En cas de refus, la capture démarre quand même, mais
      // l'utilisateur en est informé par le modal.
      final wakeLockOk = await WakeLockService.instance.request();
      onDebug?.call(wakeLockOk
          ? '💡 Wake Lock actif (écran maintenu allumé)'
          : '⚠️ Wake Lock indisponible/refusé : ${WakeLockService.instance.lastError ?? "non supporté"}');
      await _webSession.start();
      _webMimeType =
          _webSession.mimeType.isEmpty ? 'audio/webm' : _webSession.mimeType;
      _currentPath = await _getRecordingPath();
      _isRecording = _webSession.isActive;
      _isPaused = false;
      _recordingStartTime = DateTime.now();
      if (!_isRecording) {
        await WakeLockService.instance.release();
        onError?.call('Le navigateur n\'a pas démarré l\'enregistrement.');
        return false;
      }
      onDebug?.call('✅ Enregistrement Web démarré ($_webMimeType)');
      onStart?.call();
      return true;
    } catch (e) {
      await WakeLockService.instance.release();
      onError?.call('Impossible de démarrer l\'enregistrement: $e');
      return false;
    }
  }

  Future<void> _stopWebRecording() async {
    if (!_isRecording &&
        !_webSession.isActive &&
        _webSession.chunksCount == 0) {
      onDebug?.call('⚠️ Aucun enregistrement en cours');
      return;
    }
    onDebug?.call('⏹️ Arrêt MediaRecorder Web...');
    final bytes = await _webSession.stop();
    _isRecording = false;
    _isPaused = false;
    final mime =
        _webSession.mimeType.isEmpty ? 'audio/webm' : _webSession.mimeType;
    if (bytes != null && bytes.isNotEmpty) {
      onDebug?.call('📊 Enregistrement Web finalisé: ${bytes.length} octets '
          '(${_webSession.chunksCount} chunks)');
      _webMimeType = mime;
      onRecordingComplete?.call(bytes, mime);
    } else {
      final detail = _webSession.lastError;
      onError?.call(
        detail != null
            ? 'Enregistrement non finalisé : $detail'
            : 'Aucune donnée audio capturée (${_webSession.chunksCount} chunk(s)). '
                'Le navigateur a peut-être interrompu le micro pendant le verrouillage.',
      );
    }
    await WakeLockService.instance.release();
    onStop?.call();
  }

  /// Arrêter l'enregistrement
  Future<void> stopRecording() async {
    if (kIsWeb) {
      await _stopWebRecording();
      return;
    }
    try {
      if (!_isRecording) {
        onDebug?.call('⚠️ Aucun enregistrement en cours');
        return;
      }

      onDebug?.call('⏹️ Arrêt de l\'enregistrement...');

      final path = await _recorder.stop();

      _isRecording = false;
      _isPaused = false;

      if (path != null && path.isNotEmpty) {
        onDebug?.call('✅ Enregistrement terminé: $path');

        if (kIsWeb) {
          // `record_web` renvoie une URL `blob:` : on télécharge les octets
          // réels au lieu de convertir l'URL en texte (ancien comportement).
          final webBytes = await readBlobBytes(path);
          if (webBytes != null && webBytes.isNotEmpty) {
            onDebug?.call('📊 Enregistrement Web: ${webBytes.length} octets');
            onRecordingComplete?.call(webBytes, _webMimeType);
          } else {
            onError?.call('Impossible de lire l\'enregistrement audio.');
          }
        } else {
          await _readAndSendFile(path);
        }
      } else {
        onError?.call('Aucun fichier généré');
      }

      onStop?.call();
    } catch (e) {
      onError?.call('Erreur lors de l\'arrêt: $e');
      onDebug?.call('❌ Erreur: $e');
    }
  }

  /// Lire un fichier audio et envoyer les bytes (mobile uniquement)
  Future<void> _readAndSendFile(String path) async {
    if (kIsWeb) return;

    try {
      final file = File(path);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        onDebug?.call('📊 Taille du fichier: ${bytes.length} bytes');

        final mimeType = path.endsWith('.m4a')
            ? 'audio/mp4'
            : path.endsWith('.aac')
                ? 'audio/aac'
                : path.endsWith('.wav')
                    ? 'audio/wav'
                    : 'audio/mpeg';

        onRecordingComplete?.call(bytes, mimeType);
      } else {
        onError?.call('Fichier non trouvé: $path');
      }
    } catch (e) {
      onError?.call('Erreur lecture fichier: $e');
    }
  }

  /// Mettre en pause l'enregistrement
  Future<void> pauseRecording() async {
    if (kIsWeb) {
      _webSession.pause();
      _isPaused = _webSession.isPaused;
      if (_isPaused) onPause?.call();
      return;
    }
    try {
      if (!_isRecording || _isPaused) {
        return;
      }

      await _recorder.pause();
      _isPaused = true;

      onDebug?.call('⏸️ Enregistrement mis en pause');
      onPause?.call();
    } catch (e) {
      onError?.call('Erreur lors de la pause: $e');
    }
  }

  /// Reprendre l'enregistrement
  Future<void> resumeRecording() async {
    if (kIsWeb) {
      _webSession.resume();
      _isPaused = _webSession.isPaused;
      if (!_isPaused) onResume?.call();
      return;
    }
    try {
      if (!_isRecording || !_isPaused) {
        return;
      }

      await _recorder.resume();
      _isPaused = false;

      onDebug?.call('▶️ Enregistrement repris');
      onResume?.call();
    } catch (e) {
      onError?.call('Erreur lors de la reprise: $e');
    }
  }

  /// Obtenir le chemin du dernier enregistrement
  String? get currentPath => _currentPath;

  /// Vérifier si un enregistrement est en cours
  bool get isRecording => _isRecording;

  /// Vrai si le MediaRecorder Web capture encore réellement.
  bool get isCaptureActive => kIsWeb ? _webSession.captureActive : _isRecording;

  /// Vérifier si l'enregistrement est en pause
  bool get isPaused => _isPaused;

  /// Obtenir la date de début d'enregistrement
  DateTime? get recordingStartTime => _recordingStartTime;

  /// Réinitialiser l'état sans détruire le recorder (pour réutilisation)
  void reset() {
    if (kIsWeb) {
      _webSession.dispose();
      unawaited(WakeLockService.instance.release());
    }
    _isRecording = false;
    _isPaused = false;
    _currentPath = null;
    _recordingStartTime = null;
  }

  /// Nettoyer les ressources - NE PAS appeler depuis les widgets
  void dispose() {
    reset();
  }

  /// Dispose complet - uniquement pour fermeture de l'app
  Future<void> disposeCompletely() async {
    try {
      await _recorder.dispose();
    } catch (e) {
      // Ignorer les erreurs si déjà disposé
    }
  }
}
