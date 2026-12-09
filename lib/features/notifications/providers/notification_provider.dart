import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/models/app_notification.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/notification_service.dart';
import 'package:resume_plus_clean/utils/unique_append.dart';

// ─── Unread count (live, updated by NotificationService) ────────────────────

class UnreadCountNotifier extends StateNotifier<int> {
  UnreadCountNotifier() : super(0) {
    _init();
  }

  final NotificationService _service = NotificationService();
  late final void Function(int) _listener;

  void _init() {
    _listener = (count) {
      if (mounted) state = count;
    };
    _service.addCountListener(_listener);
    // fetch immediately
    _service.fetchUnreadCount();
  }

  void refresh() => _service.refresh();

  @override
  void dispose() {
    _service.removeCountListener(_listener);
    super.dispose();
  }
}

final unreadCountProvider = StateNotifierProvider<UnreadCountNotifier, int>(
  (_) => UnreadCountNotifier(),
);

// ─── Notification list state ─────────────────────────────────────────────────

class NotificationsState {
  final List<UserNotification> items;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;
  final int currentPage;
  final int totalPages;
  final int unreadCount;
  final String search;
  final String typeFilter;
  final bool unreadOnly;

  const NotificationsState({
    this.items = const [],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
    this.currentPage = 1,
    this.totalPages = 1,
    this.unreadCount = 0,
    this.search = '',
    this.typeFilter = '',
    this.unreadOnly = false,
  });

  bool get hasMore => currentPage < totalPages;

  NotificationsState copyWith({
    List<UserNotification>? items,
    bool? isLoading,
    bool? isLoadingMore,
    String? error,
    int? currentPage,
    int? totalPages,
    int? unreadCount,
    String? search,
    String? typeFilter,
    bool? unreadOnly,
    bool clearError = false,
  }) {
    return NotificationsState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : (error ?? this.error),
      currentPage: currentPage ?? this.currentPage,
      totalPages: totalPages ?? this.totalPages,
      unreadCount: unreadCount ?? this.unreadCount,
      search: search ?? this.search,
      typeFilter: typeFilter ?? this.typeFilter,
      unreadOnly: unreadOnly ?? this.unreadOnly,
    );
  }
}

class NotificationsNotifier extends StateNotifier<NotificationsState> {
  NotificationsNotifier() : super(const NotificationsState());

  final ApiService _api = ApiService();
  int _generation = 0;

  Future<void> load({bool refresh = false}) async {
    // Une nouvelle recherche peut remplacer une requête déjà en cours ;
    // sa génération neutralise la réponse précédente.
    if (state.isLoading && !refresh) return;
    final generation = ++_generation;

    final page = refresh ? 1 : state.currentPage;

    state = state.copyWith(
      isLoading: refresh || page == 1,
      isLoadingMore: !refresh && page > 1,
      clearError: true,
    );

    try {
      final data = await _api.getNotifications(
        page: page,
        search: state.search,
        type: state.typeFilter,
        unreadOnly: state.unreadOnly,
      );
      if (!mounted || generation != _generation) return;
      final parsed = NotificationsPage.fromJson(data);

      state = state.copyWith(
        items: refresh || page == 1
            ? parsed.results
            : appendUnique(state.items, parsed.results, (n) => n.id),
        currentPage: parsed.page,
        totalPages: parsed.totalPages,
        unreadCount: parsed.unreadCount,
        isLoading: false,
        isLoadingMore: false,
      );
    } catch (e) {
      if (!mounted || generation != _generation) return;
      state = state.copyWith(
        isLoading: false,
        isLoadingMore: false,
        error: 'Erreur de chargement des notifications',
      );
    }
  }

  Future<void> loadMore() async {
    // Ne jamais empiler une page pendant qu'une recherche/actualisation est
    // en cours : sinon la page suivante serait ajoutée aux anciens résultats.
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;
    state = state.copyWith(currentPage: state.currentPage + 1);
    await load();
  }

  Future<void> refresh() => load(refresh: true);

  void setSearch(String q) {
    state = state.copyWith(search: q, currentPage: 1);
    load(refresh: true);
  }

  void setTypeFilter(String type) {
    state = state.copyWith(typeFilter: type, currentPage: 1);
    load(refresh: true);
  }

  void toggleUnreadOnly() {
    state = state.copyWith(unreadOnly: !state.unreadOnly, currentPage: 1);
    load(refresh: true);
  }

  Future<void> markRead(int userNotificationId) async {
    await _api.markNotificationRead(userNotificationId);
    state = state.copyWith(
      items: state.items.map((n) {
        if (n.id == userNotificationId) return n.copyWith(isRead: true);
        return n;
      }).toList(),
      unreadCount: (state.unreadCount - 1).clamp(0, state.unreadCount),
    );
    NotificationService().decrementUnread();
  }

  Future<void> markAllRead() async {
    await _api.markAllNotificationsRead();
    state = state.copyWith(
      items: state.items.map((n) => n.copyWith(isRead: true)).toList(),
      unreadCount: 0,
    );
    NotificationService().resetUnread();
  }
}

final notificationsProvider =
    StateNotifierProvider<NotificationsNotifier, NotificationsState>(
  (_) => NotificationsNotifier(),
);
