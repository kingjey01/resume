import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/models/summary.dart' as models;
import 'package:resume_plus_clean/features/summaries/providers/seen_summaries_provider.dart';
import 'package:resume_plus_clean/features/subscriptions/screens/subscriptions_screen.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/audio_service.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/widgets/secure_screen_wrapper.dart';
import 'package:resume_plus_clean/widgets/audio_player_widget.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/features/exercises/screens/exercise_quiz_screen.dart';
import 'package:resume_plus_clean/features/exercises/screens/exercise_subscription_screen.dart';
import 'package:resume_plus_clean/features/exercises/screens/personalized_quiz_screen.dart';
import 'package:resume_plus_clean/features/exercises/widgets/difficulty_selector_modal.dart';
import 'package:resume_plus_clean/features/exercises/widgets/exercise_generation_progress.dart';
import 'package:resume_plus_clean/features/purchases/screens/payment_status_screen.dart';
import 'package:resume_plus_clean/features/purchases/widgets/payment_recipient_selector.dart';
import 'package:resume_plus_clean/features/purchases/widgets/apple_purchase_button.dart';
import 'package:resume_plus_clean/features/auth/providers/auth_provider.dart';
import 'package:resume_plus_clean/widgets/ai_content_view.dart';
import 'package:resume_plus_clean/widgets/api_error_view.dart';
import 'package:resume_plus_clean/mixins/error_handler_mixin.dart';

class SummaryDetailsScreen extends ConsumerStatefulWidget {
  final models.Summary summary;

  const SummaryDetailsScreen({super.key, required this.summary});

  @override
  ConsumerState<SummaryDetailsScreen> createState() =>
      _SummaryDetailsScreenState();
}

class _SummaryDetailsScreenState extends ConsumerState<SummaryDetailsScreen>
    with ErrorHandlerMixin {
  final ApiService _apiService = ApiService();
  final StorageService _storageService = StorageService();

  bool _isActuallyPurchased = false;
  String _userRole = 'ETUDIANT'; // Par défaut étudiant
  bool _isLoadingProfile = true;
  bool _hasExerciseSubscription = false;
  bool _hasLocalExercise = false;
  bool _isGeneratingExercise = false;
  bool _isFetchingFullSummary = false;
  dynamic _error;
  // Données complètes du résumé lorsqu'elles sont chargées depuis l'API
  String? _fetchedContent;
  String? _fetchedAuthor;

  // ─── Lecture audio à partir de la page affichée (tache34, point 2) ────────
  /// Page du résumé actuellement affichée, remontée par [AiContentView].
  /// C'est le point de départ de la lecture : « Écouter » depuis la page 5 lit
  /// la page 5 puis continue jusqu'à la fin, sans repartir du début.
  int _audioStartPage = 0;

  /// Page rendue par AiContentView. Suit la lecture audio sur le Web ;
  /// reste synchronisée avec la navigation manuelle sur toutes les plateformes.
  int _displayPage = 0;

  /// Pages du résumé, découpées avec EXACTEMENT le même algorithme que
  /// l'affichage (d'où l'appel à [AiContentView.splitIntoPages]) : c'est ce qui
  /// garantit que l'index de page reçu correspond au texte lu.
  List<String> _contentPages = const [];
  String? _contentPagesSource;

  // Détermine si le résumé est accessible selon le rôle et l'achat
  bool get _hasAccess {
    // CP et ADMIN ont accès gratuit à tout
    if (_userRole == 'CP' || _userRole == 'ADMIN') {
      return true;
    }

    // Un résumé personnel appartient à l'utilisateur : accès direct.
    if (widget.summary.scope == 'personal') return true;
    // Pour les étudiants : seulement si gratuit OU acheté
    return widget.summary.isFree || _isActuallyPurchased;
  }

  /// Contenu réellement affiché (version complète chargée depuis l'API quand
  /// la liste n'en fournissait qu'un aperçu).
  String get _summaryContent => _fetchedContent ?? widget.summary.content;

  /// Pages du résumé, recalculées uniquement quand le contenu change (le
  /// découpage est linéaire, inutile de le refaire à chaque `build`).
  List<String> get _pages {
    if (_contentPagesSource != _summaryContent) {
      _contentPagesSource = _summaryContent;
      _contentPages = AiContentView.splitIntoPages(_summaryContent);
    }
    return _contentPages;
  }

  /// Texte transmis au lecteur audio : de la page affichée jusqu'à la fin du
  /// résumé. Sur la page 1 le texte est donc complet ; sur la page 5 il commence
  /// à la page 5 — la lecture ne repart jamais du début.
  String get _audioText {
    final content = _summaryContent;
    final pages = _pages;
    if (pages.isEmpty) return content;
    return pages.sublist(_audioStartIndex).join('\n\n');
  }

  int get _audioStartIndex {
    final pages = _pages;
    if (pages.isEmpty) return 0;
    return max(0, min(_audioStartPage, pages.length - 1));
  }

  /// Pages restant à lire, dans l'ordre. Utilisées sur le Web pour enchaîner
  /// explicitement les pages et faire suivre l'affichage.
  List<String> get _audioSegments {
    final pages = _pages;
    if (pages.isEmpty) return const [];
    return pages.sublist(_audioStartIndex);
  }

  @override
  void initState() {
    super.initState();
    // Ouvrir le résumé vaut consultation : la pastille « non vu » des listes
    // disparaît (tache34, point 1). Aucun appel réseau, aucune invalidation des
    // providers de résumés — l'état est réactif.
    //
    // ⚠️ Différé après la frame : `markSeen` fait passer le provider à un
    // nouvel état, et Riverpod interdit de modifier un provider pendant une
    // phase du cycle de vie du widget (`initState` compris).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(seenSummariesProvider.notifier).markSeen(widget.summary.id);
    });
    // Si le summary vient de Mes Achats, on sait déjà qu'il est acheté
    if (widget.summary.isPurchased) {
      _isActuallyPurchased = true;
    }
    _loadUserProfile();
    _checkLocalExercise();
    _secureScreen();
    // Charger le contenu réel si besoin :
    // 1) Le contenu est un placeholder spécial __FETCH_REQUIRED__
    // 2) OU le contenu semble tronqué (< 500 caractères) alors qu'on a accès
    //    (la sérialisation liste tronque à 150 car. pour les non-acheteurs)
    // widget.summary.isPurchased est fiable car vient du modèle Summary (is_purchased API)
    if (widget.summary.scope == 'personal' ||
        widget.summary.content == '__FETCH_REQUIRED__' ||
        (widget.summary.isPurchased && widget.summary.content.length < 500)) {
      _fetchFullSummary();
    }
  }

  Future<void> _fetchFullSummary() async {
    setState(() => _isFetchingFullSummary = true);
    try {
      final full = await _apiService.getSummaryById(widget.summary.id);
      if (mounted) {
        setState(() {
          _fetchedContent = full.content;
          _fetchedAuthor = full.authorName.isNotEmpty ? full.authorName : null;
          _isFetchingFullSummary = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isFetchingFullSummary = false;
          _error = e;
        });
      }
    }
  }

  Future<void> _loadUserProfile() async {
    try {
      final profile = await _apiService.getUserProfile();
      if (!mounted) return;
      setState(() {
        _userRole = profile['profile']?['groupe'] ?? 'ETUDIANT';
        _isLoadingProfile = false;
      });

      // Vérifier si l'étudiant a acheté ce résumé (sauf si déjà connu)
      if (_userRole == 'ETUDIANT' &&
          !widget.summary.isFree &&
          !widget.summary.isPurchased) {
        await _checkPurchaseStatus();
      }

      // Vérifier abonnement exercices
      _checkExerciseSubscription();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingProfile = false;
      });
    }
  }

  Future<void> _checkPurchaseStatus() async {
    try {
      final isPurchased =
          await _apiService.hasPurchasedSummary(widget.summary.id);
      if (!mounted) return;

      // Achat détecté tardivement (état local obsolète) : le cadenas va
      // disparaître, on doit charger immédiatement le contenu complet pour
      // ne jamais afficher l'aperçu tronqué (150 car.) dans la branche
      // déverrouillée.
      if (isPurchased && !_isActuallyPurchased) {
        _fetchFullSummary();
      }

      setState(() {
        _isActuallyPurchased = isPurchased;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isActuallyPurchased = false;
      });
    }
  }

  Future<void> _checkLocalExercise() async {
    final local = await PersonalContentStore.findExerciseForSummary(
        widget.summary.id, null);
    if (mounted && local != null) {
      setState(() => _hasLocalExercise = true);
    }
  }

  Future<void> _checkExerciseSubscription() async {
    try {
      final data = await _apiService.checkExerciseSubscription();
      if (mounted) {
        setState(() {
          _hasExerciseSubscription = data['has_subscription'] == true;
        });
      }
    } catch (e) {
      // Silently fail
    }
  }

  // Champs pour la progression de la génération personnalisée
  double _exerciseGenerationProgress = 0.0;
  String _exerciseGenerationStatus = 'Préparation...';

  /// Message explicite quand le QCM est inaccessible (résumé non acheté).
  void _showPurchaseRequiredMessage() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content:
            Text("Vous devez d'abord acheter ce résumé pour accéder au QCM"),
        backgroundColor: AppTheme.error,
      ),
    );
  }

  /// Affiche le modal de sélection de difficulté
  Future<void> _showDifficultySelector() async {
    // Garde-fou : jamais de QCM sur un résumé non acheté (tache_bug_etudiant.md, point 2)
    if (!_hasAccess) {
      _showPurchaseRequiredMessage();
      return;
    }
    final difficulty = await context.showDifficultySelector();
    if (difficulty != null && mounted) {
      _generatePersonalizedExercise(difficulty);
    }
  }

  /// Génère un exercice QCM personnalisé avec la difficulté choisie.
  /// Règle TACHE3 : Utilisateur + Résumé + Niveau = un exercice unique.
  /// 1. Vérifier l'exercice de CE niveau → s'il existe, le réutiliser.
  /// 2. S'il n'existe pas → le créer. Jamais de régénération automatique.
  Future<void> _generatePersonalizedExercise(String difficulty) async {
    if (!mounted) return;
    // Garde-fou : jamais de QCM sur un résumé non acheté (tache_bug_etudiant.md, point 2)
    if (!_hasAccess) {
      _showPurchaseRequiredMessage();
      return;
    }
    // Un QCM déjà téléchargé localement s'ouvre sans réseau, même si le
    // serveur a purgé le résumé après l'archivage local.
    final local = await PersonalContentStore.findExerciseForSummary(
        widget.summary.id, difficulty);
    if (local != null) {
      final exercise = local['exercise'] as Map<String, dynamic>?;
      final id = (exercise?['id'] as num?)?.toInt();
      if (id != null) {
        _navigateToPersonalizedQuiz(difficulty: difficulty, exerciseId: id);
        return;
      }
    }

    setState(() {
      _isGeneratingExercise = true;
      _exerciseGenerationProgress = 0.1;
      _exerciseGenerationStatus = 'Préparation...';
    });

    try {
      // Vérifier UNIQUEMENT ce niveau (et non n'importe quel exercice du résumé)
      final checkData = await _apiService.checkPersonalizedExercise(
        widget.summary.id,
        difficulty: difficulty,
      );
      final exists = checkData['exists'] as bool? ?? false;
      final existingStatus = checkData['status'] as String? ?? '';
      final existingExerciseId = checkData['exercise_id'] as int?;

      if (exists && existingStatus == 'completed') {
        // Exercice de ce niveau déjà prêt → réutiliser, ne rien régénérer
        if (mounted)
          _navigateToPersonalizedQuiz(
              difficulty: difficulty, exerciseId: existingExerciseId);
        return;
      }

      if (exists &&
          existingStatus == 'generating' &&
          existingExerciseId != null) {
        // Génération de ce niveau déjà en cours → suivre cette génération
        _pollPersonalizedExercise(existingExerciseId, difficulty: difficulty);
        return;
      }

      if (mounted)
        setState(() {
          _exerciseGenerationProgress = 0.3;
          _exerciseGenerationStatus = 'Génération des questions...';
        });

      final data = await _apiService.generatePersonalizedExercise(
        summaryId: widget.summary.id,
        difficulty: difficulty,
        regenerate: false, // jamais de régénération automatique (règle TACHE3)
      );

      final exerciseId = data['exercise_id'] as int?;
      final status = data['status'] as String? ?? 'generating';

      if (exerciseId == null) {
        throw Exception('Erreur lors du démarrage de la génération');
      }

      if (status == 'completed') {
        if (mounted)
          _navigateToPersonalizedQuiz(
              difficulty: difficulty, exerciseId: exerciseId);
      } else {
        _pollPersonalizedExercise(exerciseId, difficulty: difficulty);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isGeneratingExercise = false;
          _exerciseGenerationProgress = 0.0;
        });
        // Quota épuisé : message explicite + raccourci vers le renouvellement
        // (tâche 57). Le backend reste seul juge : aucun compteur local.
        if (e is ApiException &&
            (e.code == 'quota_exhausted' ||
                e.code == 'daily_quota_exhausted')) {
          final estPlafondJournalier = e.code == 'daily_quota_exhausted';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                estPlafondJournalier
                    ? 'Plafond journalier atteint. Revenez demain pour '
                        'générer de nouveaux QCM.'
                    : e.message,
              ),
              backgroundColor: AppTheme.error,
              duration: const Duration(seconds: 6),
              // Pas de renouvellement pour un plafond journalier : il ne se
              // contourne pas et le reset est automatique le lendemain.
              action: estPlafondJournalier
                  ? null
                  : SnackBarAction(
                      label: 'Renouveler',
                      textColor: Colors.white,
                      onPressed: _navigateToSubscription,
                    ),
            ),
          );
        } else {
          handleError(e);
        }
      }
    }
  }

  /// Polling pour suivre la progression de la génération
  void _pollPersonalizedExercise(int exerciseId, {String? difficulty}) {
    const maxAttempts = 30;
    int attempt = 0;

    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 3));
      if (!mounted) return false;
      attempt++;

      try {
        final data = await _apiService.getPersonalizedExercise(exerciseId);
        final s = data['status'] as String? ?? '';

        if (s == 'completed') {
          if (mounted)
            _navigateToPersonalizedQuiz(
                difficulty: difficulty, exerciseId: exerciseId);
          return false;
        } else if (s == 'failed' || attempt >= maxAttempts) {
          if (mounted) {
            setState(() {
              _isGeneratingExercise = false;
              _exerciseGenerationProgress = 0.0;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('La génération a échoué. Réessayez.'),
                backgroundColor: AppTheme.error,
                action: SnackBarAction(
                  label: 'Réessayer',
                  textColor: Colors.white,
                  onPressed: _showDifficultySelector,
                ),
              ),
            );
          }
          return false;
        }

        // Avancer la barre de progression
        if (mounted)
          setState(() {
            _exerciseGenerationProgress =
                (_exerciseGenerationProgress + 0.08).clamp(0.3, 0.92);
            _exerciseGenerationStatus = attempt < 5
                ? 'Analyse du contenu...'
                : attempt < 15
                    ? 'Génération des questions...'
                    : 'Finalisation...';
          });
        return true;
      } catch (e) {
        if (mounted) {
          setState(() {
            _isGeneratingExercise = false;
            _exerciseGenerationProgress = 0.0;
          });
          handleError(e);
        }
        return false;
      }
    });
  }

  /// Coupe la lecture audio du résumé dès qu'on ouvre une autre page.
  ///
  /// L'écran des détails reste MONTÉ sous la route poussée : son `dispose()`
  /// — donc celui du lecteur audio — n'est jamais appelé, et la synthèse
  /// vocale continuerait de lire le résumé par-dessus le QCM.
  ///
  /// `pause()` est sans effet si rien n'est en cours (garde interne au
  /// service), l'appel peut donc être inconditionnel. Elle notifie `onPause`,
  /// ce qui remet le bouton du lecteur sur « Reprendre ».
  void _pauseReadingBeforeLeaving() {
    AudioService().pause();
  }

  /// Navigation vers l'écran du quiz personnalisé
  /// [exerciseId] : exercice déjà prêt → le quiz charge SES questions
  /// directement (ne repasse pas par la sélection de difficulté).
  void _navigateToPersonalizedQuiz({String? difficulty, int? exerciseId}) {
    setState(() {
      _isGeneratingExercise = false;
      _exerciseGenerationProgress = 1.0;
    });

    // QCM lancé → la lecture du résumé ne doit pas continuer par-dessus.
    _pauseReadingBeforeLeaving();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PersonalizedQuizScreen(
          summaryId: widget.summary.id,
          summaryTitle: widget.summary.title,
          difficulty: difficulty,
          exerciseId: exerciseId,
        ),
      ),
    ).then((_) {
      if (mounted)
        setState(() {
          _isGeneratingExercise = false;
          _exerciseGenerationProgress = 0.0;
        });
    });
  }

  Future<void> _pollExerciseStatus(int exerciseId, String difficulty) async {
    const maxAttempts =
        30; // 30 * 3s = 90s max (DeepSeek peut prendre jusqu'à 60s)
    for (int i = 0; i < maxAttempts; i++) {
      await Future.delayed(const Duration(seconds: 3));
      if (!mounted) return;

      try {
        final exercise = await _apiService.getExercise(exerciseId);
        final s = exercise['status'] ?? '';
        if (s == 'completed') {
          _navigateToQuiz(exerciseId, difficulty: difficulty);
          return;
        } else if (s == 'failed') {
          throw Exception('La génération a échoué. Veuillez réessayer.');
        }
        // still generating — continue polling
      } catch (e) {
        if (e.toString().contains('génération')) rethrow;
        // network hiccup — continue polling
      }
    }
    throw Exception('Délai dépassé. La génération prend trop de temps.');
  }

  void _navigateToQuiz(int exerciseId, {String difficulty = 'medium'}) {
    if (!mounted) return;
    _pauseReadingBeforeLeaving();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExerciseQuizScreen(
          exerciseId: exerciseId,
          exerciseTitle: 'QCM - ${widget.summary.title}',
          summaryId: widget.summary.id,
          difficulty: difficulty,
        ),
      ),
    );
  }

  Future<void> _showDifficultyBottomSheet() async {
    final theme = Theme.of(context);
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Niveau de difficulté',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Choisissez le niveau du QCM pour adapter les questions à votre niveau',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withOpacity(0.6),
                ),
              ),
              const SizedBox(height: 20),
              _buildDifficultyOption(
                context,
                'Facile',
                'Questions simples pour réviser les bases',
                Icons.sentiment_satisfied_rounded,
                Colors.green,
                'easy',
              ),
              const SizedBox(height: 10),
              _buildDifficultyOption(
                context,
                'Moyen',
                'Questions intermédiaires pour tester vos connaissances',
                Icons.sentiment_neutral_rounded,
                Colors.orange,
                'medium',
              ),
              const SizedBox(height: 10),
              _buildDifficultyOption(
                context,
                'Difficile',
                'Questions avancées pour approfondir votre maîtrise',
                Icons.sentiment_dissatisfied_rounded,
                Colors.red,
                'hard',
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );

    if (result != null && mounted) {
      _generatePersonalizedExercise(result);
    }
  }

  Widget _buildDifficultyOption(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    Color color,
    String difficulty,
  ) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => Navigator.of(context).pop(difficulty),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: color.withOpacity(0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withOpacity(0.6),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: color.withOpacity(0.6)),
          ],
        ),
      ),
    );
  }

  Future<void> _navigateToSubscription() async {
    _pauseReadingBeforeLeaving();
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ExerciseSubscriptionScreen()),
    );
    if (result == true) {
      _checkExerciseSubscription();
    }
  }

  Future<void> _secureScreen() async {
    // 🔒 PROTECTION CONTRE LES CAPTURES D'ÉCRAN
    if (!kIsWeb && Platform.isAndroid) {
      try {
        // API moderne : masquer les overlays système (statut + navigation)
        // setEnabledSystemUIOverlays est obsolète et supprimée des moteurs récents.
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.immersiveSticky,
          overlays: [],
        );
        // Bloquer les captures d'écran
        await SystemChannels.platform
            .invokeMethod('SystemChrome.setApplicationSwitcherDescription', {
          'label': 'Résumé sécurisé',
          'primaryColor': 0xFF000000,
        });
      } catch (e) {
        print('Erreur lors de la sécurisation de l\'écran: $e');
      }
    }
  }

  Future<void> _initiatePurchase() async {
    // Tâche 71 : sur iOS, aucun paiement externe. Le résumé s'achète
    // exclusivement via Apple In-App Purchase ; Android et Web gardent FlexPay.
    if (!kIsWeb && Platform.isIOS) {
      await _showApplePurchaseDialog();
      return;
    }

    final registeredPhone = ref.read(currentUserProvider)?.phone ??
        await StorageService().getRegisteredPhone() ??
        '';
    final TextEditingController phoneController =
        TextEditingController(text: registeredPhone);
    final recipient = PaymentRecipientController(payerPhone: registeredPhone);
    bool isLoading = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Acheter le résumé'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Prix: ${widget.summary.price.toStringAsFixed(0)} FC',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Colors.green,
                        ),
                  ),
                  const SizedBox(height: 16),
                  PaymentRecipientSelector(
                    controller: recipient,
                    apiService: _apiService,
                    onModeChanged: (_) => setState(() {}),
                  ),
                  if (!recipient.isGift) ...[
                    const SizedBox(height: 16),
                    TextField(
                      controller: phoneController,
                      decoration: const InputDecoration(
                        labelText: 'Numéro de téléphone',
                        hintText: 'Ex: 0973123456',
                        border: OutlineInputBorder(),
                        prefixText: '+243 ',
                      ),
                      keyboardType: TextInputType.phone,
                      maxLength: 10,
                      onChanged: (value) {
                        // Nettoyer le numéro
                        if (value.startsWith('+243')) {
                          phoneController.text = value.substring(4);
                        } else if (value.startsWith('243')) {
                          phoneController.text = value.substring(3);
                        }
                        phoneController.selection = TextSelection.fromPosition(
                          TextPosition(offset: phoneController.text.length),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Vous recevrez une demande de paiement sur votre téléphone.',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isLoading
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Annuler'),
                ),
                ElevatedButton(
                  onPressed: isLoading
                      ? null
                      : () async {
                          final isGift = recipient.isGift;
                          final phoneNumber = isGift
                              ? recipient.payerPhone.trim()
                              : phoneController.text.trim();

                          if (phoneNumber.isEmpty || phoneNumber.length < 9) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(isGift
                                    ? 'Veuillez saisir le numéro du payeur'
                                    : 'Veuillez saisir un numéro de téléphone valide'),
                                backgroundColor: Colors.red,
                              ),
                            );
                            return;
                          }

                          if (isGift && !recipient.isReady) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Vérifiez le numéro du bénéficiaire avant de payer'),
                                backgroundColor: Colors.red,
                              ),
                            );
                            return;
                          }

                          setState(() => isLoading = true);

                          try {
                            final result =
                                await _apiService.initiateSummaryPurchase(
                              summaryId: widget.summary.id,
                              phoneNumber: phoneNumber,
                              beneficiaryPhone: isGift
                                  ? recipient.beneficiaryPhone.trim()
                                  : null,
                            );

                            if (result['success'] == true) {
                              Navigator.of(dialogContext).pop();
                              await _navigateToPaymentStatus(
                                result,
                                isGift: isGift,
                                beneficiaryName: recipient.verifiedName,
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(result['error'] ??
                                      'Erreur lors de l\'initiation du paiement'),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          } catch (e) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Erreur: ${e.toString()}'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          } finally {
                            setState(() => isLoading = false);
                          }
                        },
                  child: isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Payer'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Aperçu affiché au réviseur Apple avant l'achat (contenu réel, tronqué).
  String get _applePreviewContent {
    final text = _summaryContent.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty || text == '__FETCH_REQUIRED__') {
      return 'Aperçu du résumé indisponible.';
    }
    return text.length > 240 ? '${text.substring(0, 240)}…' : text;
  }

  Future<void> _showApplePurchaseDialog() async {
    final theme = Theme.of(context);

    await showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Acheter le résumé'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Le réviseur doit voir le contenu concerné avant le paiement.
                Text(
                  widget.summary.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${widget.summary.subject} · Par ${widget.summary.authorName}',
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceVariant
                        .withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _applePreviewContent,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Prix du résumé : ${widget.summary.price.toStringAsFixed(0)} FC',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Le prix final est celui affiché par l\'App Store ci-dessous.',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textLight),
                ),
                const SizedBox(height: 12),
                ApplePurchaseButton(
                  summaryId: widget.summary.id,
                  summaryPrice: widget.summary.price,
                  title: widget.summary.title,
                  onSuccess: () {
                    if (!mounted) return;
                    Navigator.of(dialogContext).pop();
                    _checkPurchaseStatus();
                    _fetchFullSummary();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Achat Apple confirmé !'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Annuler'),
          ),
        ],
      ),
    );
  }

  Future<void> _navigateToPaymentStatus(
    Map<String, dynamic> paymentData, {
    bool isGift = false,
    String? beneficiaryName,
  }) async {
    final reference = paymentData['reference']?.toString() ?? '';
    final summaryTitle =
        paymentData['summary_title']?.toString() ?? widget.summary.title;
    final amount = paymentData['amount']?.toString() ??
        widget.summary.price.toStringAsFixed(0);
    final currency = paymentData['currency']?.toString() ?? 'CDF';
    final isSimulated = paymentData['simulated'] == true;

    if (isSimulated) {
      // Mode simulation → succès direct, rafraîchir l'état
      _checkPurchaseStatus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isGift
              ? 'Paiement réussi ! L\'achat a été attribué au bénéficiaire.'
              : 'Paiement réussi !'),
          backgroundColor: Colors.green,
        ),
      );
      return;
    }

    if (reference.isNotEmpty) {
      // Envoyer vers l'écran de statut et attendre le retour
      // PaymentStatusScreen fait pop(true) si succès, pop(false) sinon
      _pauseReadingBeforeLeaving();
      final paid = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => PaymentStatusScreen(
            transactionRef: reference,
            summaryTitle: summaryTitle,
            amount: amount,
            currency: currency,
            isGift: isGift,
            beneficiaryName: beneficiaryName,
          ),
        ),
      );

      // Revenu de PaymentStatusScreen → rafraîchir immédiatement
      if (mounted && paid == true) {
        _checkPurchaseStatus();
        // Forcer le rechargement du contenu complet (la liste renvoie du texte tronqué)
        _fetchFullSummary();
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(widget.summary.title),
          backgroundColor: AppTheme.primaryBlue,
        ),
        body: ApiErrorView(
          error: _error,
          onRetry: _fetchFullSummary,
        ),
      );
    }

    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    return SecureScreenWrapper(
      screenName: 'Résumé: ${widget.summary.title}',
      enableSecurity: _hasAccess,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header bleu cohérent avec ValidationScreen / SummariesScreen
              _buildDetailHeader(context, topPadding),

              // Contenu principal
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Carte info rapide
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: AppTheme.mediumShadow,
                      ),
                      // Auteur / date / prix : si le nom est trop long pour tenir
                      // sur une ligne, la zone passe en colonne (nom sur plusieurs
                      // lignes) et le prix reste dans sa propre zone.
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final author =
                              _fetchedAuthor ?? widget.summary.authorName;
                          final dateText = DateFormat('dd/MM/yyyy')
                              .format(widget.summary.createdAt);
                          final priceText =
                              '${widget.summary.price.toStringAsFixed(0)} FC';

                          final authorChip = _buildInfoChip(
                            context,
                            Icons.person_outline_rounded,
                            author,
                            wrap: true,
                          );
                          final dateChip = _buildInfoChip(
                            context,
                            Icons.calendar_today_rounded,
                            dateText,
                          );
                          // Plus de badge pour un résumé personnel gratuit :
                          // l'accès dépend de l'abonnement.
                          final priceBadge = widget.summary.isFree
                              ? const SizedBox.shrink()
                              : Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    priceText,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: theme.colorScheme.primary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                );

                          // Largeur nécessaire pour tout aligner sur une seule ligne.
                          const chipDecoration =
                              14.0 + 4.0; // icône + espacement
                          final oneLineWidth = chipDecoration +
                              _measureTextWidth(
                                  context, author, _chipTextStyle(theme)) +
                              12 +
                              chipDecoration +
                              _measureTextWidth(
                                  context, dateText, _chipTextStyle(theme)) +
                              (widget.summary.isFree
                                  ? 0
                                  : 12 +
                                      _measureTextWidth(
                                        context,
                                        priceText,
                                        const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700),
                                      ) +
                                      24);

                          // Espace horizontal insuffisant → disposition en colonne.
                          if (constraints.hasBoundedWidth &&
                              constraints.maxWidth < oneLineWidth) {
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      authorChip,
                                      const SizedBox(height: 6),
                                      dateChip,
                                    ],
                                  ),
                                ),
                                if (!widget.summary.isFree) ...[
                                  const SizedBox(width: 12),
                                  priceBadge,
                                ],
                              ],
                            );
                          }

                          return Row(
                            children: [
                              // Flexible : garde-fou, le nom ne peut jamais
                              // imposer sa largeur au prix.
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(child: authorChip),
                                    const SizedBox(width: 12),
                                    dateChip,
                                  ],
                                ),
                              ),
                              if (!widget.summary.isFree) ...[
                                const SizedBox(width: 12),
                                priceBadge,
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Badges auteur IA/CP (visible uniquement CP/Admin)
                    if (_userRole == 'CP' || _userRole == 'ADMIN') ...[
                      _buildAuthorBadge(),
                      const SizedBox(height: 16),
                    ],

                    // Widget de lecture audio
                    if (_hasAccess) ...[
                      Container(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: AppTheme.softShadow,
                        ),
                        padding: const EdgeInsets.all(16),
                        child: AudioPlayerWidget(
                          // La page affichée change manuellement → nouvelle
                          // instance : l'ancienne lecture est arrêtée et la
                          // suivante démarre sur le contenu réellement affiché.
                          key: ValueKey('summary-audio-$_audioStartPage'),
                          // Lecture à partir de la page affichée (tache34).
                          text: _audioText,
                          // Web : pages successives pour un enchaînement
                          // explicite et un affichage qui suit la lecture.
                          // Natif : text unique, comportement inchangé.
                          segments: kIsWeb ? _audioSegments : null,
                          onSegmentChanged: kIsWeb
                              ? (index) {
                                  final start = _audioStartIndex;
                                  if (mounted) {
                                    setState(
                                        () => _displayPage = start + index);
                                  }
                                }
                              : null,
                          title: 'Écouter le résumé',
                          rate: 0.5,
                          pitch: 1.0,
                          volume: 1.0,
                          language: 'fr-FR',
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Contenu du résumé
                    _hasAccess
                        ? Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: AppTheme.softShadow,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color:
                                            theme.colorScheme.primaryContainer,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(Icons.article_rounded,
                                          color: theme.colorScheme.primary,
                                          size: 18),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Contenu du résumé',
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                if (_isFetchingFullSummary)
                                  const Center(
                                      child: Padding(
                                    padding: EdgeInsets.symmetric(vertical: 20),
                                    child: CircularProgressIndicator(),
                                  ))
                                else
                                  AiContentView(
                                    content: _summaryContent,
                                    // Suivi Web de la page lue ; null sur
                                    // natif pour ne pas changer son
                                    // comportement de pagination.
                                    page: kIsWeb ? _displayPage : null,
                                    // La page affichée devient le point de
                                    // départ de la prochaine lecture audio.
                                    onPageChanged: (page) {
                                      if (page != _audioStartPage) {
                                        setState(() {
                                          _audioStartPage = page;
                                          _displayPage = page;
                                        });
                                      }
                                    },
                                  ),
                              ],
                            ),
                          )
                        : _buildLockedContent(theme),
                    // Bouton exercice QCM
                    if (_hasAccess && widget.summary.isValidated) ...[
                      const SizedBox(height: 16),
                      _buildExerciseButton(),
                    ],
                    const SizedBox(height: 40),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailHeader(BuildContext context, double topPadding) {
    return Container(
      width: double.infinity,
      padding:
          EdgeInsets.only(top: topPadding + 8, left: 20, right: 20, bottom: 18),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Ligne supérieure : back + icône + matière (compact)
          Row(
            children: [
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white, size: 22),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Détail du résumé',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.7),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.summary.subject,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.menu_book_rounded,
                    color: Colors.white, size: 22),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Titre du résumé
          Text(
            widget.summary.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  /// Style du texte des puces d'information (auteur / date).
  TextStyle _chipTextStyle(ThemeData theme) => TextStyle(
        color: theme.colorScheme.onSurface.withOpacity(0.7),
        fontSize: 12,
        fontWeight: FontWeight.w500,
      );

  /// Largeur d'une ligne de texte, sert à décider si les informations du
  /// résumé (auteur / date / prix) tiennent sur une seule ligne.
  double _measureTextWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
          text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      maxLines: 1,
      textDirection: Directionality.of(context),
    )..layout();
    return painter.width;
  }

  /// [wrap] = true : le texte peut passer sur plusieurs lignes (utilisé quand la
  /// zone bascule en colonne). Sinon il reste sur une ligne, tronqué si besoin.
  Widget _buildInfoChip(BuildContext context, IconData icon, String text,
      {bool wrap = false}) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon,
            size: 14, color: theme.colorScheme.onSurface.withOpacity(0.5)),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: _chipTextStyle(theme),
            maxLines: wrap ? null : 1,
            overflow: wrap ? null : TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildLockedContent(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Aperçu limité
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: AppTheme.softShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Text(
                    widget.summary.content
                        .substring(0, min(widget.summary.content.length, 150)),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurface.withOpacity(0.7),
                      height: 1.7,
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: 50,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            theme.colorScheme.surface
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Carte d'achat moderne
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                theme.colorScheme.primary,
                theme.colorScheme.primaryContainer,
                theme.colorScheme.primaryContainer,
              ],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: theme.colorScheme.primary.withOpacity(0.3),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.lock_rounded,
                    color: theme.colorScheme.onSurface, size: 28),
              ),
              const SizedBox(height: 16),
              Text(
                'Contenu Premium',
                style: TextStyle(
                  color: theme.colorScheme.onSurface,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Achetez ce résumé pour accéder au contenu complet et à la lecture audio.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withOpacity(0.85),
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 20),
              if (!widget.summary.isFree) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                    'Accès via abonnement',
                    style: TextStyle(
                      color: theme.colorScheme.onSurface,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: Icon(
                    widget.summary.isFree
                        ? Icons.download_rounded
                        : Icons.shopping_cart_rounded,
                    color: theme.colorScheme.onPrimary,
                  ),
                  label: Text(
                    widget.summary.isFree
                        ? 'Télécharger'
                        : 'Voir les abonnements',
                    style: TextStyle(
                      color: theme.colorScheme.onPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: theme.colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    elevation: 0,
                  ),
                  onPressed: () async {
                    if (widget.summary.isFree) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Téléchargement bientôt disponible'),
                          backgroundColor: AppTheme.success,
                        ),
                      );
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SubscriptionsScreen(),
                        ),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAuthorBadge() {
    final theme = Theme.of(context);
    final isAi = widget.summary.isAiGenerated;
    final isValidated = widget.summary.isValidated;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        boxShadow: AppTheme.softShadow,
      ),
      child: Row(
        children: [
          // Author type badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isAi
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isAi ? Icons.smart_toy_rounded : Icons.person_rounded,
                  size: 16,
                  color: isAi
                      ? theme.colorScheme.primary
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  isAi ? 'Généré par IA' : 'Rédigé par CP',
                  style: TextStyle(
                    color: isAi
                        ? theme.colorScheme.primary
                        : theme.colorScheme.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Validation badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: isValidated
                  ? AppTheme.success.withOpacity(0.1)
                  : theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isValidated
                      ? Icons.check_circle_rounded
                      : Icons.pending_rounded,
                  size: 16,
                  color:
                      isValidated ? AppTheme.success : theme.colorScheme.error,
                ),
                const SizedBox(width: 6),
                Text(
                  isValidated ? 'Validé' : 'Non validé',
                  style: TextStyle(
                    color: isValidated
                        ? AppTheme.success
                        : theme.colorScheme.error,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExerciseButton() {
    final theme = Theme.of(context);
    final hasAccess = _hasExerciseSubscription || _hasLocalExercise;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        // Gradient riche bleu foncé pour garantir un excellent contraste avec le texte blanc
        gradient: hasAccess
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.primaryBlueDark,
                  AppTheme.primaryBlue,
                  AppTheme.primaryBlueLight,
                ],
              )
            : null,
        color: hasAccess ? null : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: hasAccess
            ? [
                BoxShadow(
                    color: AppTheme.primaryBlue.withOpacity(0.35),
                    blurRadius: 16,
                    offset: const Offset(0, 6))
              ]
            : AppTheme.softShadow,
      ),
      child: Column(
        children: [
          Icon(
            hasAccess ? Icons.quiz_rounded : Icons.lock_rounded,
            size: 32,
            color: hasAccess
                ? Colors.white
                : theme.colorScheme.onSurface.withOpacity(0.5),
          ),
          const SizedBox(height: 10),
          Text(
            'Exercice QCM',
            style: TextStyle(
              color: hasAccess ? Colors.white : theme.colorScheme.onSurface,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hasAccess
                ? 'Testez vos connaissances avec un QCM généré par IA'
                : 'Abonnez-vous au service Exercices pour accéder aux QCM',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: hasAccess
                  ? Colors.white.withOpacity(0.92)
                  : theme.colorScheme.onSurface.withOpacity(0.6),
              fontSize: 12,
            ),
          ),
          if (_isGeneratingExercise) ...[
            const SizedBox(height: 12),
            ExerciseGenerationProgress(
              progress: _exerciseGenerationProgress,
              status: _exerciseGenerationStatus,
              // La carte parente est un dégradé bleu foncé → texte blanc + barre verte
              onDark: true,
              onCancel: () {
                setState(() {
                  _isGeneratingExercise = false;
                  _exerciseGenerationProgress = 0.0;
                });
              },
            ),
          ] else ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: hasAccess
                    ? (_isGeneratingExercise ? null : _showDifficultySelector)
                    : null,
                icon: _isGeneratingExercise
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppTheme.primaryBlue),
                      )
                    : Icon(
                        hasAccess
                            ? Icons.play_arrow_rounded
                            : Icons.lock_rounded,
                        size: 20,
                        color: hasAccess
                            ? AppTheme.primaryBlue
                            : theme.colorScheme.onSurface,
                      ),
                label: Text(
                  hasAccess ? 'Lancer le QCM' : 'Abonnement requis',
                  style: TextStyle(
                    color: hasAccess
                        ? AppTheme.primaryBlue
                        : theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  // Bouton BLANC à l'intérieur du gradient bleu → texte bleu lisible
                  backgroundColor: hasAccess
                      ? Colors.white
                      : theme.brightness == Brightness.dark
                          ? Colors.white10
                          : Colors.grey.shade100,
                  foregroundColor: hasAccess
                      ? AppTheme.primaryBlue
                      : theme.colorScheme.onSurface,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
              ),
            ),
          ], // fermeture bloc else (bouton)
          if (!hasAccess) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _navigateToSubscription(),
                icon: const Icon(Icons.diamond_rounded,
                    size: 18, color: Colors.white),
                label: const Text(
                  "S'abonner maintenant",
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7C3AED),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
