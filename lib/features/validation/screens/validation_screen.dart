import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/providers/tab_refresh_provider.dart';
import 'package:resume_plus_clean/features/validation/screens/edit_summary_screen.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/widgets/api_error_view.dart';
import 'package:resume_plus_clean/mixins/error_handler_mixin.dart';
import 'package:resume_plus_clean/utils/search_debouncer.dart';
import 'package:resume_plus_clean/utils/unique_append.dart';

class ValidationScreen extends ConsumerStatefulWidget {
  final int? initialSummaryId;

  const ValidationScreen({super.key, this.initialSummaryId});

  @override
  ConsumerState<ValidationScreen> createState() => _ValidationScreenState();
}

class _ValidationScreenState extends ConsumerState<ValidationScreen> with ErrorHandlerMixin {
  final ApiService _apiService = ApiService();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  static const int _pageSize = 20;

  List<Map<String, dynamic>> _summaries = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 1;

  // Compteurs GLOBAUX renvoyés par le serveur : ils portent sur tout
  // l'ensemble accessible (recherche comprise), pas sur la page chargée.
  int _totalCount = 0;
  int _validatedCount = 0;
  int _pendingCount = 0;

  dynamic _error;
  String _filter = 'all'; // 'all', 'validated', 'pending'
  String _searchQuery = '';
  Map<String, dynamic>? _selectedSummary;
  late final SearchDebouncer _searchDebouncer;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _searchDebouncer = SearchDebouncer(
      onSearch: (query) {
        if (!mounted) return;
        setState(() => _searchQuery = query);
        _loadSummaries();
      },
    );
    _loadSummaries();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _searchDebouncer.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 300) {
      _loadSummaries(reset: false);
    }
  }

  void _onSearchChanged(String query) {
    // Debounce commun (400 ms, minimum 3 caractères). L'ancienne requête est
    // neutralisée par `_generation` si elle répond après le changement.
    setState(() {});
    _searchDebouncer.update(query);
  }

  /// Charge la liste de validation par pages.
  ///
  /// `reset: true` repart de la page 1 (init, recherche, filtre, refresh) ;
  /// `reset: false` ajoute la page suivante quand on approche du bas.
  Future<void> _loadSummaries({bool reset = true}) async {
    if (!reset && (_isLoadingMore || !_hasMore || _isLoading)) return;
    final generation = ++_generation;

    if (reset) {
      setState(() {
        _isLoading = true;
        _error = null;
        _selectedSummary = null;
        _page = 1;
      });
    } else {
      setState(() => _isLoadingMore = true);
    }

    final requestedPage = reset ? 1 : _page + 1;

    try {
      final data = await _apiService.getSummariesForValidation(
        search: _searchQuery.isNotEmpty ? _searchQuery : null,
        page: requestedPage,
        pageSize: _pageSize,
        isValidated: _filter == 'validated'
            ? true
            : _filter == 'pending'
                ? false
                : null,
      );
      if (!mounted || generation != _generation) return;

      final summariesRaw = data['summaries'] as List<dynamic>? ?? [];
      final newItems = summariesRaw
          .map((s) => Map<String, dynamic>.from(s as Map))
          .toList();

      setState(() {
        if (reset) {
          _summaries = newItems;
        } else {
          _summaries = appendUnique(_summaries, newItems, (s) => s['id']);
        }
        _page = requestedPage;
        _hasMore = data['has_more'] == true;
        _totalCount = (data['total_count'] as num?)?.toInt() ?? _summaries.length;
        _validatedCount =
            (data['validated_count'] as num?)?.toInt() ?? _validatedCount;
        _pendingCount =
            (data['pending_count'] as num?)?.toInt() ?? _pendingCount;

        // If initialSummaryId is provided, find and select that summary
        if (reset && widget.initialSummaryId != null) {
          final summary = _summaries.firstWhere(
            (s) => s['id'] == widget.initialSummaryId,
            orElse: () => <String, dynamic>{},
          );
          if (summary.isNotEmpty) _selectedSummary = summary;
        }

        _isLoading = false;
        _isLoadingMore = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _isLoading = false;
        _isLoadingMore = false;
        if (reset) _error = e;
      });
    }
  }

  Future<void> _loadSummaryById(int summaryId) async {
    setState(() => _isLoading = true);

    try {
      final summary = await _apiService.getSummaryById(summaryId);
      setState(() {
        _selectedSummary = summary.toJson();
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = e;
        _isLoading = false;
      });
    }
  }

  /// La recherche et le filtre d'onglet sont désormais appliqués par le
  /// serveur ; la liste reçue est déjà celle à afficher.
  List<Map<String, dynamic>> get _filteredSummaries => _summaries;

  void _selectFilter(String value) {
    if (_filter == value) return;
    setState(() => _filter = value);
    _loadSummaries();
  }

  Future<void> _toggleValidation(Map<String, dynamic> summary) async {
    final currentlyValidated = summary['is_validated'] == true;
    final newState = !currentlyValidated;

    try {
      await _apiService.validateSummary(summary['id'], newState);

      setState(() {
        summary['is_validated'] = newState;
        // Les compteurs globaux suivent le changement de statut. Le total
        // reste inchangé : le résumé change d'onglet, il n'est pas supprimé.
        if (newState) {
          _validatedCount++;
          if (_pendingCount > 0) _pendingCount--;
        } else {
          if (_validatedCount > 0) _validatedCount--;
          _pendingCount++;
        }
        // Sous un onglet filtré, la carte quitte la liste si son statut ne
        // correspond plus à l'onglet affiché.
        if ((_filter == 'validated' && !newState) ||
            (_filter == 'pending' && newState)) {
          _summaries.removeWhere((s) => s['id'] == summary['id']);
        }
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(newState ? 'Résumé validé' : 'Résumé invalidé'),
            backgroundColor: newState ? AppTheme.success : AppTheme.error,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        handleError(e);
      }
    }
  }

  Future<void> _deleteSummary(Map<String, dynamic> summary) async {
    final titre = (summary['titre'] ?? 'ce résumé').toString();

    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer ce résumé ?'),
        content: Text(
          'Le résumé « $titre » sera définitivement supprimé, ainsi que les '
          'exercices QCM qui lui sont liés.\n\nCette action est irréversible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );

    if (confirme != true) return;

    try {
      await _apiService.deleteSummary(summary['id']);
    } catch (e) {
      if (mounted) {
        // Message métier du backend (résumé validé, achats liés...) remonté ici
        handleError(e);
        // La liste peut être obsolète (résumé supprimé entre-temps) : on la rafraîchit
        await _loadSummaries();
      }
      return;
    }

    // Retirer la carte immédiatement, puis resynchroniser avec le backend.
    // Le rafraîchissement est indépendant : un échec réseau ici ne doit pas
    // faire croire que la suppression a échoué.
    if (!mounted) return;
    setState(() {
      _summaries.removeWhere((s) => s['id'] == summary['id']);
      if (_selectedSummary?['id'] == summary['id']) {
        _selectedSummary = null;
      }
      if (_totalCount > 0) _totalCount--;
      if (summary['is_validated'] == true) {
        if (_validatedCount > 0) _validatedCount--;
      } else {
        if (_pendingCount > 0) _pendingCount--;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Résumé supprimé'),
        backgroundColor: AppTheme.success,
        duration: Duration(seconds: 2),
      ),
    );
    await _loadSummaries();
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;

    // Rafraîchir les données à chaque fois qu'on arrive sur l'onglet Validation
    ref.listen<int>(summariesRefreshProvider, (prev, next) {
      if (prev != next) {
        _loadSummaries();
      }
    });

    // Les compteurs viennent du serveur et restent globaux, même quand un
    // onglet est filtré ou qu'une page est en cours de chargement.
    final totalCount = _totalCount;
    final validatedCount = _validatedCount;
    final pendingCount = _pendingCount;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Column(
        children: [
          // Header
          Container(
            padding: EdgeInsets.only(top: topPadding + 8, left: 20, right: 20, bottom: 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppTheme.primaryBlueDark, AppTheme.primaryBlue, AppTheme.primaryBlueLight],
              ),
              borderRadius: BorderRadius.only(
                bottomLeft: Radius.circular(24),
                bottomRight: Radius.circular(24),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44, height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(Icons.verified_rounded, color: Colors.white, size: 24),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Validation',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              color: Colors.white, fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '$totalCount résumés',
                            style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    // Refresh button
                    IconButton(
                      onPressed: _isLoading ? null : _loadSummaries,
                      icon: _isLoading
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.refresh_rounded, color: Colors.white),
                      tooltip: 'Rafraîchir',
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Search Bar (Design cohérent avec la page Résumé)
                Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: TextField(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    cursorColor: Colors.white,
                    decoration: InputDecoration(
                      hintText: 'Rechercher par titre, professeur, matière...',
                      hintStyle: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 14),
                      prefixIcon: Icon(Icons.search_rounded, color: Colors.white.withOpacity(0.8), size: 20),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: Icon(Icons.close_rounded, color: Colors.white.withOpacity(0.8), size: 20),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged('');
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // Stats bar
                Row(
                  children: [
                    _buildStatBadge('Tous', totalCount, 'all'),
                    const SizedBox(width: 8),
                    _buildStatBadge('Validés', validatedCount, 'validated'),
                    const SizedBox(width: 8),
                    _buildStatBadge('En attente', pendingCount, 'pending'),
                  ],
                ),
              ],
            ),
          ),
          // Content
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryBlue))
                : _error != null
                    ? ApiErrorView(
                        error: _error,
                        onRetry: _loadSummaries,
                      )
                    : _filteredSummaries.isEmpty
                        ? _buildEmpty()
                        : RefreshIndicator(
                            onRefresh: () => _loadSummaries(),
                            child: ListView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.all(20),
                              itemCount: _filteredSummaries.length +
                                  (_isLoadingMore ? 1 : 0),
                              itemBuilder: (context, index) {
                                if (index >= _filteredSummaries.length) {
                                  // Pied de liste : indique qu'il reste des
                                  // résumés. `_onScroll` déclenche le chargement.
                                  return const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 16),
                                    child: Center(
                                      child: SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppTheme.primaryBlue,
                                        ),
                                      ),
                                    ),
                                  );
                                }
                                return _buildSummaryCard(
                                    _filteredSummaries[index]);
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatBadge(String label, int count, String filterValue) {
    final isActive = _filter == filterValue;
    return GestureDetector(
      onTap: () => _selectFilter(filterValue),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isActive ? Colors.white : Colors.white.withOpacity(0.15),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$count',
              style: TextStyle(
                color: isActive ? AppTheme.primaryBlue : Colors.white,
                fontWeight: FontWeight.w700, fontSize: 13,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: isActive ? AppTheme.primaryBlue : Colors.white.withOpacity(0.8),
                fontSize: 12, fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCard(Map<String, dynamic> summary) {
    final isValidated = summary['is_validated'] == true;
    final authorType = summary['author_type'] ?? 'cp';
    final isAi = authorType == 'ai';

    // Règle métier : un résumé DÉJÀ ACHETÉ ne peut plus être invalidé ni
    // supprimé — il a été vendu, on ne le retire pas de la circulation.
    // `has_purchases` est fourni par `GET /summaries/validation/` ; le backend
    // reste l'autorité (il refuse l'opération même si l'appel venait d'ailleurs).
    final hasPurchases = summary['has_purchases'] == true;
    // Seule l'invalidation est bloquée : re-valider un résumé acheté qui ne
    // serait plus publié reste possible.
    final invalidationBloquee = isValidated && hasPurchases;

    final cardColor = Theme.of(context).colorScheme.surface;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isValidated 
              ? AppTheme.success.withOpacity(0.3) 
              : Theme.of(context).dividerColor.withOpacity(0.1),
          width: isValidated ? 1.5 : 1,
        ),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Author badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isAi
                      ? const Color(0xFF7C3AED).withOpacity(0.1)
                      : AppTheme.primaryBlue.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isAi ? Icons.smart_toy_rounded : Icons.person_rounded,
                      size: 14,
                      color: isAi ? const Color(0xFF7C3AED) : AppTheme.primaryBlue,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isAi ? 'IA' : 'CP',
                      style: TextStyle(
                        color: isAi ? const Color(0xFF7C3AED) : AppTheme.primaryBlue,
                        fontSize: 11, fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Validation status
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isValidated ? AppTheme.success.withOpacity(0.1) : AppTheme.error.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isValidated ? Icons.check_circle_rounded : Icons.pending_rounded,
                      size: 14,
                      color: isValidated ? AppTheme.success : AppTheme.error,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isValidated ? 'Validé' : 'En attente',
                      style: TextStyle(
                        color: isValidated ? AppTheme.success : AppTheme.error,
                        fontSize: 11, fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                '${(summary['prix'] ?? 0).toString()} FC',
                style: const TextStyle(
                  color: AppTheme.primaryBlue, fontWeight: FontWeight.w700, fontSize: 13,
                ),
              ),
              // Suppression réservée aux résumés EN ATTENTE : un résumé déjà
              // validé/publié reste non supprimable (comportement inchangé).
              // Elle est également masquée pour un résumé déjà acheté, que le
              // backend refuse de toute façon de supprimer.
              if (!isValidated && !hasPurchases)
                IconButton(
                  onPressed: () => _deleteSummary(summary),
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  color: AppTheme.error,
                  tooltip: 'Supprimer ce résumé',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            summary['titre'] ?? 'Sans titre',
            style: TextStyle(
              fontWeight: FontWeight.w600, 
              fontSize: 15,
              color: Theme.of(context).colorScheme.onSurface
            ),
            maxLines: 2, overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            summary['course_name'] ?? '',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), 
              fontSize: 12
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Par ${summary['author_name'] ?? 'Inconnu'}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
              fontSize: 12
            ),
          ),
          // Résumé vendu : on explique pourquoi les actions de retrait sont
          // bloquées, plutôt que de laisser l'utilisateur devant des boutons
          // inertes ou devant une erreur du backend.
          if (hasPurchases) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withOpacity(0.06),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_rounded, size: 14, color: AppTheme.primaryBlue),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Résumé déjà acheté : il ne peut plus être invalidé ni supprimé.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface.withOpacity(0.75),
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          // Action buttons
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => EditSummaryScreen(summary: summary),
                      ),
                    ).then((_) => _loadSummaries());
                  },
                  icon: const Icon(Icons.edit_rounded, size: 16),
                  label: const Text('Modifier'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primaryBlue,
                    side: const BorderSide(color: AppTheme.primaryBlue),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  // « Invalider » est désactivé pour un résumé déjà acheté :
                  // le cadenas et l'encart ci-dessus en donnent la raison.
                  // « Valider » reste toujours possible.
                  onPressed: invalidationBloquee
                      ? null
                      : () => _toggleValidation(summary),
                  icon: Icon(
                    invalidationBloquee
                        ? Icons.lock_rounded
                        : isValidated
                            ? Icons.cancel_rounded
                            : Icons.check_circle_rounded,
                    size: 16,
                  ),
                  label: Text(isValidated ? 'Invalider' : 'Valider'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isValidated ? AppTheme.error : AppTheme.success,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    final isSearching = _searchQuery.isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80, height: 80,
              decoration: BoxDecoration(
                color: isSearching ? Colors.grey.withOpacity(0.1) : AppTheme.success.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isSearching ? Icons.search_off_rounded : Icons.verified_rounded,
                size: 36,
                color: isSearching ? Colors.grey : AppTheme.success,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isSearching ? 'Aucun résultat' : 'Aucun résumé trouvé',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              isSearching
                  ? 'Aucun résumé ne correspond à votre recherche "$_searchQuery".'
                  : 'Il n\'y a aucun résumé correspondant au filtre sélectionné.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textLight, fontSize: 13),
            ),
            if (isSearching)
              TextButton(
                onPressed: () {
                  _searchController.clear();
                  _onSearchChanged('');
                },
                child: const Text('Effacer la recherche'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void setState(VoidCallback fn) {
    if (mounted) super.setState(fn);
  }
}
