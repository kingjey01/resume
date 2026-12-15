import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Enregistrement Web direct via MediaRecorder.
///
/// Contrairement au blob final du greffon `record`, les chunks sont conservés
/// dans une liste Dart au fil de l'eau (`timeslice` 1 s). Si le navigateur
/// suspend ou arrête le MediaRecorder pendant un verrouillage d'écran, les
/// données déjà reçues restent disponibles et l'arrêt produit un fichier
/// exploitable au lieu de renvoyer « aucun fichier généré ».
class WebRecordingSession {
  web.MediaStream? _stream;
  web.MediaRecorder? _recorder;
  final List<web.Blob> _chunks = [];
  Completer<void>? _stopped;
  String _mime = 'audio/webm';
  bool _active = false;
  bool _paused = false;
  String? _lastError;

  bool get isActive => _active;
  bool get captureActive {
    final r = _recorder;
    return _active &&
        r != null &&
        (r.state == 'recording' || r.state == 'paused');
  }
  bool get isPaused => _paused;
  String get mimeType => _mime;
  int get chunksCount => _chunks.length;
  String? get lastError => _lastError;

  Future<void> start() async {
    _chunks.clear();
    _stopped = Completer<void>();
    _lastError = null;

    final contraintes = web.MediaStreamConstraints(audio: true.toJS);
    _stream = await web.window.navigator.mediaDevices
        .getUserMedia(contraintes)
        .toDart;

    const candidats = [
      'audio/webm;codecs=opus',
      'audio/webm',
      'audio/mp4',
      'audio/ogg;codecs=opus',
    ];
    _mime = candidats.firstWhere(
      (m) => web.MediaRecorder.isTypeSupported(m),
      orElse: () => '',
    );

    _recorder = _mime.isEmpty
        ? web.MediaRecorder(_stream!, web.MediaRecorderOptions())
        : web.MediaRecorder(
            _stream!,
            web.MediaRecorderOptions(mimeType: _mime),
          );
    if (_mime.isEmpty) _mime = _recorder!.mimeType;

    _recorder!.addEventListener(
      'dataavailable',
      ((web.Event evenement) {
        try {
          final donnees = (evenement as web.BlobEvent).data;
          if (donnees.size > 0) _chunks.add(donnees);
        } catch (e) {
          _lastError = 'Chunk audio illisible: $e';
        }
      }).toJS,
    );
    _recorder!.addEventListener(
      'error',
      ((web.Event _) {
        _lastError = 'Erreur MediaRecorder';
        _terminer();
      }).toJS,
    );
    _recorder!.addEventListener(
      'stop',
      ((web.Event _) {
        _active = false;
        _terminer();
      }).toJS,
    );

    // 1 seconde : chaque seconde capturée est déjà en mémoire Dart, même si
    // l'onglet est suspendu ou si MediaRecorder s'arrête au verrouillage.
    _recorder!.start(1000);
    _active = true;
    _paused = false;
  }

  void _terminer() {
    final c = _stopped;
    if (c != null && !c.isCompleted) c.complete();
  }

  Future<Uint8List?> stop() async {
    final recorder = _recorder;
    if (recorder == null) return _assembler();

    try {
      if (recorder.state != 'inactive') {
        // Demande le dernier chunk avant l'arrêt ; attend l'événement stop.
        try {
          recorder.requestData();
        } catch (_) {}
        recorder.stop();
        final c = _stopped;
        if (c != null) {
          await c.future.timeout(const Duration(seconds: 5), onTimeout: () {});
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
    } catch (e) {
      _lastError = 'Finalisation MediaRecorder: $e';
    }

    _active = false;
    _paused = false;
    // Si le navigateur n'a pas émis dataavailable avant stop, tentative de
    // récupération du blob complet via le dernier état n'est pas possible :
    // on assemble au moins les chunks déjà reçus.
    final bytes = await _assembler();
    _liberer();
    return bytes;
  }

  Future<Uint8List?> _assembler() async {
    if (_chunks.isEmpty) return null;
    try {
      final parts = _chunks.cast<web.BlobPart>().toList().toJS;
      final blob = web.Blob(parts, web.BlobPropertyBag(type: _mime));
      final buffer = await blob.arrayBuffer().toDart;
      return buffer.toDart.asUint8List();
    } catch (e) {
      _lastError = 'Assemblage des chunks: $e';
      return null;
    }
  }

  void _liberer() {
    try {
      _stream?.getTracks().toDart.forEach((piste) => piste.stop());
    } catch (_) {}
    _stream = null;
    _recorder = null;
  }

  void pause() {
    final r = _recorder;
    if (r != null && r.state == 'recording') {
      r.pause();
      _paused = true;
    }
  }

  void resume() {
    final r = _recorder;
    if (r != null && r.state == 'paused') {
      r.resume();
      _paused = false;
    }
  }

  void dispose() {
    _liberer();
    _active = false;
  }
}
