/// Résultat du diagnostic Push Web (tâche 74 — temporaire).
class PushDiagnosticStep {
  final String label;
  final bool ok;
  final String detail;

  const PushDiagnosticStep({
    required this.label,
    required this.ok,
    required this.detail,
  });
}

class PushDiagnosticResult {
  final List<PushDiagnosticStep> steps;
  final String? token;
  final DateTime generatedAt;

  const PushDiagnosticResult({
    required this.steps,
    required this.generatedAt,
    this.token,
  });

  bool get hasToken => token != null && token!.isNotEmpty;

  String toPlainText() {
    final buffer = StringBuffer()
      ..writeln('Diagnostic Push Web Mutasari Plus')
      ..writeln(generatedAt.toIso8601String())
      ..writeln();

    for (final step in steps) {
      buffer.writeln(
        '${step.ok ? "[OK]" : "[ECHEC]"} ${step.label}: ${step.detail}',
      );
    }

    if (hasToken) {
      buffer
        ..writeln()
        ..writeln('TOKEN FCM (donnée sensible) :')
        ..writeln(token);
    }
    return buffer.toString();
  }
}
