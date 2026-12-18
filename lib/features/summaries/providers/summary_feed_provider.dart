import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/models/summary.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/utils/unique_append.dart';

/// Filtres partagés par les onglets de l'écran Résumés (tâche 60, axe 2).
class SummaryFeedFilter {
  final String search;
  final String professeurNom;
  final DateTime? dateDebut;
  final DateTime? dateFin;

  const SummaryFeedFilter({
    this.search = '',
    this.professeurNom = '',
    this.dateDebut,
    this.dateFin,
  });

  SummaryFeedFilter copyWith({
    String? search,
    String? professeurNom,
    DateTime? dateDebut,
    DateTime? dateFin,
    bool clearDates = false,
  }) {
    return SummaryFeedFilter(
      search: search ?? this.search,
      professeurNom: professeurNom ?? this.professeurNom,
      dateDebut: clearDates ? null : (dateDebut ?? this.dateDebut),
      dateFin: clearDates ? null : (dateFin ?? this.dateFin),
    );
  }
}

class SummaryFeedState {
  final List<Summary> items;
  final bool isLoading;
  final bool isLoadingMore;
  final bool hasMore;
  final String? error;
  final int page;
  final int? count;
  final String tab;
  final SummaryFeedFilter filter;

  const SummaryFeedState({
    this.items = const [],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.hasMore = false,
    this.error,
    this.page = 1,
    this.count,
    this.tab = 'all',
    this.filter = const SummaryFeedFilter(),
  });

  SummaryFeedState copyWith({
    List<Summary>? items,
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasMore,
    String? error,
    bool clearError = false,
    int? page,
    int? count,
    String? tab,
    SummaryFeedFilter? filter,
  }) {
    return SummaryFeedState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      error: clearError ? null : (error ?? this.error),
      page: page ?? this.page,
      count: count ?? this.count,
      tab: tab ?? this.tab,
      filter: filter ?? this.filter,
    );
  }
}

/// Charge les pages de résumés côté serveur.
///
/// Un changement d'onglet ou de filtre incrémente [_generation] : une réponse
/// lente de l'ancienne requête ne peut donc pas écraser le nouvel état.
class SummaryFeedNotifier extends StateNotifier<SummaryFeedState> {
  SummaryFeedNotifier(this._api) : super(const SummaryFeedState());

  final ApiService _api;
  int _generation = 0;
  static const int pageSize = 20;

  bool? _isFreeFor(String tab) {
    if (tab == 'free') return true;
    if (tab == 'paid') return false;
    return null;
  }

  /// Résumés personnels du compte actif stockés dans SQLite, filtrés comme
  /// les onglets (payant/recherche/professeur/dates) et triés récemment.
  Future<List<Summary>> _locauxFiltres(String tab, SummaryFeedFilter f) async {
    final tous = await PersonalContentStore.listSummaries();
    return filtrerResumesLocaux(tous, tab, f);
  }

  Future<void> load({
    required String tab,
    SummaryFeedFilter? filter,
  }) async {
    final filtre = filter ?? state.filter;
    final generation = ++_generation;
    final owner = AccountScope.currentOwnerId;

    state = state.copyWith(
      tab: tab,
      filter: filtre,
      items: const [],
      isLoading: true,
      isLoadingMore: false,
      hasMore: false,
      page: 1,
      count: null,
      clearError: true,
    );

    List<Summary> locaux = [];
    try {
      locaux = await _locauxFiltres(tab, filtre);
    } catch (_) {}
    try {
      final page = await _api.getSummariesPage(
        page: 1,
        pageSize: pageSize,
        search: filtre.search,
        isFree: _isFreeFor(tab),
        professeurNom: filtre.professeurNom,
        dateDebut: filtre.dateDebut,
        dateFin: filtre.dateFin,
        ordering: '-created_at',
      );
      if (!mounted ||
          generation != _generation ||
          AccountScope.currentOwnerId != owner) return;
      // Les résumés personnels locaux restent visibles dans l'onglet Résumé
      // même après la purge serveur ; dédoublonnés par identifiant.
      final fusion = appendUnique(locaux, page.items, (s) => s.id);
      state = state.copyWith(
        items: fusion,
        isLoading: false,
        hasMore: page.hasMore,
        page: 1,
        count: (page.count ?? page.items.length) +
            locaux.where((l) => !page.items.any((p) => p.id == l.id)).length,
        clearError: true,
      );
    } catch (e) {
      if (!mounted ||
          generation != _generation ||
          AccountScope.currentOwnerId != owner) return;
      if (locaux.isNotEmpty) {
        state = state.copyWith(
          items: locaux,
          isLoading: false,
          hasMore: false,
          page: 1,
          count: locaux.length,
          clearError: true,
        );
        return;
      }
      state = state.copyWith(
        isLoading: false,
        error: ApiService.getErrorMessage(e),
      );
    }
  }

  Future<void> loadMore() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;

    final generation = _generation;
    state = state.copyWith(isLoadingMore: true, clearError: true);

    try {
      final page = await _api.getSummariesPage(
        page: state.page + 1,
        pageSize: pageSize,
        search: state.filter.search,
        isFree: _isFreeFor(state.tab),
        professeurNom: state.filter.professeurNom,
        dateDebut: state.filter.dateDebut,
        dateFin: state.filter.dateFin,
        ordering: '-created_at',
      );
      if (!mounted || generation != _generation) return;
      state = state.copyWith(
        items: appendUnique(state.items, page.items, (s) => s.id),
        isLoadingMore: false,
        hasMore: page.hasMore,
        page: state.page + 1,
        count: page.count,
        clearError: true,
      );
    } catch (e) {
      if (!mounted || generation != _generation) return;
      state = state.copyWith(
        isLoadingMore: false,
        error: ApiService.getErrorMessage(e),
      );
    }
  }

  Future<void> refresh() => load(tab: state.tab, filter: state.filter);
}

final summaryFeedProvider =
    StateNotifierProvider<SummaryFeedNotifier, SummaryFeedState>(
  (ref) => SummaryFeedNotifier(ApiService()),
);

/// Filtre les résumés personnels locaux comme les onglets de l'écran Résumés
/// (payant/gratuit, recherche, professeur, dates), triés du plus récent.
List<Summary> filtrerResumesLocaux(
    List<Summary> tous, String tab, SummaryFeedFilter f) {
  bool? gratuit;
  if (tab == 'free') gratuit = true;
  if (tab == 'paid') gratuit = false;
  final q = f.search.trim().toLowerCase();
  final prof = f.professeurNom.trim().toLowerCase();
  final resultat = tous.where((s) {
    if (gratuit != null && s.isFree != gratuit) return false;
    if (q.isNotEmpty &&
        !s.title.toLowerCase().contains(q) &&
        !s.content.toLowerCase().contains(q)) {
      return false;
    }
    if (prof.isNotEmpty && !s.professorName.toLowerCase().contains(prof)) {
      return false;
    }
    if (f.dateDebut != null &&
        s.createdAt.isBefore(DateTime(
            f.dateDebut!.year, f.dateDebut!.month, f.dateDebut!.day))) {
      return false;
    }
    if (f.dateFin != null) {
      final fin = DateTime(
          f.dateFin!.year, f.dateFin!.month, f.dateFin!.day, 23, 59, 59);
      if (s.createdAt.isAfter(fin)) return false;
    }
    return true;
  }).toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return resultat;
}
