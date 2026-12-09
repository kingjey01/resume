import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'push_diagnostic_result.dart';

/// Affiche le rapport de diagnostic Push Web (tâche 74 — temporaire).
Future<void> showPushDiagnosticDialog(
  BuildContext context,
  PushDiagnosticResult result,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => PushDiagnosticDialog(result: result),
  );
}

class PushDiagnosticDialog extends StatefulWidget {
  final PushDiagnosticResult result;

  const PushDiagnosticDialog({super.key, required this.result});

  @override
  State<PushDiagnosticDialog> createState() => _PushDiagnosticDialogState();
}

class _PushDiagnosticDialogState extends State<PushDiagnosticDialog> {
  bool _copied = false;

  Future<void> _copy(String text, String confirmation) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(confirmation), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = widget.result;

    return AlertDialog(
      title: const Text('Diagnostic Push Web'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tâche 74 — instrumentation temporaire. '
                'Aucun token n\'est enregistré dans Django.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
              const SizedBox(height: 14),
              ...result.steps.map(
                (step) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        step.ok
                            ? Icons.check_circle_rounded
                            : Icons.error_rounded,
                        color: step.ok ? Colors.green : theme.colorScheme.error,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              step.label,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            SelectableText(
                              step.detail,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (result.hasToken) ...[
                const Divider(height: 24),
                Text(
                  'Token FCM (donnée sensible)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'À utiliser uniquement pour l\'envoi de test depuis Firebase '
                  'Console. Ne pas partager.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    result.token!,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _copy(
                      result.token!,
                      _copied ? 'Token copié de nouveau.' : 'Token copié.',
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copier le token'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => _copy(
            result.toPlainText(),
            'Rapport copié dans le presse-papiers.',
          ),
          icon: const Icon(Icons.description_outlined, size: 18),
          label: const Text('Copier le rapport'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
