// TÂCHE 75 — harnais de validation Web (IndexedDB, brouillons, audio, TTS).
// Ce fichier n'est pas utilisé par l'application.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/audio_draft_service.dart';
import 'package:resume_plus_clean/services/audio_draft_storage_web.dart';
import 'package:resume_plus_clean/services/web_audio_service.dart';
import 'package:resume_plus_clean/services/upload_keep_alive_web.dart';
import 'package:resume_plus_clean/services/background_upload_web.dart';

@JS('window')
external JSObject? get _window;

@JS('localStorage')
external JSObject? get _localStorage;

const String _persistKey = 'task75_pending_draft_id';

void _publish(String text) {
  _window?.setProperty('__reproResult'.toJS, text.toJS);
  _window?.setProperty('__task75Result'.toJS, text.toJS);
}

String? _getItem(String key) {
  final value = _localStorage?.callMethod('getItem'.toJS, key.toJS);
  if (value == null || value.isUndefinedOrNull) return null;
  return (value as JSString).toDart;
}

void _setItem(String key, String value) {
  _localStorage?.callMethod('setItem'.toJS, key.toJS, value.toJS);
}

void _removeItem(String key) {
  _localStorage?.callMethod('removeItem'.toJS, key.toJS);
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Task75App());
}

class _Task75App extends StatefulWidget {
  const _Task75App();

  @override
  State<_Task75App> createState() => _Task75AppState();
}

class _Task75AppState extends State<_Task75App> {
  String _result = 'En cours…';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final buffer = StringBuffer();
    try {
      final pendingId = _getItem(_persistKey);

      if (pendingId != null) {
        // ── Phase 2 : après rechargement, vérifier la persistance ────────
        final service = AudioDraftService();
        final draft = await service.getDraft(pendingId);
        final loaded = await service.loadDraftAudio(pendingId);
        final found =
            (await service.listDrafts()).any((d) => d.id == pendingId);
        await service.deleteDraft(pendingId);
        _removeItem(_persistKey);
        buffer.writeln(
          'PERSIST_RELOAD id=$pendingId draft_found=$found '
          'bytes=${loaded?.length} title=${draft?.title}',
        );
      } else {
        final bytes = Uint8List.fromList(
          List<int>.generate(2048, (i) => i % 256),
        );

        // 1. Stockage brut IndexedDB.
        final saved =
            await storageSaveAudio('diag-direct', bytes, 'audio/webm');
        final loaded = await storageLoadAudio('diag-direct', saved);
        final equal = loaded != null &&
            loaded.length == bytes.length &&
            listEquals(loaded, bytes);
        await storageDeleteAudio('diag-direct', saved);
        final afterDelete = await storageLoadAudio('diag-direct', saved);
        buffer.writeln(
          'direct_save=${saved ?? "null"} direct_load=${loaded?.length} '
          'direct_equal=$equal direct_after=${afterDelete == null ? "null" : afterDelete.length}',
        );

        // 2. Service de brouillons complet, CONSERVÉ pour le rechargement.
        final service = AudioDraftService();
        final id = 'diag-${DateTime.now().microsecondsSinceEpoch}';
        final draft = AudioDraft(
          id: id,
          audioBytes: bytes,
          mimeType: 'audio/webm',
          title: 'diagnostic',
          duration: 1,
        );
        final added = await service.addDraft(draft);
        final draftLoaded = added ? await service.loadDraftAudio(id) : null;
        _setItem(_persistKey, id);
        buffer.writeln(
          'PERSIST_FIRST id=$id added=$added load=${draftLoaded?.length} '
          'storage_error=${service.lastStorageError ?? "none"}',
        );

        // 3. Lecture audio Web réelle avec un WAV silencieux généré.
        try {
          final player = AudioPlayer();
          await player.play(BytesSource(_wavSilence()));
          await Future<void>.delayed(const Duration(milliseconds: 400));
          final duration = await player.getDuration();
          final state = player.state;
          buffer.writeln(
            'AUDIO_PLAY state=$state duration=${duration?.inMilliseconds}ms',
          );
          await player.stop();
          await player.dispose();
        } catch (e) {
          buffer.writeln('AUDIO_PLAY error=$e');
        }

        // 4. Synthèse vocale Web (initialisation seulement).
        final tts = WebAudioService();
        final ttsInit = await tts.initialize();
        buffer.writeln(
          'tts_init=$ttsInit tts_voices=${tts.getAvailableVoices().length}',
        );

        try {
          await UploadKeepAlive.begin();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await UploadKeepAlive.end();
          buffer.writeln('KEEPALIVE_OK');
        } catch (e) {
          buffer.writeln('KEEPALIVE_ERROR $e');
        }

        try {
          final bgSupported = await isBackgroundFetchSupported();
          final bgResult = await uploadEnArrierePlan(
            url: Uri.base.resolve('/diag-upload').toString(),
            filePath: null,
            bytes: Uint8List.fromList([1, 2, 3]),
            fileName: 'diag.webm',
            mimeType: 'audio/webm',
            fields: <String, String>{'idempotence_key': 'diag-bg'},
            headers: <String, String>{},
            taskId: 'diag-bg',
          );
          buffer.writeln(
            'BACKGROUND_FETCH supported=$bgSupported '
            'result=${bgResult == null ? "null" : "map"}',
          );
        } catch (e) {
          buffer.writeln('BACKGROUND_FETCH_ERROR $e');
        }
      }
    } catch (e, st) {
      buffer
        ..writeln('ERROR: $e')
        ..writeln('STACK:\n$st');
    }

    final text = buffer.toString();
    _publish(text);
    if (mounted) setState(() => _result = text);
  }

  Uint8List _wavSilence() {
    const sampleRate = 8000;
    const samples = 4000; // 0,5 s
    final builder = BytesBuilder();
    void writeString(String value) => builder.add(value.codeUnits);
    void writeU16(int value) =>
        builder.add([value & 0xFF, (value >> 8) & 0xFF]);
    void writeU32(int value) => builder.add([
          value & 0xFF,
          (value >> 8) & 0xFF,
          (value >> 16) & 0xFF,
          (value >> 24) & 0xFF,
        ]);

    writeString('RIFF');
    writeU32(36 + samples);
    writeString('WAVE');
    writeString('fmt ');
    writeU32(16);
    writeU16(1); // PCM
    writeU16(1); // mono
    writeU32(sampleRate);
    writeU32(sampleRate); // byte rate
    writeU16(1); // block align
    writeU16(8); // bits per sample
    writeString('data');
    writeU32(samples);
    builder.add(Uint8List(samples)..fillRange(0, samples, 128));
    return builder.toBytes();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              _result,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
      ),
    );
  }
}
