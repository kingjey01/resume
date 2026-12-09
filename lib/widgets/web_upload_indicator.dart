import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:resume_plus_clean/features/upload/models/audio_upload_messages.dart';
import 'package:resume_plus_clean/features/upload/screens/audio_sessions_screen.dart';
import 'package:resume_plus_clean/services/audio_upload_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Bandeau global visible pendant un envoi audio, sur toutes les pages de la
/// PWA (tâche 77). Il permet de suivre et rouvrir l'envoi après navigation.
class WebUploadIndicator extends StatefulWidget {
  const WebUploadIndicator({super.key});

  @override
  State<WebUploadIndicator> createState() => _WebUploadIndicatorState();
}

class _WebUploadIndicatorState extends State<WebUploadIndicator> {
  AudioUploadSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = AudioUploadService.instance.active.value;
    AudioUploadService.instance.active.addListener(_onStateChanged);
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() => _snapshot = AudioUploadService.instance.active.value);
  }

  @override
  void dispose() {
    AudioUploadService.instance.active.removeListener(_onStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();

    final snapshot = _snapshot;
    if (snapshot == null || !snapshot.enCours) return const SizedBox.shrink();

    final progress = snapshot.progress;
    return Padding(
      // Le bandeau est inséré dans la colonne de la page (plus de Positioned) :
      // il réserve sa hauteur réelle et ne recouvre aucun bouton.
      padding: EdgeInsets.fromLTRB(
        12,
        MediaQuery.of(context).padding.top + 8,
        12,
        8,
      ),
      child: Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      color: Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const AudioSessionsScreen(),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.cloud_upload_rounded,
                      color: AppTheme.primaryBlue, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      // Message unique, identique sur Android, iOS et PWA.
                      audioUploadWarningText,
                      softWrap: true,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    progress == null
                        ? '…'
                        : '${(progress * 100).clamp(0, 100).round()}%',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.12),
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppTheme.primaryBlue,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
