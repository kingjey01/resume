import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/fcm_service.dart';
import 'package:resume_plus_clean/services/snackbar_service.dart';

/// Bouton d'activation des notifications Push Web (tâche 73).
///
/// Le navigateur exige une action utilisateur pour afficher la demande de
/// permission : ce widget est donc le seul endroit où le prompt est déclenché
/// sur Web. Sur Android/iOS, il ne s'affiche pas (le flux natif est inchangé).
class WebPushActivationTile extends StatefulWidget {
  const WebPushActivationTile({super.key});

  @override
  State<WebPushActivationTile> createState() => _WebPushActivationTileState();
}

class _WebPushActivationTileState extends State<WebPushActivationTile> {
  final FcmService _fcm = FcmService();

  AuthorizationStatus? _status;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    if (!kIsWeb) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    await _fcm.initialize();
    final status = await _fcm.webNotificationStatus();
    if (!mounted) return;
    setState(() {
      _status = status;
      _loading = false;
    });
  }

  Future<void> _activer() async {
    if (_busy) return;
    setState(() => _busy = true);

    final ok = await _fcm.requestWebPushPermissionAndRegister();
    await _charger();
    if (!mounted) return;
    setState(() => _busy = false);

    if (ok) {
      SnackbarService.showSuccess(
        'Notifications activées sur ce navigateur.',
      );
    } else if (!_fcm.isWebNotificationSupported) {
      SnackbarService.show(
        'Ce navigateur ne permet pas les notifications Web. Sur iPhone, '
        'installez Muhtasari+ sur l\'écran d\'accueil (iOS 16.4+).',
        isError: true,
      );
    } else if (_status == AuthorizationStatus.denied) {
      SnackbarService.show(
        'Notifications bloquées par le navigateur. Autorisez-les dans les '
        'réglages du site, puis réessayez.',
        isError: true,
      );
    } else {
      SnackbarService.show(
        'Notifications non activées. Vérifiez la configuration Firebase.',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();

    final theme = Theme.of(context);

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Text('Vérification des notifications…'),
          ],
        ),
      );
    }

    if (!_fcm.isWebNotificationSupported) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ce navigateur ne permet pas les notifications Web.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
          if (defaultTargetPlatform == TargetPlatform.iOS)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Sur iPhone, ajoutez Muhtasari+ à l\'écran d\'accueil '
                '(iOS 16.4 ou plus), puis ouvrez l\'application depuis cette '
                'icône. Safari dans un onglet ne prend pas en charge le push.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withOpacity(0.7),
                ),
              ),
            ),
        ],
      );
    }

    if (!_fcm.isWebPushConfigured) {
      return Text(
        'Notifications Web indisponibles : la configuration Firebase n\'a pas '
        'été chargée. Rechargez la page ou contactez le support.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      );
    }

    final accordee = _status == AuthorizationStatus.authorized;
    final refusee = _status == AuthorizationStatus.denied;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              accordee
                  ? Icons.check_circle_rounded
                  : refusee
                      ? Icons.block_rounded
                      : Icons.notifications_none_rounded,
              color: accordee
                  ? Colors.green
                  : refusee
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                accordee
                    ? 'Notifications activées sur ce navigateur.'
                    : refusee
                        ? 'Notifications bloquées par le navigateur.'
                        : 'Recevez une alerte lors des nouveaux résumés, '
                            'validations et paiements.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        if (refusee)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Autorisez les notifications pour ce site dans les réglages du '
              'navigateur, puis appuyez sur « Réessayer ».',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (defaultTargetPlatform == TargetPlatform.iOS)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Sur iPhone, ajoutez d\'abord Muhtasari+ à l\'écran d\'accueil '
              '(iOS 16.4 ou plus), puis ouvrez l\'application depuis cette '
              'icône pour activer les notifications.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withOpacity(0.7),
              ),
            ),
          ),
        if (!accordee) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy ? null : _activer,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.notifications_active_rounded, size: 18),
              label: Text(refusee ? 'Réessayer' : 'Activer les notifications'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
