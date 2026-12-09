import 'push_diagnostic_result.dart';

/// Version non-Web du diagnostic (tâche 74 — temporaire).
Future<PushDiagnosticResult> runPushWebDiagnostic() async {
  return PushDiagnosticResult(
    generatedAt: DateTime.now(),
    steps: const [
      PushDiagnosticStep(
        label: 'Plateforme',
        ok: false,
        detail: 'Diagnostic disponible uniquement sur Web/PWA.',
      ),
    ],
  );
}
