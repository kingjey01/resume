// TÂCHE 74 — reproduction isolée de l'initialisation Firebase Web.
// Fichier temporaire, non utilisé par l'application.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/fcm_web_settings_web.dart';

@JS('window')
external JSObject? get _window;

void _publish(String text) {
  _window?.setProperty('__reproResult'.toJS, text.toJS);
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _ReproApp());
}

class _ReproApp extends StatefulWidget {
  const _ReproApp();

  @override
  State<_ReproApp> createState() => _ReproAppState();
}

class _ReproAppState extends State<_ReproApp> {
  String _result = 'En cours…';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final buffer = StringBuffer();
    try {
      final settings = FirebaseWebSettings.read();
      buffer.writeln('configured=${settings.configured}');
      buffer.writeln('options_present=${settings.options != null}');
      buffer.writeln('vapid_len=${settings.vapidKey?.length}');
      buffer.writeln('apps_avant: non interrogé (bug Safari)');

      try {
        await Firebase.initializeApp(options: settings.options);
      } on FirebaseException catch (e) {
        if (e.code != 'duplicate-app') rethrow;
      }

      buffer.writeln('INIT_OK apps=${Firebase.apps.length}');
      if (Firebase.apps.isNotEmpty) {
        buffer.writeln('project=${Firebase.apps.first.options.projectId}');
      }

      if (settings.vapidKey != null) {
        try {
          final token = await FirebaseMessaging.instance.getToken(
            vapidKey: settings.vapidKey,
          );
          buffer.writeln('TOKEN_OK len=${token?.length}');
        } catch (e, st) {
          buffer
            ..writeln('TOKEN_ERROR: $e')
            ..writeln('TOKEN_STACK:\n$st');
        }
      }
    } catch (e, st) {
      buffer
        ..writeln('INIT_ERROR: $e')
        ..writeln('INIT_STACK:\n$st');
    }

    final text = buffer.toString();
    _publish(text);
    if (mounted) setState(() => _result = text);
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
