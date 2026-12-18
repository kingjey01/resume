import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/features/auth/providers/auth_provider.dart';
import 'package:resume_plus_clean/models/user.dart';
import 'package:resume_plus_clean/features/home/providers/summary_provider.dart';
import 'package:resume_plus_clean/models/summary.dart' as model;
import 'package:resume_plus_clean/utils/search_debouncer.dart';
import 'package:resume_plus_clean/providers/tab_refresh_provider.dart';
import 'package:resume_plus_clean/features/home/widgets/summary_card.dart';
import 'package:resume_plus_clean/features/home/widgets/course_tile.dart';
import 'package:resume_plus_clean/features/upload/screens/upload_choice_screen.dart';
import 'package:resume_plus_clean/features/upload/screens/audio_sessions_screen.dart';
import 'package:resume_plus_clean/features/settings/screens/settings_screen.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/personal_course_service.dart';
import 'package:resume_plus_clean/features/auth/screens/profile_completion_screen.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/features/notifications/providers/notification_provider.dart';
import 'package:resume_plus_clean/features/notifications/screens/notifications_screen.dart';
import 'package:resume_plus_clean/services/notification_service.dart';
import 'package:resume_plus_clean/features/app/screens/main_navigation_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ApiService _apiService = ApiService();
  late final SearchDebouncer _searchDebouncer;
  String _searchDraft = '';
  String _userRole = 'ETUDIANT';
  bool _isLoadingProfile = true;
  List<Map<String, dynamic>> _courses = [];
  bool _isLoadingCourses = true;
  bool _showAllCourses = false;
  bool _isRefreshing = false;

  // Demande CP
  bool _cpRequestPending = false;
  String? _cpRequestStatus; // pending / approved / rejected
  bool _cpRequestBlocked =
      false; // une demande active/approuvée existe pour la promotion
  String _userPhone = ''; // téléphone du profil (préempli dans la demande CP)
  String? _publicId;
  // Le statut de la demande CP arrive dans un SECOND appel réseau, après le
  // profil. Tant qu'il n'est pas connu, on n'affiche RIEN : sinon un étudiant
  // déjà couvert voyait apparaître puis disparaître la bannière « Demander ».
  bool _cpStatusLoaded = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _searchDebouncer = SearchDebouncer(
      onSearch: (query) {
        if (!mounted) return;
        ref.read(searchQueryProvider.notifier).state = query;
      },
    );
    _loadUserProfile();
    NotificationService().startPolling();
  }

  Future<void> _loadUserProfile() async {
    try {
      final profile = await _apiService.getUserProfile();
      print('👤 Profil utilisateur: $profile');

      final userProfile = profile['profile'];
      if (userProfile != null) {
        final universite = userProfile['universite'];
        final promotion = userProfile['promotion'];
        final filiere = userProfile['filiere'];

        print('🎓 Université: $universite');
        print('📚 Promotion: $promotion');
        print('📖 Filière: $filiere');

        // Les informations de cohorte sont facultatives pour un étudiant
        // (parcours public). Elles restent obligatoires pour un CP/ADMIN,
        // dont l'espace dépend de la structure université → filière → promo.
        final role = userProfile['groupe']?.toString() ?? 'ETUDIANT';
        final cohorteIncomplete =
            universite == null || promotion == null || filiere == null;
        if (cohorteIncomplete && (role == 'CP' || role == 'ADMIN')) {
          print('⚠️ Profil CP incomplet - redirection vers complétion');
          if (mounted) {
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => const ProfileCompletionScreen(),
              ),
            );
            return;
          }
        }
      }

      setState(() {
        _userRole = profile['profile']?['groupe'] ?? 'ETUDIANT';
        _userPhone = profile['profile']?['phone']?.toString() ?? '';
        _publicId = profile['profile']?['public_id']?.toString();
        _isLoadingProfile = false;
      });
      // Charger les cours seulement après le profil
      _loadCourses();
      // Charger le statut de la demande CP (si étudiant)
      _loadCPRequestStatus();
    } catch (e) {
      print('❌ Erreur chargement profil: $e');
      setState(() {
        _isLoadingProfile = false;
        _isLoadingCourses = false;
      });
    }
  }

  /// Charge le statut de la demande CP de l'utilisateur (étudiant) + signale si
  /// la combinaison Université + Filière + Promotion est déjà couverte.
  Future<void> _loadCPRequestStatus() async {
    try {
      final result = await _apiService.getCPRequestStatus();
      if (!mounted) return;
      final request = result['request'];
      final combinationBlocked = result['combination_blocked'] == true;
      setState(() {
        _cpRequestBlocked = combinationBlocked;
        _cpRequestStatus = request != null ? request['status'] : null;
        _cpRequestPending = request != null && request['status'] == 'pending';
        _cpStatusLoaded = true;
      });
    } catch (e) {
      // Non bloquant : on retombe sur « aucune demande connue », donc bannière
      // visible et soumission possible — le backend reste l'autorité finale
      // (il refuse une demande en double).
      if (mounted) {
        setState(() => _cpStatusLoaded = true);
      }
      print('⚠️ Erreur chargement statut demande CP: $e');
    }
  }

  /// Vrai si l'utilisateur ne peut plus faire de demande de CP : une demande
  /// est en attente, ou la combinaison Université + Filière + Promotion est
  /// déjà couverte (demande en attente/validée, ou CP existant).
  ///
  /// Dans ce cas la bannière n'est PAS affichée du tout — et non plus affichée
  /// grisée (tache34, point 3).
  bool get _cpRequestImpossible => _cpRequestPending || _cpRequestBlocked;

  /// Bannière "Demander à devenir CP" affichée pour les étudiants.
  /// Absente dès qu'une demande ne peut plus être déposée.
  Widget _buildCPRequestBanner(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.primaryBlue.withOpacity(0.08),
            AppTheme.primaryBlueLight.withOpacity(0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppTheme.primaryBlue.withOpacity(0.15),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppTheme.primaryBlue, AppTheme.primaryBlueLight],
              ),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.workspace_premium_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Devenez Chef de Promotion',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryBlue,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Créez des cours, enregistrez des séances et publiez des résumés pour les étudiants.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withOpacity(0.6),
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: _showCPRequestDialog,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.primaryBlue.withOpacity(0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: const Text(
                'Demander',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Affiche le formulaire de demande pour devenir CP.
  Future<void> _showCPRequestDialog() async {
    // Même règle que l'affichage de la bannière : on n'ouvre pas un formulaire
    // dont la soumission serait refusée par le backend.
    if (_cpRequestImpossible) return;

    final TextEditingController motivationCtrl = TextEditingController();
    final TextEditingController emailCtrl = TextEditingController(
      text: ref.read(currentUserProvider)?.email ?? '',
    );
    // Téléphone : prérempli avec celui du profil, mais modifiable.
    final TextEditingController phoneCtrl =
        TextEditingController(text: _userPhone);
    bool isSubmitting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.workspace_premium_rounded,
                  color: AppTheme.primaryBlue),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Demander à devenir CP',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'En devenant Chef de Promotion (CP), vous pourrez créer des cours, '
                'enregistrer des séances et publier des résumés pour les étudiants.',
                style: const TextStyle(fontSize: 14, height: 1.5),
              ),
              const SizedBox(height: 16),
              // Champ email TOUJOURS visible (hors zone de défilement)
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'Email (pour les notifications)',
                  hintText: 'Vous recevrez la réponse de l\'administrateur ici',
                  prefixIcon: const Icon(Icons.mail_outline_rounded),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  filled: true,
                ),
              ),
              const SizedBox(height: 12),
              // Champ téléphone : obligatoire, prérempli depuis le profil, modifiable
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: 'Numéro de téléphone *',
                  hintText: 'Votre numéro pour le contact',
                  prefixIcon: const Icon(Icons.phone_outlined),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  filled: true,
                ),
              ),
              const SizedBox(height: 12),
              // Motivation seule dans une zone scrollable (écrans petits)
              Flexible(
                child: SingleChildScrollView(
                  child: TextField(
                    controller: motivationCtrl,
                    maxLines: 4,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: 'Motivation (optionnel)',
                      hintText: 'Pourquoi souhaitez-vous devenir CP ?',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                      filled: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              // Boutons TOUJOURS côte à côte (Row + Expanded)
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: TextButton(
                        onPressed: isSubmitting
                            ? null
                            : () => Navigator.pop(dialogContext),
                        child: const Text('Annuler'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed: isSubmitting
                            ? null
                            : () async {
                                final email = emailCtrl.text.trim();
                                final phone = phoneCtrl.text.trim();
                                if (email.isEmpty || phone.isEmpty) {
                                  ScaffoldMessenger.of(dialogContext)
                                      .showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Email et numéro de téléphone sont requis.'),
                                      backgroundColor: AppTheme.error,
                                    ),
                                  );
                                  return;
                                }
                                setDialogState(() => isSubmitting = true);
                                try {
                                  await _apiService.createCPRequest(
                                    motivation: motivationCtrl.text.trim(),
                                    email: email,
                                    phone: phone,
                                  );
                                  if (!dialogContext.mounted) return;
                                  Navigator.pop(dialogContext);
                                  if (mounted) {
                                    setState(() {
                                      _cpRequestStatus = 'pending';
                                      _cpRequestPending = true;
                                    });
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Demande envoyée. Elle sera traitée par un administrateur.'),
                                        backgroundColor: AppTheme.success,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (!dialogContext.mounted) return;
                                  setDialogState(() => isSubmitting = false);
                                  ScaffoldMessenger.of(dialogContext)
                                      .showSnackBar(
                                    SnackBar(
                                      content:
                                          Text(ApiService.getErrorMessage(e)),
                                      backgroundColor: AppTheme.error,
                                    ),
                                  );
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryBlue,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        child: isSubmitting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Text('Envoyer la demande'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _loadCourses() async {
    // Cours personnels du compte actif (SQLite) + catalogue partagé serveur.
    final owner = AccountScope.currentOwnerId;
    final cours = <Map<String, dynamic>>[];
    try {
      final locaux = await PersonalCourseService().listCourses();
      var indexLocal = 0;
      for (final row in locaux) {
        indexLocal++;
        final serverId = (row['server_id'] as num?)?.toInt();
        final localId = (row['local_id'] as num?)?.toInt();
        cours.add({
          // Identifiant négatif = cours purement local (jamais envoyé au
          // serveur) pour ne jamais interroger Django avec un id local.
          'id': (serverId != null && serverId > 0)
              ? serverId
              : -(localId ?? indexLocal),
          'client_id': row['client_id'],
          'title': row['nom'] ?? 'Cours sans nom',
          'filiere': (row['filiere']?.toString().trim().isNotEmpty == true)
              ? row['filiere'].toString()
              : (row['matiere']?.toString().trim().isNotEmpty == true
                  ? row['matiere'].toString()
                  : 'Personnel'),
          'personal': true,
        });
      }
    } catch (_) {}
    try {
      final coursesData = await _apiService.getCourses();
      for (final c in coursesData) {
        if (c['scope']?.toString() == 'personal') continue;
        cours.add({
          'id': c['id'] ?? 0,
          'title': c['nom'] ?? 'Cours sans nom',
          'filiere': c['filiere_nom'] ?? c['filiere'] ?? 'Non définie',
          'personal': false,
        });
      }
    } catch (e) {
      print('⚠️ Catalogue partagé indisponible: $e');
    }
    if (!mounted || AccountScope.currentOwnerId != owner) return;
    setState(() {
      _courses = cours;
      _isLoadingCourses = false;
    });
  }

  Future<void> _loadCoursesOld() async {
    try {
      print('🔄 Chargement des cours...');
      final coursesData = await _apiService.getCourses();
      print('✅ Cours chargés: ${coursesData.length} cours');
      setState(() {
        _courses = coursesData
            .map((c) => {
                  'id': c['id'] ?? 0,
                  'title': c['nom'] ?? 'Cours sans nom',
                  'filiere': c['filiere_nom'] ?? c['filiere'] ?? 'Non définie',
                })
            .toList();
        _isLoadingCourses = false;
      });
    } catch (e) {
      print('❌ Erreur chargement cours: $e');
      setState(() {
        _isLoadingCourses = false;
      });
    }
  }

  Future<void> _refreshAll() async {
    print('🔄 Pull-to-refresh déclenché');
    await ref.refresh(recentSummariesProvider.future);
    await _loadCourses();
    // Après acceptation d'une demande CP, le rôle a pu changer → re-vérifier.
    await _recheckCPAfterRefresh();
  }

  /// Rafraîchissement GLOBAL après un refresh manuel (icône ou pull-to-refresh).
  ///
  /// 1. Recharge l'utilisateur depuis le backend dans l'état GLOBAL
  ///    (authProvider). C'est ce qui fait reconstruire la barre de navigation
  ///    (4 → 5 onglets) et cet écran (FAB « + »…) sans déconnexion.
  /// 2. Re-synchronise les données locales liées au profil (téléphone, statut
  ///    de demande CP, complétude du profil).
  /// 3. Si l'utilisateur vient d'être accepté comme CP (et n'a pas encore fait
  ///    son onboarding), déclenche l'onboarding CP immédiatement.
  Future<void> _recheckCPAfterRefresh() async {
    final refreshed =
        await ref.read(authProvider.notifier).refreshCurrentUser();
    // Recharger aussi les données locales du profil (rôle affiché par _userRole
    // se resynchronise déjà via currentUserRoleProvider dans build).
    await _loadUserProfile();
    final user = ref.read(authProvider).valueOrNull;
    if (refreshed &&
        user != null &&
        user.isCP &&
        !user.cpOnboardingCompleted &&
        mounted) {
      MainNavigationScreen.navKey.currentState?.checkCPOnboarding();
    }
  }

  void _onSearchChanged(String query) {
    // Debounce commun : 400 ms, minimum 3 caractères. Le résultat n'est
    // affiché qu'une fois la requête réellement appliquée.
    if (_searchDraft != query) {
      setState(() => _searchDraft = query);
    }
    _searchDebouncer.update(query);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // Rôle RÉACTIF : resynchronise _userRole quand l'état global change
    // (rafraîchissement global après acceptation CP) → FAB « + », bannière
    // « devenir CP », badges auteur, icône micro… se mettent à jour sans
    // reconnexion ni redémarrage.
    //
    // ⚠️ `null` = rôle pas encore connu (profil global en cours de chargement
    // ou en erreur) : on n'écrase JAMAIS le rôle déjà connu avec cet état
    // « inconnu ». Sinon un CP validé repassait en « ETUDIANT » le temps du
    // chargement → bannière de demande CP réaffichée et bouton « + » masqué
    // (voire durablement si le chargement global échouait).
    final liveRole = ref.watch(currentUserRoleProvider);
    if (liveRole != null && liveRole != _userRole) {
      _userRole = liveRole;
    }
    final summariesAsync = ref.watch(recentSummariesProvider);
    final searchDraft = _searchDraft.trim();
    final searchApplied = ref.watch(searchQueryProvider).trim();
    final searchResultsAsync = ref.watch(searchResultsProvider);
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    // Recharger les données quand la session utilisateur change (login d'un autre compte)
    ref.listen<int>(userSessionVersionProvider, (prev, next) {
      if (prev != next) {
        print(
            '🔄 [Home] Changement de session détecté ($prev → $next) — rechargement des données');
        _apiService.clearSession();
        // Ne jamais conserver la recherche d'un autre compte.
        _searchDebouncer.clear();
        _searchController.clear();
        ref.read(searchQueryProvider.notifier).state = '';
        if (mounted) setState(() => _searchDraft = '');
        _loadUserProfile();
        ref.invalidate(recentSummariesProvider);
      }
    });

    // Écouter les changements d'état auth pour détecter un nouvel utilisateur
    // (`valueOrNull` : un état en chargement/erreur vaut « pas d'utilisateur »,
    // et ne doit pas faire planter le listener).
    ref.listen<AsyncValue<User?>>(authProvider, (prev, next) {
      final nextUser = next.valueOrNull;
      if (prev?.valueOrNull?.id != nextUser?.id && nextUser != null) {
        print(
            '🔄 [Home] Nouvel utilisateur détecté (id=${nextUser.id}) — rechargement des données');
        _apiService.clearSession();
        _searchDebouncer.clear();
        _searchController.clear();
        ref.read(searchQueryProvider.notifier).state = '';
        if (mounted) setState(() => _searchDraft = '');
        _loadUserProfile();
        ref.invalidate(recentSummariesProvider);
      }
    });

    // Rafraîchir les données à chaque fois qu'on arrive sur l'onglet Accueil
    ref.listen<int>(homeRefreshProvider, (prev, next) {
      if (prev != next) {
        print('🔄 [Home] Onglet Accueil sélectionné — rafraîchissement');
        _loadCourses();
        // Le statut de la demande CP est rechargé ici aussi : sans cela, un
        // étudiant dont la demande vient d'être validée (ou dont la promotion
        // vient d'être couverte) continuait de voir la bannière « Demander »
        // jusqu'au prochain redémarrage (tache34, point 3).
        _loadCPRequestStatus();
        ref.invalidate(recentSummariesProvider);
      }
    });

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      // Le rôle est connu soit via l'état global réactif (authProvider), soit
      // via le profil chargé localement : le bouton « + » apparaît dès que
      // l'un des deux est disponible, sans attendre le second appel réseau.
      // Le « + » est accessible à tous : un étudiant crée ses cours et
      // enregistre ses audios dans son espace personnel.
      floatingActionButton: (_isLoadingProfile && liveRole == null)
          ? null
          : FloatingActionButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => UploadChoiceScreen(
                      personalOnly: _userRole != 'CP' && _userRole != 'ADMIN',
                    ),
                  ),
                );
              },
              backgroundColor: AppTheme.primaryBlue,
              child: const Icon(Icons.add, color: Colors.white, size: 28),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      body: summariesAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppTheme.primaryBlue),
        ),
        error: (err, stack) => Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 48, color: AppTheme.error),
              const SizedBox(height: 16),
              Text('Erreur de chargement', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => ref.invalidate(recentSummariesProvider),
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
        data: (summaries) => RefreshIndicator(
          onRefresh: _refreshAll,
          color: AppTheme.primaryBlue,
          displacement: 40,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header bleu courbé
                _buildCurvedHeader(context, topPadding),

                const SizedBox(height: 20),

                // Section résumés récents
                if (searchDraft.isNotEmpty)
                  _buildSearchResults(
                    context,
                    searchResultsAsync,
                    searchDraft,
                    searchApplied,
                    theme,
                  )
                else if (summaries.isEmpty)
                  _buildEmptyState(context)
                else ...[
                  _buildSectionHeader(
                      context, 'Résumés récents', Icons.access_time_rounded,
                      showViewAll: summaries.length > 4),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 230,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: summaries.length > 4 ? 4 : summaries.length,
                      itemBuilder: (context, index) {
                        return Container(
                          width: 260,
                          margin: const EdgeInsets.only(right: 14),
                          child: SummaryCard(
                              summary: summaries[index],
                              showAuthorBadge:
                                  _userRole == 'CP' || _userRole == 'ADMIN'),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),
                  _buildSectionHeader(
                      context, 'Parcourir les cours', Icons.school_rounded,
                      showViewAll: _courses.length > 4,
                      onViewAll: () =>
                          setState(() => _showAllCourses = !_showAllCourses)),
                  const SizedBox(height: 12),
                  if (_isLoadingCourses)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(
                            color: AppTheme.primaryBlue),
                      ),
                    )
                  else if (_courses.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 16),
                      child: Text(
                        'Aucun cours disponible',
                        style: theme.textTheme.bodyMedium,
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: _showAllCourses
                          ? _courses.length
                          : (_courses.length > 4 ? 4 : _courses.length),
                      itemBuilder: (context, index) {
                        final course = _courses[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: CourseTile(
                            courseId: course['id'] as int,
                            title: course['title'] as String,
                            filiere: course['filiere'] as String,
                            personal: course['personal'] == true,
                            courseClientId: course['client_id']?.toString(),
                          ),
                        );
                      },
                    ),
                ],
                const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCurvedHeader(BuildContext context, double topPadding) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Fond courbé bleu
        ClipPath(
          clipper: _HeaderClipper(),
          child: Container(
            height: 340 + topPadding,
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
            ),
          ),
        ),
        // Contenu du header
        Padding(
          padding: EdgeInsets.only(top: topPadding + 16, left: 20, right: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: titre + actions
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Muhtasari+',
                          style: Theme.of(context)
                              .textTheme
                              .headlineMedium
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (_userRole == 'ETUDIANT') ...[
                          const SizedBox(height: 4),
                          Text(
                            'Trouvez vos résumés de cours',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                  color: Colors.white.withOpacity(0.8),
                                ),
                          ),
                          if (_publicId != null && _publicId!.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              'ID ${_publicId!}',
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.9),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      _buildHeaderIconButton(
                        Icons.refresh_rounded,
                        () async {
                          if (_isRefreshing) return;
                          setState(() => _isRefreshing = true);
                          await ref.refresh(recentSummariesProvider.future);
                          await _loadCourses();
                          await _recheckCPAfterRefresh();
                          if (mounted) setState(() => _isRefreshing = false);
                        },
                        isLoading: _isRefreshing,
                      ),
                      const SizedBox(width: 8),
                      PopupMenuButton<String>(
                        tooltip: 'Options',
                        offset: const Offset(0, 48),
                        color: Colors.white,
                        surfaceTintColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        onSelected: (choix) {
                          switch (choix) {
                            case 'notifications':
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const NotificationsScreen(),
                                ),
                              );
                              break;
                            case 'queue':
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const AudioSessionsScreen(),
                                ),
                              );
                              break;
                            case 'settings':
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const SettingsScreen(),
                                ),
                              );
                              break;
                          }
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem<String>(
                            value: 'notifications',
                            child: Row(
                              children: const [
                                Icon(Icons.notifications_rounded,
                                    color: AppTheme.primaryBlue, size: 20),
                                SizedBox(width: 12),
                                Text('Notifications',
                                    style: TextStyle(
                                        color: Colors.black87,
                                        fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'queue',
                            child: Row(
                              children: const [
                                Icon(Icons.mic_rounded,
                                    color: AppTheme.primaryBlue, size: 20),
                                SizedBox(width: 12),
                                Text('File d\'attente',
                                    style: TextStyle(
                                        color: Colors.black87,
                                        fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'settings',
                            child: Row(
                              children: const [
                                Icon(Icons.settings_rounded,
                                    color: AppTheme.primaryBlue, size: 20),
                                SizedBox(width: 12),
                                Text('Paramètres',
                                    style: TextStyle(
                                        color: Colors.black87,
                                        fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ),
                        ],
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.more_vert_rounded,
                              color: Colors.white, size: 22),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Information parrainage (discrète, au-dessus de la recherche)
              Text(
                'Parrainez vos proches et gagnez des heures supplémentaires ! Ils bénéficient de minutes d\'essai à l\'inscription et, lorsqu\'ils achètent leur premier forfait d\'au moins 3 heures, vous recevez 1 heure de bonus dans votre portefeuille après validation du paiement.',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.85),
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 16),
              // Barre de recherche entièrement intégrée dans le fond bleu,
              // centrée et élargie (max 720 px sur grands écrans).
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Container(
                    width: double.infinity,
                    height: 50,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(25),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primaryBlueDark.withOpacity(0.15),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      onChanged: _onSearchChanged,
                      style: const TextStyle(color: Colors.black87),
                      decoration: InputDecoration(
                        hintText: 'Rechercher un résumé...',
                        hintStyle: const TextStyle(color: Colors.black54),
                        prefixIcon: const Icon(Icons.search_rounded,
                            color: Colors.black54),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded,
                                    color: Colors.black54, size: 20),
                                onPressed: () {
                                  _searchController.clear();
                                  _searchDebouncer.clear();
                                  ref.read(searchQueryProvider.notifier).state =
                                      '';
                                  setState(() => _searchDraft = '');
                                  _searchFocusNode.requestFocus();
                                },
                              )
                            : null,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        filled: false,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeaderIconButton(IconData icon, VoidCallback onTap,
      {bool isLoading = false}) {
    return GestureDetector(
      onTap: isLoading ? null : onTap,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.2),
          shape: BoxShape.circle,
        ),
        child: isLoading
            ? const Padding(
                padding: EdgeInsets.all(10),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  Widget _buildSearchRowNotificationButton(BuildContext context) {
    final unread = ref.watch(unreadCountProvider);
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const NotificationsScreen()),
      ),
      child: Container(
        height: 50,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.2),
          shape: BoxShape.circle,
        ),
        child: Stack(
          children: [
            const Center(
              child: Icon(Icons.notifications_rounded,
                  color: Colors.white, size: 24),
            ),
            if (unread > 0)
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  width: 17,
                  height: 17,
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(
                      unread > 99 ? '99' : '$unread',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Résultats de la recherche Accueil : résumés via l'API + cours déjà
  /// chargés pour la cohorte, filtrés localement lorsque la requête est
  /// appliquée. Pendant le debounce, aucun ancien résultat n'est affiché.
  Widget _buildSearchResults(
    BuildContext context,
    AsyncValue<List<model.Summary>> resultats,
    String saisie,
    String appliquee,
    ThemeData theme,
  ) {
    if (saisie.length < kSearchMinCharacters) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Text(
          'Saisissez au moins $kSearchMinCharacters caractères pour rechercher.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }

    final enAttente = saisie != appliquee;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          'Résultats pour « $saisie »',
          Icons.search_rounded,
        ),
        const SizedBox(height: 12),
        if (enAttente)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(color: AppTheme.primaryBlue),
            ),
          )
        else
          resultats.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(color: AppTheme.primaryBlue),
              ),
            ),
            error: (err, stack) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Erreur de recherche',
                      style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(ApiService.getErrorMessage(err),
                      style: theme.textTheme.bodySmall),
                  TextButton(
                    onPressed: () => ref.invalidate(searchResultsProvider),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
            data: (resumes) {
              final requete = saisie.toLowerCase();
              final cours = _courses
                  .where((c) {
                    final titre = (c['title'] ?? '').toString().toLowerCase();
                    final filiere =
                        (c['filiere'] ?? '').toString().toLowerCase();
                    return titre.contains(requete) || filiere.contains(requete);
                  })
                  .take(5)
                  .toList();

              if (resumes.isEmpty && cours.isEmpty) {
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                  child: Text(
                    'Aucun résultat pour « $saisie ».',
                    style: theme.textTheme.bodyMedium,
                  ),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final resume in resumes)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                      child: SizedBox(
                        height: 230,
                        child: SummaryCard(
                          summary: resume,
                          showAuthorBadge:
                              _userRole == 'CP' || _userRole == 'ADMIN',
                        ),
                      ),
                    ),
                  if (cours.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _buildSectionHeader(context, 'Cours', Icons.school_rounded),
                    const SizedBox(height: 12),
                    for (final course in cours)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                        child: CourseTile(
                          courseId: course['id'] as int,
                          title: course['title'] as String,
                          filiere: course['filiere'] as String,
                          personal: course['personal'] == true,
                          courseClientId: course['client_id']?.toString(),
                        ),
                      ),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title, IconData icon,
      {bool showViewAll = false, VoidCallback? onViewAll}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppTheme.primaryBlue.withOpacity(0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: AppTheme.primaryBlue, size: 20),
          ),
          const SizedBox(width: 10),
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          if (showViewAll)
            TextButton(
              onPressed: onViewAll,
              child: Text(
                'Voir tout',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppTheme.primaryBlue,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    // Message personnalisé selon le niveau de l'utilisateur
    final isCP = _userRole == 'CP';
    final title =
        isCP ? 'Aucun résumé pour le moment' : 'Aucun résumé disponible';
    final message = isCP
        ? 'Créez votre premier résumé en cliquant sur le bouton +'
        : 'Retrouvez les résumés réels de votre promotion à partir des scéances de cours';

    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.menu_book_rounded,
                size: 48,
                color: AppTheme.primaryBlue,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withOpacity(0.7),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchDebouncer.dispose();
    super.dispose();
  }
}

class _HeaderClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final path = Path();
    path.lineTo(0, size.height - 50);
    path.quadraticBezierTo(
      size.width / 2,
      size.height + 10,
      size.width,
      size.height - 50,
    );
    path.lineTo(size.width, 0);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
