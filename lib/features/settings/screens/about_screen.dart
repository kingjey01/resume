import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: CustomScrollView(
        slivers: [
          // ─── Header fixe ────────────────────────────────────────────────────
          SliverAppBar(
            pinned: true,
            floating: false,
            snap: false,
            elevation: 0,
            backgroundColor: AppTheme.primaryBlueDark,
            foregroundColor: Colors.white,
            title: const Text(
              'À propos',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
            ),
            centerTitle: true,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),

          // ─── Contenu ──────────────────────────────────────────────────────
          // ─── Bannière Muhtasari+ (scrollable) ──────────────────────────────
          SliverToBoxAdapter(
            child: Container(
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
                borderRadius: BorderRadius.only(
                  bottomLeft: Radius.circular(24),
                  bottomRight: Radius.circular(24),
                ),
              ),
              child: SafeArea(
                top: false,
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.2),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.menu_book_rounded,
                            size: 38, color: Colors.white),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Muhtasari+',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const Text(
                        'v1.0.0',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      GestureDetector(
                        onTap: _openWebsite,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.public_rounded,
                                size: 14, color: Colors.white70),
                            SizedBox(width: 4),
                            Text(
                              'muhtasari.com',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                                decoration: TextDecoration.underline,
                                decorationColor: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // ─── Contenu ──────────────────────────────────────────────────────
          SliverList(
            delegate: SliverChildListDelegate([
              const SizedBox(height: 24),

              // ── Objectif de l'application ─────────────────────────────────
              _buildSection(
                theme: theme,
                icon: Icons.lightbulb_rounded,
                iconColor: const Color(0xFFFFC107),
                title: "Votre espace personnel d'apprentissage",
                child: _buildParagraph(
                  theme,
                  "Muhtasari+ est un assistant personnel d'étude. Chaque utilisateur crée librement ses propres cours, "
                  "enregistre ou importe ses enseignements, les fait transcrire automatiquement, puis obtient des "
                  "résumés structurés et des QCM pour réviser. Vos contenus personnels restent sur votre appareil et "
                  "peuvent être sauvegardés dans une archive chiffrée de bout en bout.",
                ),
              ),

              // ── Comment ça fonctionne ──────────────────────────────────────
              _buildSection(
                theme: theme,
                icon: Icons.bolt_rounded,
                iconColor: AppTheme.primaryBlue,
                title: 'Comment ça fonctionne',
                child: Column(
                  children: [
                    _buildStep(
                        theme,
                        '1',
                        Icons.library_books_rounded,
                        'Créez vos cours',
                        'Ajoutez vos cours personnels et vos référentiels (université, filière, promotion) librement, sans validation préalable.'),
                    _buildStep(
                        theme,
                        '2',
                        Icons.mic_rounded,
                        'Enregistrez ou importez un audio',
                        'Capturez un cours ou importez un fichier audio existant depuis votre téléphone.'),
                    _buildStep(
                        theme,
                        '3',
                        Icons.graphic_eq_rounded,
                        'Transcription et résumé',
                        "Le serveur transcrit l'audio avec Deepgram puis génère un résumé et des QCM avec l'intelligence artificielle."),
                    _buildStep(
                        theme,
                        '4',
                        Icons.auto_stories_rounded,
                        'Révisez sur votre appareil',
                        'Résumés, QCM, réponses et tentatives sont enregistrés localement pour être consultés même hors ligne.',
                        isLast: true),
                  ],
                ),
              ),

              // ── Fonctionnalités clés ───────────────────────────────────────
              _buildSection(
                theme: theme,
                icon: Icons.stars_rounded,
                iconColor: const Color(0xFF9C27B0),
                title: 'Fonctionnalités clés',
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _buildFeatureChip(theme, Icons.library_books_rounded,
                        'Cours personnels locaux'),
                    _buildFeatureChip(theme, Icons.mic_rounded,
                        'Enregistrement & import audio'),
                    _buildFeatureChip(theme, Icons.graphic_eq_rounded,
                        'Transcription automatique'),
                    _buildFeatureChip(theme, Icons.summarize_rounded,
                        'Résumés structurés par IA'),
                    _buildFeatureChip(theme, Icons.hourglass_bottom_rounded,
                        'Crédits d\'heures et forfaits'),
                    _buildFeatureChip(theme, Icons.quiz_rounded,
                        'QCM et tentatives hors ligne'),
                    _buildFeatureChip(theme, Icons.card_membership_rounded,
                        'Crédits d\'heures & abonnements'),
                    _buildFeatureChip(theme, Icons.phone_android_rounded,
                        'Données personnelles locales'),
                    _buildFeatureChip(theme, Icons.stop_circle_outlined,
                        'Arrêt et relance des traitements'),
                  ],
                ),
              ),

              // ── Parcours personnel ─────────────────────────────────────────
              _buildSection(
                theme: theme,
                icon: Icons.person_rounded,
                iconColor: const Color(0xFF4CAF50),
                title: 'Votre parcours personnel',
                child: Column(
                  children: [
                    _buildRoleBanner(
                      theme,
                      color: const Color(0xFF4CAF50),
                      label: 'Fonctionnement personnel',
                      subtitle:
                          'Vous créez, traitez et conservez vos propres contenus.',
                    ),
                    const SizedBox(height: 14),
                    _buildGuideItem(
                        theme,
                        Icons.add_circle_outline_rounded,
                        'Créer un cours',
                        "Depuis l'accueil, appuyez sur le bouton « + » puis créez un cours personnel. Il est enregistré dans l'application et apparaît immédiatement dans votre espace."),
                    _buildGuideItem(
                        theme,
                        Icons.mic_none_rounded,
                        'Enregistrer ou importer un audio',
                        "Choisissez votre cours, enregistrez la séance ou importez un fichier audio, puis lancez l'envoi. Le suivi du traitement est accessible par l'icône microphone."),
                    _buildGuideItem(
                        theme,
                        Icons.quiz_outlined,
                        'Résumés et QCM',
                        'Une fois le résumé généré, lisez-le et lancez les QCM Facile, Moyen ou Difficile. Les QCM téléchargés restent utilisables hors ligne avec leur correction.'),
                    _buildGuideItem(
                        theme,
                        Icons.hourglass_bottom_rounded,
                        'Crédits d\'heures',
                        "Consultez votre solde dans l'onglet Résumé → Crédits d'heures ou Paramètres → Abonnements. Achetez un forfait d'heures selon la grille définie par l'administration : une session déduit sa durée réelle, une seule fois pour la transcription et le résumé. Chaque fichier audio est limité à 3 heures. Les minutes d'essai (30 min à l'inscription) et le bonus de parrainage (1 h après le premier achat éligible du filleul) sont ajoutés au portefeuille."),
                    _buildGuideItem(
                        theme,
                        Icons.phone_iphone_rounded,
                        'Changement de téléphone',
                        "Vos données personnelles (cours, résumés, QCM, tentatives) sont conservées uniquement sur votre téléphone. Si vous changez de téléphone, le perdez ou le réinitialisez, elles sont perdues pour l'instant : notre équipe technique travaille sur une solution de récupération pour une prochaine mise à jour.",
                        isLast: true),
                  ],
                ),
              ),

              // ── Contact ───────────────────────────────────────────────────
              // ── Contact ───────────────────────────────────────────────────
              _buildSection(
                theme: theme,
                icon: Icons.contact_support_rounded,
                iconColor: const Color(0xFFFF5722),
                title: 'Contact & Support',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildContactRow(
                      theme,
                      Icons.public_rounded,
                      'Site web',
                      'muhtasari.com',
                      onTap: _openWebsite,
                    ),
                    const SizedBox(height: 8),
                    _buildContactRow(theme, Icons.email_rounded, 'Email',
                        'jeyyeta01@gmail.com'),
                    const SizedBox(height: 8),
                    _buildContactRow(theme, Icons.phone_rounded, 'WhatsApp',
                        '+243 996 816 806'),
                    const SizedBox(height: 8),
                    _buildContactRow(
                        theme,
                        Icons.access_time_rounded,
                        'Disponibilité',
                        'Lun–Ven : 8h00–17h00 · Sam : 9h00–13h00'),
                  ],
                ),
              ),

              // ── Footer ────────────────────────────────────────────────────
              const SizedBox(height: 8),
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 40),
                  child: Column(
                    children: [
                      Text(
                        '© 2024 Muhtasari+ · Tous droits réservés',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withOpacity(0.4),
                        ),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: _openWebsite,
                        child: Text(
                          'muhtasari.com',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.underline,
                            decorationColor: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  Widget _buildSection({
    required ThemeData theme,
    required IconData icon,
    required Color iconColor,
    required String title,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          boxShadow: AppTheme.softShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: iconColor, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildParagraph(ThemeData theme, String text) {
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurface.withOpacity(0.75),
        height: 1.6,
      ),
    );
  }

  Widget _buildStep(
    ThemeData theme,
    String number,
    IconData icon,
    String title,
    String description, {
    bool isLast = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  number,
                  style: const TextStyle(
                    color: AppTheme.primaryBlue,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
            if (!isLast)
              Container(
                width: 2,
                height: 36,
                color: AppTheme.primaryBlue.withOpacity(0.15),
              ),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 16, color: AppTheme.primaryBlue),
                    const SizedBox(width: 6),
                    Text(title,
                        style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface)),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withOpacity(0.65),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeatureChip(ThemeData theme, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppTheme.primaryBlue.withOpacity(0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.primaryBlue.withOpacity(0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTheme.primaryBlue),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppTheme.primaryBlue,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleBanner(
    ThemeData theme, {
    required Color color,
    required String label,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.badge_rounded, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700, color: color)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withOpacity(0.6))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGuideItem(
    ThemeData theme,
    IconData icon,
    String title,
    String description, {
    bool isLast = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            margin: const EdgeInsets.only(top: 1),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withOpacity(0.08),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface)),
                const SizedBox(height: 3),
                Text(description,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withOpacity(0.62),
                        height: 1.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactRow(
      ThemeData theme, IconData icon, String label, String value,
      {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: '$label : ',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  TextSpan(
                    text: value,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: onTap != null
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface.withOpacity(0.7),
                      fontWeight: onTap != null ? FontWeight.w600 : null,
                      decoration:
                          onTap != null ? TextDecoration.underline : null,
                      decorationColor:
                          onTap != null ? theme.colorScheme.primary : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openWebsite() async {
    final uri = Uri.parse('https://muhtasari.com');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
