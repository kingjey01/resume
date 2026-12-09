import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/upload/screens/record_audio_screen.dart';

/// Page d'enregistrement audio avec sélection de cours.
///
/// La même implémentation complète sert désormais Android, iOS et Web :
/// le stockage des brouillons est adapté à chaque plateforme (fichier local
/// sur mobile, IndexedDB sur Web).
class RecordingPage extends ConsumerStatefulWidget {
  const RecordingPage({super.key});

  @override
  ConsumerState<RecordingPage> createState() => _RecordingPageState();
}

class _RecordingPageState extends ConsumerState<RecordingPage> {
  @override
  Widget build(BuildContext context) {
    return const RecordAudioScreen();
  }
}
