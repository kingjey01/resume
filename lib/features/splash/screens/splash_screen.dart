import 'package:flutter/material.dart';
import 'package:resume_plus_clean/features/onboarding/onboarding_screen.dart';
import 'package:resume_plus_clean/features/onboarding/cp_onboarding_flow.dart';
import 'package:resume_plus_clean/features/app/screens/main_navigation_screen.dart';
import 'package:resume_plus_clean/features/auth/screens/phone_login_screen.dart';
import 'package:resume_plus_clean/services/auto_login_service.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/version_service.dart';
import 'package:resume_plus_clean/services/badge_service.dart';
import 'package:resume_plus_clean/services/fcm_service.dart';
import 'package:resume_plus_clean/services/apple_iap/apple_iap_service_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/apple_iap/apple_iap_service_io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'force_update_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200));
    _fadeAnimation = Tween<double>(begin: 0, end: 1)
        .animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    _scaleAnimation = Tween<double>(begin: 0.8, end: 1).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _controller.forward();
    _determineNavigation();
  }

  void _determineNavigation() async {
    // Attendre l'animation du splash
    await Future.delayed(const Duration(milliseconds: 2500));
    if (!mounted) return;

    // ═══════════════════════════════════════════════════════════════
    // ÉTAPE 1 : Vérification de la version de l'application
    // ═══════════════════════════════════════════════════════════════
    final versionResult = await VersionService().checkVersion();
    print('🔄 VersionCheck: résultat = $versionResult');
    if (!mounted) return;

    switch (versionResult) {
      case VersionCheckResult.maintenance:
        // Mode maintenance → écran plein écran, pas de contournement
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => const ForceUpdateScreen(maintenance: true),
          ),
        );
        return; // ⛔ On stoppe ici, pas d'accès à l'app

      case VersionCheckResult.mandatory:
        // Mise à jour OBLIGATOIRE → écran plein écran avec bouton store
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => const ForceUpdateScreen(maintenance: false),
          ),
        );
        return; // ⛔ On stoppe ici

      case VersionCheckResult.optional:
        // Mise à jour SUGGÉRÉE → dialogue informatif, puis continuer
        if (mounted) {
          await _showOptionalUpdateDialog();
          if (!mounted) return;
        }
        break; // On continue vers l'auth

      case VersionCheckResult.upToDate:
      case VersionCheckResult.error:
        // À jour ou API inaccessible → continuer normalement
        break;
    }

    // ═══════════════════════════════════════════════════════════════
    // ÉTAPE 2 : Déterminer l'état de connexion (flux existant)
    // ═══════════════════════════════════════════════════════════════
    final startState = await AutoLoginService.determineStartState();
    if (!mounted) return;

    switch (startState) {
      case AppStartState.loggedIn:
      case AppStartState.sessionRestored:
        // Session active → synchroniser le badge d'icône avec le compteur
        // de notifications non lues (cohérent après redémarrage de l'app)
        if (!kIsWeb) {
          try {
            await BadgeService().refresh();
            print('🔴 [Splash] Badge d\'icône synchronisé (session active)');
          } catch (e) {
            print('⚠️ [Splash] Badge sync error: $e');
          }

          // 📱 Ré-enregistrer le token FCM au démarrage (session restaurée).
          // registerCurrentUserToken() n'était appelé QU'après un OTP. Or au
          // logout le token est désactivé côté serveur (is_active=False).
          // Sans ce ré-enregistrement ici, un utilisateur qui revient via
          // auto-login garde un token inactif → notifications push non reçues
          // (le worker affiche « envoyés: 0, échoués: 0 »).
          try {
            final registered = await FcmService().registerCurrentUserToken();
            print(
                '🔔 [Splash] Ré-enregistrement token FCM: ${registered ? "✅ OK" : "⚠️ sans token/ignoré"}');
          } catch (e) {
            print('⚠️ [Splash] Ré-enregistrement token FCM (non bloquant): $e');
          }

          // Tâche 71 : écouter les transactions Apple en attente dès que la
          // session est active (iOS uniquement, sans effet ailleurs).
          try {
            await AppleIapService.instance.initialize();
          } catch (e) {
            print('⚠️ [Splash] Apple IAP init (non bloquant): $e');
          }
        }

        // Tâche 73 — Web : rafraîchir le jeton FCM si la permission a DÉJÀ
        // été accordée. Aucun prompt ici (pas de geste utilisateur) : la
        // demande se fait depuis le bouton « Activer les notifications ».
        if (kIsWeb) {
          try {
            final registered =
                await FcmService().registerWebTokenIfAlreadyGranted();
            print('🔔 [Splash Web] Jeton FCM déjà autorisé: '
                '${registered ? "✅ OK" : "ignoré (permission absente)"}');
          } catch (e) {
            print('⚠️ [Splash Web] FCM (non bloquant): $e');
          }
        }

        // 🆓 Détection du premier accès CP pour les sessions restaurées :
        // si l'utilisateur est CP et n'a jamais terminé son onboarding,
        // rediriger DIRECTEMENT vers l'onboarding CP (sans l'accueil).
        if (mounted) {
          final needsCPOnboarding = await _checkNeedsCPOnboarding();
          if (!mounted) return;
          if (needsCPOnboarding) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const CPOnboardingFlow()),
            );
            return;
          }
        }

        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
              builder: (_) =>
                  MainNavigationScreen(key: MainNavigationScreen.navKey)),
        );
        break;

      case AppStartState.deviceKnownNeedsAuth:
        final phone = await AutoLoginService.getRegisteredPhone();
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => PhoneLoginScreen(prefillPhone: phone),
            ),
          );
        }
        break;

      case AppStartState.newDevice:
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const OnboardingScreen()),
        );
        break;
    }
  }

  /// Vérifie si l'utilisateur connecté doit faire l'onboarding CP.
  ///
  /// Source de vérité : le champ cp_onboarding_completed renvoyé par le backend.
  /// - role == CP/ADMIN ET cp_onboarding_completed == False → onboarding requis
  /// - sinon → False (pas d'onboarding)
  Future<bool> _checkNeedsCPOnboarding() async {
    try {
      final profile = await ApiService().getUserProfile();
      final userProfile = profile['profile'];
      if (userProfile == null) return false;

      final role = userProfile['groupe']?.toString() ?? '';
      final cpOnboardingCompleted =
          userProfile['cp_onboarding_completed'] == true;

      final needsOnboarding =
          (role == 'CP' || role == 'ADMIN') && !cpOnboardingCompleted;
      print(
          '🎓 [Splash] CP onboarding requis: $needsOnboarding (role=$role, completed=$cpOnboardingCompleted)');
      return needsOnboarding;
    } catch (e) {
      // Si le profil ne charge pas, on continue normalement (non bloquant)
      print('⚠️ [Splash] Erreur vérification onboarding CP: $e');
      return false;
    }
  }

  /// Affiche un dialogue informatif pour une mise à jour optionnelle.
  Future<void> _showOptionalUpdateDialog() async {
    final config = VersionService().config;
    final latestVersion = config?.latestVersion ?? '';

    if (!mounted) return;

    await showDialog(
      context: context,
      barrierDismissible: false, // Ne pas fermer en cliquant à côté
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(Icons.system_update, color: AppTheme.primaryBlue),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Nouvelle version disponible',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Une nouvelle version de Mutasari Plus est disponible sur le store.\n\n'
          'Téléchargez-la pour profiter des dernières fonctionnalités.',
          style: const TextStyle(fontSize: 15, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text(
              'Plus tard',
              style: TextStyle(fontSize: 15),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              VersionService().openStore();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'Mettre à jour  v$latestVersion',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.primaryBlueDark,
              AppTheme.primaryBlue,
              AppTheme.primaryBlueLight
            ],
          ),
        ),
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return Opacity(
              opacity: _fadeAnimation.value,
              child: Transform.scale(
                scale: _scaleAnimation.value,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 100,
                      height: 100,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: const Icon(Icons.school_rounded,
                          size: 52, color: Colors.white),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Mutasari Plus',
                      style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          letterSpacing: -0.5),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Vos cours, simplifiés',
                      style: TextStyle(
                          fontSize: 14, color: Colors.white.withOpacity(0.7)),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
