import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/models/app_notification.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/notification_service.dart';
import 'package:resume_plus_clean/services/notification_store.dart';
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
    // Affichage immédiat depuis SQLite, sans GET serveur pour la liste.
    state = state.copyWith(
      isLoading: true,
      isLoadingMore: false,
      clearError: true,
    );
    await _lireLocal();
    if (!mounted) return;
    state = state.copyWith(isLoading: false);
    // Synchronisation des manques en arrière-plan (limitée à 1 fois/2 min).
    unawaited(NotificationStore.instance.syncFromServer(force: false).then((_) {
      if (mounted) _lireLocal();
    }));
  }

  Future<void> _lireLocal() async {
    final items = await NotificationStore.list(
      search: state.search,
      type: state.typeFilter,
      unreadOnly: state.unreadOnly,
    );
    final unread = await NotificationStore.unreadCount();
    if (!mounted) return;
    state = state.copyWith(
      items: items,
      unreadCount: unread,
      currentPage: 1,
      totalPages: 1,
      isLoading: false,
      isLoadingMore: false,
    );
  }

  Future<void> loadMore() async {
    // Toutes les notifications locales sont déjà chargées.
  }

  Future<void> refresh() async {
    // Pull-to-refresh explicite : synchronisation serveur forcée.
    await NotificationStore.instance.syncFromServer(force: true);
    await _lireLocal();
    NotificationService().setUnreadCount(await NotificationStore.unreadCount());
  }

  void setSearch(String q) {
    state = state.copyWith(search: q, currentPage: 1);
    _lireLocal();
  }

  void setTypeFilter(String type) {
    state = state.copyWith(typeFilter: type, currentPage: 1);
    _lireLocal();
  }

  void toggleUnreadOnly() {
    state = state.copyWith(unreadOnly: !state.unreadOnly, currentPage: 1);
    _lireLocal();
  }

  Future<void> markRead(int userNotificationId) async {
    state = state.copyWith(
      items: state.items.map((n) {
        if (n.id == userNotificationId) return n.copyWith(isRead: true);
        return n;
      }).toList(),
      unreadCount: (state.unreadCount - 1).clamp(0, state.unreadCount),
    );
    await NotificationStore.markRead(userNotificationId);
    NotificationService().decrementUnread();
  }

  Future<void> markAllRead() async {
    state = state.copyWith(
      items: state.items.map((n) => n.copyWith(isRead: true)).toList(),
      unreadCount: 0,
    );
    await NotificationStore.markAllRead();
    NotificationService().resetUnread();
  }
}

final notificationsProvider =
    StateNotifierProvider<NotificationsNotifier, NotificationsState>(
  (_) => NotificationsNotifier(),
);
