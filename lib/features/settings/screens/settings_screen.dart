import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/features/auth/providers/auth_provider.dart';
import 'package:resume_plus_clean/features/settings/widgets/profile_section.dart';
import 'package:resume_plus_clean/features/settings/widgets/theme_selector.dart';
import 'package:resume_plus_clean/features/splash/screens/splash_screen.dart';
import 'package:resume_plus_clean/features/subscriptions/screens/subscriptions_screen.dart';
import 'package:resume_plus_clean/features/settings/screens/account_security_screen.dart';
import 'package:resume_plus_clean/features/settings/screens/personal_vault_screen.dart';
import 'package:resume_plus_clean/services/snackbar_service.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/features/settings/screens/privacy_policy_screen.dart';
import 'package:resume_plus_clean/features/settings/screens/terms_of_service_screen.dart';
import 'package:resume_plus_clean/features/settings/screens/delete_account_screen.dart';
import 'package:resume_plus_clean/features/settings/screens/about_screen.dart';
import 'package:resume_plus_clean/features/financial/screens/cp_financial_screen.dart';

/// Options temporairement masquées tant que leurs fonctionnalités ne sont
/// pas opérationnelles (code, écrans et routes conservés).
const bool _afficherOptionsAVenir = false;

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;
    final role = ref.watch(currentUserRoleProvider);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          // Header bleu
          Container(
            padding: EdgeInsets.only(
                top: topPadding + 16, left: 20, right: 20, bottom: 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.primaryBlueDark,
                  AppTheme.primaryBlue,
                  AppTheme.primaryBlueLight,
                ],
              ),
              borderRadius: BorderRadius.only(
                bottomLeft: Radius.circular(24),
                bottomRight: Radius.circular(24),
              ),
            ),
            child: Row(
              children: [
                if (Navigator.of(context).canPop())
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 40,
                      height: 40,
                      margin: const EdgeInsets.only(right: 14),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.arrow_back_rounded,
                          color: Colors.white, size: 22),
                    ),
                  ),
                Text(
                  'Paramètres',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Section Profil
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                boxShadow: AppTheme.softShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSectionTitle(theme, Icons.person_rounded, 'Profil'),
                  const SizedBox(height: 16),
                  const ProfileSection(),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Section Abonnement
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                boxShadow: AppTheme.softShadow,
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color:
                          theme.colorScheme.primaryContainer.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.card_membership_rounded,
                        color: theme.colorScheme.primary, size: 20),
                  ),
                  title: Text('Abonnement',
                      style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface)),
                  subtitle: Text('Abonnements, forfaits et crédits d\'heures',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withOpacity(0.7))),
                  trailing: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: theme.colorScheme.onSurface.withOpacity(0.5)),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const SubscriptionsScreen()),
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(height: 14),

          if (_afficherOptionsAVenir)
            // Section Sécurité du compte (masquée temporairement)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color:
                            theme.colorScheme.primaryContainer.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.shield_outlined,
                          color: theme.colorScheme.primary, size: 20),
                    ),
                    title: Text('Sécurité du compte',
                        style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface)),
                    subtitle: Text(
                        'Code de récupération et sauvegarde chiffrée',
                        style: theme.textTheme.bodySmall?.copyWith(
                            color:
                                theme.colorScheme.onSurface.withOpacity(0.7))),
                    trailing: Icon(Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: theme.colorScheme.onSurface.withOpacity(0.5)),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const AccountSecurityScreen()),
                    ),
                  ),
                ),
              ),
            ),

          const SizedBox(height: 14),

          if (_afficherOptionsAVenir)
            // Section Coffre personnel (masquée temporairement)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color:
                            theme.colorScheme.primaryContainer.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.folder_special_outlined,
                          color: theme.colorScheme.primary, size: 20),
                    ),
                    title: Text('Coffre personnel',
                        style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface)),
                    subtitle: Text('Recherche locale et conflits chiffrés',
                        style: theme.textTheme.bodySmall?.copyWith(
                            color:
                                theme.colorScheme.onSurface.withOpacity(0.7))),
                    trailing: Icon(Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: theme.colorScheme.onSurface.withOpacity(0.5)),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const PersonalVaultScreen()),
                    ),
                  ),
                ),
              ),
            ),

          if (role == 'CP') ...[
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  child: ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppTheme.success.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.account_balance_wallet_rounded,
                          color: AppTheme.success, size: 20),
                    ),
                    title: Text(
                      'Suivi financier et statistiques',
                      style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface),
                    ),
                    subtitle: Text(
                      'Ventes, commission CP et historique',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withOpacity(0.7)),
                    ),
                    trailing: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.arrow_forward_ios_rounded,
                          size: 14,
                          color: theme.colorScheme.onSurface.withOpacity(0.5)),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const CPFinancialScreen()),
                    ),
                  ),
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Section Thème
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                boxShadow: AppTheme.softShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSectionTitle(theme, Icons.palette_rounded, 'Apparence'),
                  const SizedBox(height: 16),
                  const ThemeSelector(),
                ],
              ),
            ),
          ),

          // Tâche 73 — activation des notifications Push Web (Web uniquement).
          if (kIsWeb) ...[
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSectionTitle(
                      theme,
                      Icons.notifications_active_rounded,
                      'Notifications',
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Section Légal
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                boxShadow: AppTheme.softShadow,
              ),
              child: Column(
                children: [
                  Material(
                    color: Colors.transparent,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(16),
                      topRight: Radius.circular(16),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(16),
                          topRight: Radius.circular(16),
                        ),
                      ),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.privacy_tip_rounded,
                            color: theme.colorScheme.primary, size: 20),
                      ),
                      title: Text('Politique de confidentialité',
                          style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface)),
                      trailing: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.arrow_forward_ios_rounded,
                            size: 14,
                            color:
                                theme.colorScheme.onSurface.withOpacity(0.5)),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const PrivacyPolicyScreen()),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 0),
                  Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.zero,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.description_rounded,
                            color: theme.colorScheme.primary, size: 20),
                      ),
                      title: Text('Conditions d\'utilisation',
                          style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface)),
                      trailing: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.arrow_forward_ios_rounded,
                            size: 14,
                            color:
                                theme.colorScheme.onSurface.withOpacity(0.5)),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const TermsOfServiceScreen()),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 0),
                  Material(
                    color: Colors.transparent,
                    borderRadius: const BorderRadius.only(
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(16),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.help_rounded,
                            color: theme.colorScheme.primary, size: 20),
                      ),
                      title: Text('Aide & Support',
                          style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface)),
                      trailing: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.arrow_forward_ios_rounded,
                            size: 14,
                            color:
                                theme.colorScheme.onSurface.withOpacity(0.5)),
                      ),
                      onTap: () => _showHelpDialog(context),
                    ),
                  ),
                  const Divider(height: 1, indent: 0),
                  Material(
                    color: Colors.transparent,
                    borderRadius: const BorderRadius.only(
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(16),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.only(
                          bottomLeft: Radius.circular(16),
                          bottomRight: Radius.circular(16),
                        ),
                      ),
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer
                              .withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.info_outline_rounded,
                            color: theme.colorScheme.primary, size: 20),
                      ),
                      title: Text('À propos',
                          style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface)),
                      subtitle: Text('Objectif, guide d\'utilisation',
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface
                                  .withOpacity(0.6))),
                      trailing: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.arrow_forward_ios_rounded,
                            size: 14,
                            color:
                                theme.colorScheme.onSurface.withOpacity(0.5)),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AboutScreen()),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Section Suppression du compte
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.1),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.red.withOpacity(0.3)),
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.red.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.delete_forever_rounded,
                        color: Colors.red, size: 20),
                  ),
                  title: Text('Supprimer mon compte',
                      style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600, color: Colors.red)),
                  subtitle: Text('Supprimer définitivement toutes mes données',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: Colors.red.withOpacity(0.7))),
                  trailing: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Colors.red.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.arrow_forward_ios_rounded,
                        size: 14, color: Colors.red),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const DeleteAccountScreen()),
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(height: 24),

          // Bouton Déconnexion
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _logout(context, ref),
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Se déconnecter'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.error,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
              ),
            ),
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(ThemeData theme, IconData icon, String title) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer.withOpacity(0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: theme.colorScheme.primary, size: 20),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  void _showHelpDialog(BuildContext context) {
    const aide = [
      (
        '1. Créer votre premier cours',
        "Depuis l'accueil, appuyez sur le bouton « + », choisissez la création d'un cours personnel, "
            "donnez-lui un nom puis enregistrez. Le cours apparaît immédiatement dans votre espace local."
      ),
      (
        '2. Ajouter plusieurs cours',
        "Répétez l'opération autant de fois que nécessaire. Vos cours personnels sont conservés sur "
            "votre appareil ; vous pouvez aussi gérer librement votre université, votre filière et votre "
            "promotion depuis Paramètres → Modifier le profil."
      ),
      (
        '3. Enregistrer ou importer un audio',
        "Ouvrez l'enregistrement audio, sélectionnez votre cours, enregistrez la séance ou importez un "
            "fichier existant, saisissez un titre puis lancez l'envoi."
      ),
      (
        '4. Suivre la transcription',
        "L'icône microphone de l'accueil ouvre la file d'attente. Vous y voyez l'audio reçu, la "
            "transcription en cours, la transcription terminée, la génération du résumé, le résumé généré "
            "ou l'échec avec son motif. Le bouton « Arrêter le traitement » permet d'annuler une opération "
            "en cours ; un échec peut être relancé."
      ),
      (
        '5. Obtenir un résumé et un QCM',
        "Une fois le résumé généré, ouvrez-le depuis la file d'attente ou la liste des résumés. "
            "Le bouton « Lancer le QCM » propose trois niveaux (Facile, Moyen, Difficile). Les QCM déjà "
            "téléchargés restent utilisables hors ligne avec leur correction et leur historique."
      ),
      (
        '6. Retrouver vos anciens contenus',
        "Vos cours, résumés personnels, QCM et tentatives sont enregistrés localement et restent "
            "consultables après redémarrage, même sans connexion Internet."
      ),
      (
        '7. Crédits d\'heures, forfaits et abonnements',
        "Votre espace personnel fonctionne avec un portefeuille de crédits d'heures : à l'inscription "
            "vous recevez 30 minutes d'essai (paramétrables), puis vous achetez des forfaits d'heures "
            "(1 h, 2 h, 3 h, 5 h, 10 h… selon l'administration). Consultez votre solde et achetez un "
            "forfait depuis l'onglet Résumé → Crédits d'heures ou Paramètres → Abonnements. "
            "Une session d'une heure déduit une heure, une seule fois pour la transcription et le résumé. "
            "Un fichier audio ne peut pas dépasser 3 heures. Un échec technique ou une annulation "
            "rembourse les crédits réservés. Les abonnements existants conservent leurs propres avantages."
      ),
      (
        '7 bis. Parrainage',
        "Partagez votre identifiant de parrain. Votre filleul reçoit ses minutes d'essai à l'inscription. "
            "Lorsqu'il achète son premier forfait d'au moins 3 heures, vous recevez 1 heure de bonus dans "
            "votre portefeuille, après validation du paiement, une seule fois par filleul."
      ),
      (
        '8. Changement de téléphone',
        "Vos cours, résumés, QCM et tentatives sont conservés uniquement sur votre téléphone. "
            "Si vous changez de téléphone, perdez ou réinitialisez votre appareil, ces données "
            "personnelles sont perdues pour l'instant. Notre équipe technique travaille sur une "
            "solution de récupération prévue dans une prochaine mise à jour."
      ),
      (
        '9. En cas de blocage',
        "Vérifiez votre connexion et votre solde de crédits d'heures. Arrêtez puis relancez un traitement bloqué, "
            "ou conservez le brouillon pour plus tard. Si le problème persiste, contactez le support."
      ),
      (
        '10. Contacter le support',
        "E-mail : jeyyeta01@gmail.com\nWhatsApp : 0996816806\nSite : muhtasari.com\n"
            "Disponibilité : lundi–vendredi 8h–17h, samedi 9h–13h."
      ),
    ];
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Aide & Support'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final section in aide) ...[
                  Text(section.$1,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(section.$2, style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _logout(BuildContext context, WidgetRef ref) {
    final navigator = Navigator.of(context);

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('🚪 Déconnexion'),
        content: const Text('Êtes-vous sûr de vouloir vous déconnecter ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();

              try {
                // Nettoyer l'état d'authentification
                await ref.read(authProvider.notifier).logout();

                // Supprimer les tokens JWT MAIS garder phone + deviceId
                final apiService = ApiService();
                apiService.logout().catchError((e) {
                  print('Erreur déconnexion serveur: $e');
                });

                // Rediriger vers le SplashScreen qui gère le routing intelligent
                navigator.pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const SplashScreen()),
                  (route) => false,
                );

                SnackbarService.showSuccess('Déconnexion réussie');
              } catch (e) {
                navigator.pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const SplashScreen()),
                  (route) => false,
                );

                SnackbarService.show('Déconnexion effectuée');
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Déconnecter'),
          ),
        ],
      ),
    );
  }
}
