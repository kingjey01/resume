import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'push_diagnostic_screen.dart';
import 'push_diagnostic_stub.dart'
    if (dart.library.js_interop) 'push_diagnostic_web.dart';

/// Bouton temporaire de diagnostic Push Web (tâche 74).
///
/// Affiché uniquement sur Web/PWA. À retirer une fois le test terminé.
class PushDiagnosticFab extends StatefulWidget {
  const PushDiagnosticFab({super.key});

  @override
  State<PushDiagnosticFab> createState() => _PushDiagnosticFabState();
}

class _PushDiagnosticFabState extends State<PushDiagnosticFab> {
  bool _running = false;

  Future<void> _lancer() async {
    setState(() => _running = true);

    // Le diagnostic demande la permission DANS le geste utilisateur, avant
    // tout await réseau (exigence Safari iOS).
    final result = await runPushWebDiagnostic();

    if (!mounted) return;
    setState(() => _running = false);
    await showPushDiagnosticDialog(context, result);
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();

    return FloatingActionButton.extended(
      onPressed: _running ? null : _lancer,
      backgroundColor: Colors.deepOrange,
      foregroundColor: Colors.white,
      icon: _running
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : const Icon(Icons.wifi_tethering_rounded),
      label: Text(_running ? 'Diagnostic…' : 'Tester les notifications'),
    );
  }
}
