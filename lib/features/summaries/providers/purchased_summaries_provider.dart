import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/utils/unique_append.dart';

final apiServiceProvider = Provider<ApiService>((ref) => ApiService());

/// État paginé des achats (TACHE4 : chargement progressif, 10 par page).
class PurchasedSummariesState {
  final List<dynamic> items;
  final int count;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;

  const PurchasedSummariesState({
    this.items = const [],
    this.count = 0,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
  });

  bool get hasMore => items.length < count;

  PurchasedSummariesState copyWith({
    List<dynamic>? items,
    int? count,
    bool? isLoading,
    bool? isLoadingMore,
    String? error,
    bool clearError = false,
  }) {
    return PurchasedSummariesState(
      items: items ?? this.items,
      count: count ?? this.count,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Source des données de la liste :
/// - [PurchasedListSource.achetes] → endpoint `/summaries/achetes/` : une
///   entrée par résumé réellement acheté (dédupliqué côté serveur) ;
/// - [PurchasedListSource.purchases] → endpoint `/purchases/` : journal brut
///   des transactions (historique, tous statuts, conservé intact).
enum PurchasedListSource { achetes, purchases }

/// Notifier paginé : `refresh()` recharge la page 1, `loadMore()` ajoute
/// la page suivante (appelé automatiquement au défilement).
class PurchasedSummariesNotifier
    extends StateNotifier<PurchasedSummariesState> {
  PurchasedSummariesNotifier({required this.source})
      : super(const PurchasedSummariesState());

  final ApiService _api = ApiService();
  static const int _pageSize = 10;

  final PurchasedListSource source;

  int _page = 1;
  String _search = '';
  int _generation = 0;

  String get search => _search;

  Future<List<dynamic>> _resumesPersonnelsLocaux() async {
    if (source != PurchasedListSource.achetes) return [];
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return [];
    try {
      final locaux = await PersonalContentStore.listSummaries();
      if (AccountScope.currentOwnerId != owner) return [];
      final q = _search.trim().toLowerCase();
      return locaux
          .where((s) =>
              q.isEmpty ||
              s.title.toLowerCase().contains(q) ||
              s.content.toLowerCase().contains(q))
          .map(
              (s) => {...s.toJson(), 'scope': 'personal', 'is_purchased': true})
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<PurchasesPage> _fetch(int page) async {
    return switch (source) {
      PurchasedListSource.achetes => await _api.getAchetesSummaries(
          page: page,
          pageSize: _pageSize,
          search: _search.isEmpty ? null : _search,
        ),
      PurchasedListSource.purchases => await _api.getPurchasedSummaries(
          page: page,
          pageSize: _pageSize,
          search: _search.isEmpty ? null : _search,
        ),
    };
  }

  /// Recherche serveur : elle porte sur toutes les pages, pas seulement sur
  /// celles déjà chargées. Les résultats précédents sont masqués le temps de
  /// la requête pour ne jamais présenter une ancienne liste comme la nouvelle.
  Future<void> setSearch(String query) async {
    final q = query.trim();
    if (q == _search) return;
    _search = q;
    _page = 1;
    state = state.copyWith(
      items: const [],
      count: 0,
      isLoading: true,
      isLoadingMore: false,
      clearError: true,
    );
    await refresh();
  }

  Future<void> refresh() async {
    final generation = ++_generation;
    _page = 1;
    state = state.copyWith(isLoading: true, clearError: true);
    final owner = AccountScope.currentOwnerId;
    final locaux = await _resumesPersonnelsLocaux();
    try {
      final page = await _fetch(1);
      if (!mounted ||
          generation != _generation ||
          AccountScope.currentOwnerId != owner) return;
      // « Résumé acheté » = résumés personnels générés (acquis à vie) +
      // éventuels achats individuels historiques, dédoublonnés.
      final idsServeur =
          page.items.whereType<Map>().map((e) => e['id']).toSet();
      final idsLocaux = locaux.whereType<Map>().map((e) => e['id']).toSet();
      // Tous les éléments serveur sont conservés ; seuls les doublons
      // locaux/serveur sont écartés. (L'ancien filtre inversait la condition
      // et supprimait tous les paiements serveur → historique vide.)
      final fusion = [
        ...locaux,
        ...page.items.where((e) => e is! Map || !idsLocaux.contains(e['id'])),
      ];
      final extraLocaux =
          idsLocaux.where((id) => !idsServeur.contains(id)).length;
      state = PurchasedSummariesState(
          items: fusion, count: page.count + extraLocaux);
    } catch (e) {
      if (!mounted ||
          generation != _generation ||
          AccountScope.currentOwnerId != owner) return;
      if (locaux.isNotEmpty) {
        state = PurchasedSummariesState(items: locaux, count: locaux.length);
        return;
      }
      state = state.copyWith(
          isLoading: false, error: 'Impossible de charger la liste: $e');
    }
  }

  Future<void> loadMore() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;
    final generation = _generation;
    state = state.copyWith(isLoadingMore: true);
    try {
      final page = await _fetch(_page + 1);
      if (!mounted || generation != _generation) return;
      _page += 1;
      state = PurchasedSummariesState(
        items: appendUnique(
          state.items,
          page.items,
          (item) => item is Map ? item['id'] : item,
        ),
        count: page.count,
      );
    } catch (e) {
      if (!mounted || generation != _generation) return;
      // Échec de chargement d'une page : on laisse l'utilisateur réessayer
      // en remontant/redescendant (le footer réapparaît au prochain scroll).
      state = state.copyWith(isLoadingMore: false);
    }
  }
}

/// « Résumés Achetés » : résumés réellement achetés, DÉDUPLIQUÉS (une carte par
/// résumé) — source `/summaries/achetes/` (le serveur ne renvoie que les achats
/// au statut `completed`).
final purchasedSummariesProvider =
    StateNotifierProvider<PurchasedSummariesNotifier, PurchasedSummariesState>(
  (ref) {
    final notifier =
        PurchasedSummariesNotifier(source: PurchasedListSource.achetes);
    Future.microtask(notifier.refresh); // chargement initial page 1
    return notifier;
  },
);

/// « Historique des Paiements » : journal brut des transactions (tous statuts,
/// tentatives échouées comprises) — source `/purchases/`.
final purchaseHistoryProvider =
    StateNotifierProvider<PurchasedSummariesNotifier, PurchasedSummariesState>(
  (ref) {
    final notifier =
        PurchasedSummariesNotifier(source: PurchasedListSource.purchases);
    Future.microtask(notifier.refresh); // chargement initial page 1
    return notifier;
  },
);
