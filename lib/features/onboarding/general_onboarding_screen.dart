import 'package:flutter/material.dart';
import 'package:resume_plus_clean/features/upload/screens/create_cours_screen.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Onboarding général (2 pages) affiché APRÈS la complétion du profil, pour les
/// utilisateurs standards (étudiants), avant l'accueil.
///
/// Page 1 — « Découvrez des résumés générés par IA » (résumés gratuits du domaine).
/// Page 2 — « Commencez dès maintenant ! » (bouton Continuer).
///
/// À la fin, on persiste un flag pour ne plus le réafficher aux connexions suivantes.
class GeneralOnboardingScreen extends StatefulWidget {
  const GeneralOnboardingScreen({super.key});

  @override
  State<GeneralOnboardingScreen> createState() =>
      _GeneralOnboardingScreenState();
}

class _GeneralOnboardingScreenState extends State<GeneralOnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  bool _isFinishing = false;

  /// Termine l'onboarding : persiste le flag puis va à l'Accueil existant.
  Future<void> _finish() async {
    if (_isFinishing) return;
    _isFinishing = true;
    // Ne jamais bloquer la sortie de l'onboarding sur une écriture de
    // stockage lente (iOS PWA).
    await StorageService()
        .setGeneralOnboardingComplete()
        .timeout(const Duration(seconds: 3), onTimeout: () {});
    if (!mounted) return;
    // Prompt 2 : après l'onboarding, proposer la création des premiers cours.
    // L'écran offre « Passer » et « Continuer vers l'accueil ».
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => const CreateCoursScreen(firstRun: true),
      ),
      (route) => false,
    );
  }

  void _nextPage() {
    if (_currentPage == 0) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
    } else {
      _finish();
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final topPadding = media.padding.top;
    final bottomInset = media.padding.bottom;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          // Bouton « Passer » (disponible dès la page 1)
          Padding(
            padding: EdgeInsets.only(top: topPadding + 8, right: 20),
            child: Align(
              alignment: Alignment.topRight,
              child: TextButton(
                onPressed: _finish,
                child: const Text(
                  'Passer',
                  style: TextStyle(
                    color: AppTheme.textLight,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ),
          // Pages
          Expanded(
            child: PageView.builder(
              controller: _pageController,
              itemCount: 2,
              onPageChanged: (index) => setState(() => _currentPage = index),
              itemBuilder: (context, index) {
                // Tâche 78 — portrait/ PWA : le contenu doit pouvoir
                // défiler au lieu de déborder et de recouvrir le bouton.
                return SingleChildScrollView(
                  child: index == 0 ? _buildPage1() : _buildPage2(),
                );
              },
            ),
          ),
          // Indicateurs + bouton
          Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              4,
              24,
              24 + bottomInset,
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(2, (i) => _buildDot(i)),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _nextPage,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: Text(
                      _currentPage == 0 ? 'Suivant' : 'Continuer',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDot(int index) {
    final isActive = _currentPage == index;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.symmetric(horizontal: 4),
      height: 8,
      width: isActive ? 28 : 8,
      decoration: BoxDecoration(
        color: isActive
            ? AppTheme.primaryBlue
            : AppTheme.primaryBlue.withOpacity(0.25),
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }

  // ─── PAGE 1 : Découvrir les résumés gratuits ────────────────────────────────
  Widget _buildPage1() {
    // Pas de scroll : contenu compacté et centré verticalement pour tenir à
    // l'écran (tous les textes visibles, rien ne colle au bord bas).
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Illustration
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppTheme.primaryBlueLight, AppTheme.primaryBlue],
              ),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppTheme.primaryBlue.withOpacity(0.25),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(
              Icons.auto_stories_rounded,
              color: Colors.white,
              size: 46,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Votre espace d\'apprentissage personnel',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryBlueDark,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Créez vos cours, enregistrez vos enseignements et retrouvez tous vos résumés au même endroit.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: AppTheme.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          // Cartes d'avantages
          _buildBenefitCard(
            icon: Icons.article_rounded,
            title: 'Créez vos cours',
            subtitle: 'Organisez chaque matière dans votre espace.',
            color: AppTheme.primaryBlue,
          ),
          const SizedBox(height: 8),
          _buildBenefitCard(
            icon: Icons.psychology_rounded,
            title: 'Enregistrez ou importez',
            subtitle: 'Un cours en classe ou un fichier audio.',
            color: const Color(0xFF8B5CF6),
          ),
          const SizedBox(height: 8),
          _buildBenefitCard(
            icon: Icons.explore_rounded,
            title: 'Résumés et QCM générés',
            subtitle: 'Transcription, résumé clair et exercices de révision.',
            color: const Color(0xFF10B981),
          ),
        ],
      ),
    );
  }

  Widget _buildBenefitCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textLight,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── PAGE 2 : Continuer vers l'application ──────────────────────────────────
  Widget _buildPage2() {
    // Pas de scroll : contenu compacté et centré verticalement.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Illustration
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              color: AppTheme.primaryBlue.withOpacity(0.08),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.menu_book_rounded,
              color: AppTheme.primaryBlue,
              size: 52,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Créez votre premier cours',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryBlueDark,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Donnez un nom à votre première matière. Vous pourrez en ajouter d\'autres à tout moment, puis y enregistrer vos cours.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: AppTheme.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          // Zone informative : résumés gratuits du domaine d'étude
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppTheme.primaryBlueLight, AppTheme.primaryBlue],
              ),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.primaryBlue.withOpacity(0.25),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: const Row(
              children: [
                Icon(Icons.recommend_rounded, color: Colors.white, size: 26),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Vos cours, transcriptions, résumés et QCM restent organisés dans votre espace personnel.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Vous pouvez passer cette étape et revenir plus tard.',
            style: TextStyle(
              fontSize: 13.5,
              color: AppTheme.textLight,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
