import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:resume_plus_clean/services/fcm_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Gestion réelle des notifications : statut de l'autorisation, activation,
/// instructions selon la plateforme, ré-enregistrement du jeton.
class NotificationSettingsCard extends StatefulWidget {
  const NotificationSettingsCard({super.key});

  @override
  State<NotificationSettingsCard> createState() =>
      _NotificationSettingsCardState();
}

class _NotificationSettingsCardState extends State<NotificationSettingsCard>
    with WidgetsBindingObserver {
  String _status = 'loading';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _rafraichir();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _rafraichir(silent: true);
  }

  Future<void> _rafraichir({bool silent = false}) async {
    if (!silent && mounted) setState(() => _status = 'loading');
    String statut;
    try {
      if (!kIsWeb) {
        final s = await Permission.notification.status;
        if (s.isGranted) {
          statut = 'granted';
        } else if (s.isPermanentlyDenied || s.isRestricted) {
          statut = 'denied';
        } else if (s.isDenied) {
          statut = 'notDetermined';
        } else {
          statut = 'unsupported';
        }
      } else {
        statut = await FcmService().notificationPermissionStatus();
      }
      if (statut == 'granted') {
        // S'assure que le jeton est bien enregistré (sans redemander).
        try {
          await FcmService().registerWebTokenIfAlreadyGranted();
        } catch (_) {}
      }
    } catch (_) {
      statut = 'unsupported';
    }
    if (!mounted) return;
    setState(() {
      _status = statut;
      if (silent && statut == 'notDetermined') _status = 'notDetermined';
    });
  }

  Future<void> _activer() async {
    setState(() => _busy = true);
    String statut;
    if (kIsWeb) {
      statut = await FcmService().requestNotificationPermission();
      if (statut == 'default') statut = 'notDetermined';
      setState(() => _status = statut);
    } else {
      final s = await Permission.notification.request();
      if (s.isGranted) {
        try {
          await FcmService().registerCurrentUserToken();
        } catch (_) {}
        statut = 'granted';
      } else if (s.isPermanentlyDenied || s.isDenied) {
        statut = 'denied';
      } else {
        statut = 'notDetermined';
      }
      if (!mounted) return;
      setState(() => _status = statut);
    }
    if (mounted) setState(() => _busy = false);
    await _rafraichir(silent: true);
  }

  Future<void> _ouvrirParametres() async {
    if (kIsWeb) {
      await _rafraichir();
      return;
    }
    await openAppSettings();
    await _rafraichir(silent: true);
  }

  Widget _statutBadge(String label, Color color, IconData icon) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(label,
              style: TextStyle(
                  color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.notifications_active_rounded,
                color: AppTheme.primaryBlue, size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Notifications',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            if (_status == 'granted')
              _statutBadge(
                  'Activées', AppTheme.success, Icons.check_circle_outline)
            else if (_status == 'denied')
              _statutBadge('Bloquées', AppTheme.error, Icons.block_rounded),
          ],
        ),
        const SizedBox(height: 12),
        if (_status == 'loading')
          const Center(
              child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(strokeWidth: 2)))
        else if (_status == 'granted') ...[
          Text(
            'Les notifications sont activées. Vous recevrez les informations sur '
            "l'évolution de la transcription, la disponibilité des résumés, les "
            'résultats de traitement, les confirmations de paiement importantes '
            'et les informations utiles sur votre compte.',
            style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withOpacity(0.75)),
          ),
          const SizedBox(height: 8),
          Text(
            "Pour modifier cette autorisation, ouvrez les paramètres de votre appareil → Applications → Muhtasari+ → Notifications.",
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.6)),
          ),
        ] else if (_status == 'unsupported') ...[
          Text(
            "Les notifications ne sont pas prises en charge dans cet environnement.",
            style: theme.textTheme.bodySmall,
          ),
        ] else ...[
          Text(
            "Activez les notifications pour rester informé de l'évolution de vos "
            "traitements et recevoir les informations importantes concernant votre compte.",
            style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withOpacity(0.75)),
          ),
          const SizedBox(height: 8),
          Text(
            'Elles signalent notamment : l’évolution de la transcription, la '
            'disponibilité d’un résumé généré, les résultats d’un traitement, '
            'les confirmations de paiement importantes et les informations utiles '
            'sur votre compte.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurface.withOpacity(0.6)),
          ),
          if (_status == 'denied') ...[
            const SizedBox(height: 12),
            const Text(
              'Les notifications sont bloquées par votre appareil. Pour les '
              'réactiver :\n1. Ouvrez les paramètres du téléphone.\n'
              '2. Applications → Muhtasari+ → Notifications.\n3. Autorisez les notifications.',
              style: TextStyle(fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : _ouvrirParametres,
              icon: const Icon(Icons.settings_rounded, size: 18),
              label: const Text('Ouvrir les paramètres'),
            ),
          ] else ...[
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
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.notifications_active_rounded, size: 18),
                label: const Text('Activer les notifications'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
            if (kIsWeb) ...[
              const SizedBox(height: 8),
              Text(
                "Sur PWA : autorisez les notifications dans les réglages du navigateur "
                "(site → Notifications) ou installez l'application sur l'écran d'accueil.",
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withOpacity(0.55)),
              ),
            ],
          ],
        ],
      ],
    );
  }
}
