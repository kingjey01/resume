import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/features/summaries/providers/purchased_summaries_provider.dart';
import 'package:resume_plus_clean/providers/tab_refresh_provider.dart';
import 'package:resume_plus_clean/models/summary.dart';
import 'package:resume_plus_clean/features/summary_details/screens/summary_details_screen.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/utils/search_debouncer.dart';

class PurchasesScreen extends ConsumerStatefulWidget {
  const PurchasesScreen({super.key});

  @override
  ConsumerState<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends ConsumerState<PurchasesScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late final SearchDebouncer _searchDebouncer;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _searchDraft = '';

  // Contrôleurs de scroll pour la pagination au seuil (au lieu de charger
  // toutes les pages dès que le footer devient visible).
  final ScrollController _summaryScrollController = ScrollController();
  final ScrollController _historyScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _searchDebouncer = SearchDebouncer(
      onSearch: (query) {
        if (!mounted) return;
        setState(() => _searchQuery = query);
        // Recherche serveur : les deux onglets parcourent toutes leurs pages,
        // pas seulement celles déjà chargées.
        ref.read(purchasedSummariesProvider.notifier).setSearch(query);
        ref.read(purchaseHistoryProvider.notifier).setSearch(query);
      },
    );
    _summaryScrollController.addListener(_onSummaryScroll);
    _historyScrollController.addListener(_onHistoryScroll);
  }

  @override
  void dispose() {
    _summaryScrollController.dispose();
    _historyScrollController.dispose();
    _searchController.dispose();
    _searchDebouncer.dispose();
    _tabController.dispose();
    super.dispose();
  }

  /// Charge la page suivante quand on approche du bas de la liste des achats.
  void _onSummaryScroll() {
    if (_summaryScrollController.position.pixels >=
        _summaryScrollController.position.maxScrollExtent - 200) {
      ref.read(purchasedSummariesProvider.notifier).loadMore();
    }
  }

  /// Charge la page suivante quand on approche du bas de l'historique.
  void _onHistoryScroll() {
    if (_historyScrollController.position.pixels >=
        _historyScrollController.position.maxScrollExtent - 200) {
      ref.read(purchaseHistoryProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    // Rafraîchir les données à chaque fois qu'on arrive sur l'onglet Achats
    ref.listen<int>(purchasesRefreshProvider, (prev, next) {
      if (prev != next) {
        ref.read(purchasedSummariesProvider.notifier).refresh();
        ref.read(purchaseHistoryProvider.notifier).refresh();
      }
    });

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Column(
        children: [
          // Header avec gradient bleu
          Container(
            padding: EdgeInsets.only(
                top: topPadding + 16, left: 20, right: 20, bottom: 0),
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Mes Achats',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        ref.read(purchasedSummariesProvider.notifier).refresh();
                        ref.read(purchaseHistoryProvider.notifier).refresh();
                      },
                      icon: const Icon(Icons.refresh_rounded,
                          color: Colors.white),
                      tooltip: 'Rafraîchir',
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                // Barre de recherche pill
                Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(23),
                  ),
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Rechercher...',
                      hintStyle: TextStyle(
                          color: Colors.white.withOpacity(0.7), fontSize: 14),
                      prefixIcon: Icon(Icons.search_rounded,
                          color: Colors.white.withOpacity(0.8)),
                      suffixIcon: _searchDraft.isNotEmpty
                          ? IconButton(
                              icon: Icon(Icons.close_rounded,
                                  color: Colors.white.withOpacity(0.8),
                                  size: 20),
                              onPressed: () {
                                _searchController.clear();
                                _searchDebouncer.clear();
                                setState(() {
                                  _searchDraft = '';
                                  _searchQuery = '';
                                });
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      filled: false,
                    ),
                    onChanged: (value) {
                      setState(() => _searchDraft = value);
                      _searchDebouncer.update(value);
                    },
                  ),
                ),
                const SizedBox(height: 14),
                // Tabs
                TabBar(
                  controller: _tabController,
                  labelColor: Colors.white,
                  unselectedLabelColor: Colors.white.withOpacity(0.6),
                  indicatorColor: Colors.white,
                  indicatorWeight: 3,
                  indicatorSize: TabBarIndicatorSize.label,
                  dividerColor: Colors.transparent,
                  labelStyle: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                  unselectedLabelStyle: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w500),
                  tabs: const [
                    Tab(text: 'Résumés Achetés'),
                    Tab(text: 'Historique Paiements'),
                  ],
                ),
              ],
            ),
          ),

          // Contenu des onglets
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildPurchasedSummariesTab(),
                _buildPaymentHistoryTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPurchasedSummariesTab() {
    final state = ref.watch(purchasedSummariesProvider);

    return RefreshIndicator(
      onRefresh: () => ref.read(purchasedSummariesProvider.notifier).refresh(),
      child: _buildPaginatedList(
        state: state,
        emptyIcon: Icons.library_books_outlined,
        emptyTitle: _searchQuery.isNotEmpty
            ? 'Aucun résumé trouvé'
            : 'Aucun résumé acheté',
        emptySubtitle: _searchQuery.isNotEmpty
            ? 'Essayez avec d\'autres mots-clés'
            : 'Vos résumés achetés apparaîtront ici',
        errorTitle: 'Erreur lors du chargement des résumés achetés',
        // Endpoint /summaries/achetes/ (dédupliqué) : chaque entrée est un
        // objet Summary (une carte par résumé — pas de doublon, même si
        // plusieurs transactions complétées existent en base).
        extraFilter: (p) => p is Map && p['titre'] != null,
        itemBuilder: (summary) => _buildPurchasedSummaryCard(summary),
        scrollController: _summaryScrollController,
      ),
    );
  }

  /// Carte d'un résumé acheté (objet Summary dédupliqué) — ouvre le résumé.
  Widget _buildPurchasedSummaryCard(dynamic raw) {
    final theme = Theme.of(context);
    final summary = _toSummaryForOpen(raw);
    if (summary == null) return const SizedBox.shrink();

    final estPersonnel = raw is Map && raw['scope'] == 'personal';
    final amountText = !estPersonnel && summary.price > 0
        ? '${summary.price.toStringAsFixed(0)} CDF'
        : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openPurchasedSummary(summary),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.success.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.check_circle_rounded,
                              size: 14, color: AppTheme.success),
                          const SizedBox(width: 4),
                          Text(
                            estPersonnel ? 'ACQUIS À VIE' : 'ACHETÉ',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.success,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (amountText != null)
                      Text(
                        amountText,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  summary.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (summary.subject.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    summary.subject,
                    style: TextStyle(
                      color: theme.colorScheme.onSurface.withOpacity(0.7),
                      fontSize: 12,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () => _openPurchasedSummary(summary),
                    icon: const Icon(Icons.visibility_rounded, size: 17),
                    label:
                        const Text('Consulter', style: TextStyle(fontSize: 13)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openPurchasedSummary(Summary summary) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => SummaryDetailsScreen(summary: summary),
      ),
    );
  }

  /// Convertit l'objet Summary sérialisé en modèle [Summary]. Le contenu est
  /// marqué `__FETCH_REQUIRED__` : l'écran de détail re-fetch le texte complet
  /// par id (comportement identique à l'ancienne carte d'achat).
  Summary? _toSummaryForOpen(dynamic raw) {
    try {
      if (raw is! Map) return null;
      final base = Summary.fromJson(Map<String, dynamic>.from(raw));
      return Summary(
        id: base.id,
        title: base.title,
        subject: base.subject,
        filiereName: base.filiereName,
        imageUrl: base.imageUrl,
        content: '__FETCH_REQUIRED__',
        price: base.price,
        isFree: false,
        authorName: base.authorName,
        createdAt: base.createdAt,
        updatedAt: base.updatedAt,
        isPurchased: true,
        courseId: base.courseId,
        authorType: base.authorType,
        isValidated: true,
        professorName: base.professorName,
      );
    } catch (_) {
      return null;
    }
  }

  Widget _buildPaymentHistoryTab() {
    final state = ref.watch(purchaseHistoryProvider);

    return RefreshIndicator(
      onRefresh: () => ref.read(purchaseHistoryProvider.notifier).refresh(),
      child: _buildPaginatedList(
        state: state,
        emptyIcon: Icons.payment_outlined,
        emptyTitle: _searchQuery.isNotEmpty
            ? 'Aucun paiement trouvé'
            : 'Aucun historique de paiement',
        emptySubtitle: _searchQuery.isNotEmpty
            ? 'Essayez avec d\'autres mots-clés'
            : 'Vos paiements apparaîtront ici',
        errorTitle: 'Erreur lors du chargement de l\'historique',
        extraFilter: (p) => true,
        itemBuilder: (purchase) {
          try {
            return _buildPaymentHistoryCard(purchase);
          } catch (e) {
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Erreur d\'affichage: $e'),
              ),
            );
          }
        },
        scrollController: _historyScrollController,
      ),
    );
  }

  /// Liste paginée partagée (TACHE4) : charge la page suivante automatiquement
  /// quand le footer « Charger plus » devient visible au défilement.
  Widget _buildPaginatedList({
    required PurchasedSummariesState state,
    required String emptyTitle,
    required String emptySubtitle,
    required IconData emptyIcon,
    required String errorTitle,
    required bool Function(dynamic) extraFilter,
    required Widget Function(dynamic) itemBuilder,
    ScrollController? scrollController,
  }) {
    if (state.isLoading && state.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.error != null && state.items.isEmpty) {
      return _buildErrorState(errorTitle);
    }

    // Le filtrage texte est fait par le serveur (`/purchases/?search=` et
    // `/summaries/achetes/?search=`) : on n'applique aucun second filtre local
    // qui masquerait des résultats non encore chargés.
    final items = state.items.where(extraFilter).toList();

    if (items.isEmpty) {
      return _buildEmptyState(
          icon: emptyIcon, title: emptyTitle, subtitle: emptySubtitle);
    }

    // Un élément supplémentaire en fin de liste : footer indicateur visuel.
    // Le chargement de la page suivante est déclenché par le seuil de scroll
    // (maxScrollExtent - 200) — jamais dès que le footer devient visible,
    // ce qui provoquait une cascade de chargement de toutes les pages.
    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.all(16),
      itemCount: items.length + (state.hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == items.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: state.isLoadingMore
                  ? const SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : const Text(
                      'Charger plus…',
                      style: TextStyle(color: AppTheme.textLight, fontSize: 13),
                    ),
            ),
          );
        }
        return itemBuilder(items[index]);
      },
    );
  }

  Widget _buildPaymentHistoryCard(dynamic purchase) {
    final theme = Theme.of(context);

    final status = _getPropertySafely(purchase, 'status', 'pending');
    final amount = _getAmountSafely(purchase);
    final rawSummaryTitle = _getPropertySafely(purchase, 'summary_title', '');
    final serviceName = _getPropertySafely(purchase, 'service_name', '');
    final hourPackName = _getPropertySafely(purchase, 'hour_pack_name', '');
    final rawTitle = _getPropertySafely(purchase, 'title', '');
    final summaryTitle = hourPackName.isNotEmpty
        ? hourPackName
        : rawTitle.isNotEmpty
            ? rawTitle
            : rawSummaryTitle.isNotEmpty
                ? rawSummaryTitle
                : serviceName.isNotEmpty
                    ? 'Abonnement: $serviceName'
                    : 'Paiement';
    final createdAt = _getPropertySafely(purchase, 'created_at', '');
    final paymentMethod = _getPropertySafely(purchase, 'payment_method', '');
    final transactionId = _getPropertySafely(purchase, 'transaction_id', '');

    return Container(
      margin: const EdgeInsets.only(bottom: 12, left: 20, right: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _getStatusColor(status).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _getStatusText(status),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _getStatusColor(status),
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '${amount.toStringAsFixed(0)} CDF',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            summaryTitle,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.calendar_today_rounded,
                  size: 13,
                  color: theme.colorScheme.onSurface.withOpacity(0.7)),
              const SizedBox(width: 4),
              Text(
                'Payé le ${_formatDate(createdAt)}',
                style: TextStyle(
                    color: theme.colorScheme.onSurface.withOpacity(0.7),
                    fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.payment_rounded,
                  size: 13,
                  color: theme.colorScheme.onSurface.withOpacity(0.7)),
              const SizedBox(width: 4),
              Text(
                _getPaymentMethodText(paymentMethod),
                style: TextStyle(
                    color: theme.colorScheme.onSurface.withOpacity(0.7),
                    fontSize: 12),
              ),
              if (transactionId.isNotEmpty) ...[
                const SizedBox(width: 16),
                Icon(Icons.receipt_rounded,
                    size: 13,
                    color: theme.colorScheme.onSurface.withOpacity(0.7)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'ID: $transactionId',
                    style: TextStyle(
                        color: theme.colorScheme.onSurface.withOpacity(0.7),
                        fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // Méthodes utilitaires pour accès sécurisé aux propriétés
  String _getPropertySafely(dynamic obj, String key, String defaultValue) {
    try {
      if (obj == null) return defaultValue;
      if (obj is Map) {
        return Map<String, dynamic>.from(obj)[key]?.toString() ?? defaultValue;
      }
      // Si c'est un objet avec des propriétés
      final value = obj.runtimeType.toString().contains('Purchase')
          ? _getPurchaseProperty(obj, key)
          : null;
      return value?.toString() ?? defaultValue;
    } catch (e) {
      return defaultValue;
    }
  }

  double _getAmountSafely(dynamic obj) {
    try {
      if (obj == null) return 0.0;
      if (obj is Map) {
        final amount = Map<String, dynamic>.from(obj)['amount'];
        if (amount is double) return amount;
        if (amount is int) return amount.toDouble();
        if (amount is String) return double.tryParse(amount) ?? 0.0;
        return 0.0;
      }
      // Si c'est un objet Purchase
      if (obj.runtimeType.toString().contains('Purchase')) {
        return _getPurchaseProperty(obj, 'amount') as double? ?? 0.0;
      }
      return 0.0;
    } catch (e) {
      return 0.0;
    }
  }

  dynamic _getPurchaseProperty(dynamic purchase, String property) {
    try {
      switch (property) {
        case 'status':
          return purchase.status;
        case 'amount':
          return purchase.amount;
        case 'summary_title':
          return purchase.summaryTitle;
        case 'created_at':
          return purchase.createdAt;
        case 'payment_method':
          return purchase.paymentMethod;
        case 'transaction_id':
          return purchase.transactionId;
        default:
          return null;
      }
    } catch (e) {
      return null;
    }
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'completed':
        return Colors.green;
      case 'pending':
        return Colors.orange;
      case 'failed':
        return Colors.red;
      case 'refunded':
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  String _getStatusText(String status) {
    switch (status) {
      case 'completed':
        return 'PAYÉ';
      case 'pending':
        return 'EN ATTENTE';
      case 'failed':
        return 'ÉCHOUÉ';
      case 'refunded':
      case 'cancelled':
        return 'ANNULÉ';
      case 'expired':
        return 'EXPIRÉ';
      case 'verification_unavailable':
        return 'VÉRIFICATION';
      case 'success':
        return 'PAYÉ';
      default:
        return 'EN ATTENTE';
    }
  }

  String _getPaymentMethodText(String? method) {
    switch (method) {
      case 'mobile_money':
        return 'Mobile Money';
      case 'card':
        return 'Carte Bancaire';
      case 'points':
        return 'Points';
      default:
        return 'Autre';
    }
  }

  String _formatDate(String? dateString) {
    if (dateString == null) return 'Date inconnue';

    try {
      final date = DateTime.parse(dateString);
      return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
    } catch (e) {
      return 'Date invalide';
    }
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 36, color: AppTheme.primaryBlue),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: const TextStyle(color: AppTheme.textLight, fontSize: 14),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppTheme.error.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.error_outline_rounded,
                  size: 36, color: AppTheme.error),
            ),
            const SizedBox(height: 20),
            const Text('Erreur de chargement',
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary)),
            const SizedBox(height: 8),
            Text(error,
                style: const TextStyle(color: AppTheme.textLight, fontSize: 13),
                textAlign: TextAlign.center),
            const SizedBox(height: 20),
            ElevatedButton(
              // Les deux onglets rafraîchissent les deux listes : simple et sûr
              onPressed: () {
                ref.read(purchasedSummariesProvider.notifier).refresh();
                ref.read(purchaseHistoryProvider.notifier).refresh();
              },
              child: const Text('Réessayer'),
            ),
          ],
        ),
      ),
    );
  }
}
