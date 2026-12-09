import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:resume_plus_clean/services/fcm_service.dart';
import 'package:resume_plus_clean/services/snackbar_service.dart';

/// Invitation à activer les notifications Push Web (tâche 74).
///
/// Affichée une seule fois, à l'arrivée sur l'écran principal de la PWA.
/// La demande de permission est déclenchée par le bouton « Activer », dans le
/// geste utilisateur, comme l'exigent Safari iOS et les bonnes pratiques.
const String _promptShownKey = 'web_push_permission_prompt_v1';

Future<void> maybeShowWebPushPermissionPrompt(BuildContext context) async {
  if (!kIsWeb) return;

  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_promptShownKey) == true) return;

  final fcm = FcmService();
  await fcm.initialize();

  // Configuration absente ou API non disponible : ne pas marquer comme vu,
  // pour pouvoir proposer plus tard si la PWA est installée/configurée.
  if (!fcm.isWebPushConfigured || !fcm.isWebNotificationSupported) {
    return;
  }

  final status = await fcm.webNotificationStatus();

  // Déjà autorisé : enregistrer silencieusement le token (sans prompt).
  if (status == AuthorizationStatus.authorized) {
    await prefs.setBool(_promptShownKey, true);
    await fcm.registerWebTokenIfAlreadyGranted();
    return;
  }

  // Déjà refusé : ne pas harceler ; l'écran Paramètres explique la marche à
  // suivre si l'utilisateur change d'avis.
  if (status != AuthorizationStatus.notDetermined) {
    await prefs.setBool(_promptShownKey, true);
    return;
  }

  if (!context.mounted) return;

  Future<bool>? registration;

  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(Icons.notifications_active_rounded, size: 32),
      title: const Text('Activer les notifications ?'),
      content: Text(
        'Recevez les alertes de Muhtasari+ : nouveaux résumés, validations '
        'et paiements. Vous pouvez changer d\'avis à tout moment dans '
        'Paramètres → Notifications.'
        '${defaultTargetPlatform == TargetPlatform.iOS ? '\n\nSur iPhone, les notifications nécessitent l\'application installée sur l\'écran d\'accueil (iOS 16.4 ou plus).' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Plus tard'),
        ),
        ElevatedButton(
          onPressed: () {
            // Important : démarrer la demande DANS le geste utilisateur.
            registration = fcm.requestWebPushPermissionAndRegister();
            Navigator.of(dialogContext).pop(true);
          },
          child: const Text('Activer'),
        ),
      ],
    ),
  );

  await prefs.setBool(_promptShownKey, true);
  if (accepted != true) return;

  final ok = await (registration ?? Future<bool>.value(false));
  if (ok) {
    SnackbarService.showSuccess('Notifications activées sur ce navigateur.');
  } else {
    SnackbarService.show(
      'Notifications non activées. Réessayez dans Paramètres → Notifications.',
      isError: true,
    );
  }
}
