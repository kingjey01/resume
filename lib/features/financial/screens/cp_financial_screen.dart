import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Suivi financier privé du Chef de Promotion.
///
/// Toutes les valeurs sont calculées par le backend à partir des ventes
/// individuelles de résumés du CP connecté. Les abonnements sont exclus.
class CPFinancialScreen extends ConsumerStatefulWidget {
  const CPFinancialScreen({super.key});

  @override
  ConsumerState<CPFinancialScreen> createState() => _CPFinancialScreenState();
}

class _CPFinancialScreenState extends ConsumerState<CPFinancialScreen> {
  final ApiService _api = ApiService();
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);

  Map<String, dynamic>? _summary;
  List<dynamic> _sales = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  String? _error;
  int _page = 1;
  int _totalPages = 1;

  static const _monthsFr = [
    'janvier',
    'février',
    'mars',
    'avril',
    'mai',
    'juin',
    'juillet',
    'août',
    'septembre',
    'octobre',
    'novembre',
    'décembre',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  String get _monthKey =>
      '${_selectedMonth.year}-${_selectedMonth.month.toString().padLeft(2, '0')}';

  String get _monthLabel =>
      '${_monthsFr[_selectedMonth.month - 1]} ${_selectedMonth.year}';

  bool get _canGoNext {
    final now = DateTime.now();
    return _selectedMonth.year < now.year ||
        (_selectedMonth.year == now.year && _selectedMonth.month < now.month);
  }

  Future<void> _loadAll() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _page = 1;
      _sales = [];
    });
    try {
      final summary = await _api.getCpFinancialSummary(month: _monthKey);
      final sales = await _api.getCpFinancialSales(month: _monthKey, page: 1);
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _sales = (sales['results'] as List?) ?? [];
        _page = sales['page'] as int? ?? 1;
        _totalPages = sales['total_pages'] as int? ?? 1;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiService.getErrorMessage(e);
        _isLoading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || _page >= _totalPages) return;
    setState(() => _isLoadingMore = true);
    try {
      final next = await _api.getCpFinancialSales(
        month: _monthKey,
        page: _page + 1,
      );
      if (!mounted) return;
      setState(() {
        _sales = [..._sales, ...((next['results'] as List?) ?? [])];
        _page = next['page'] as int? ?? _page + 1;
        _totalPages = next['total_pages'] as int? ?? _totalPages;
        _isLoadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  void _changeMonth(int delta) {
    final target = DateTime(_selectedMonth.year, _selectedMonth.month + delta);
    final now = DateTime.now();
    if (target.isAfter(DateTime(now.year, now.month))) return;
    setState(() => _selectedMonth = target);
    _loadAll();
  }

  Future<void> _pickMonth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedMonth,
      firstDate: DateTime(2020, 1),
      lastDate: DateTime(now.year, now.month, now.day),
      helpText: 'Choisir un mois',
      cancelText: 'Annuler',
      confirmText: 'Choisir',
    );
    if (picked == null) return;
    setState(() => _selectedMonth = DateTime(picked.year, picked.month));
    _loadAll();
  }

  String _money(dynamic value) {
    final amount = double.tryParse(value?.toString() ?? '') ?? 0;
    return '${NumberFormat('#,##0.00', 'fr_FR').format(amount)} CDF';
  }

  String _date(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '—';
    return DateFormat('dd/MM/yyyy').format(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: RefreshIndicator(
        onRefresh: _loadAll,
        color: AppTheme.primaryBlue,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            _buildHeader(context, topPadding),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: _buildMonthSelector(theme),
            ),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 80),
                child: Center(
                  child: CircularProgressIndicator(color: AppTheme.primaryBlue),
                ),
              )
            else if (_error != null)
              _buildError(theme)
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: _buildKpiGrid(theme),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: _buildRevenueCard(theme),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: _buildCommissionCard(theme),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: _buildSecondaryStats(theme),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
                child: Row(
                  children: [
                    const Icon(Icons.receipt_long_rounded,
                        color: AppTheme.primaryBlue, size: 20),
                    const SizedBox(width: 8),
                    Text('Historique des ventes',
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              if (_sales.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
                  child: Text(
                    'Aucune vente de résumé sur cette période.',
                    style: TextStyle(color: AppTheme.textLight, fontSize: 13),
                  ),
                )
              else
                ..._sales.map((sale) => _buildSaleTile(theme, sale)),
              if (_page < _totalPages)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
                  child: OutlinedButton(
                    onPressed: _isLoadingMore ? null : _loadMore,
                    child: _isLoadingMore
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Charger plus'),
                  ),
                )
              else
                const SizedBox(height: 30),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, double topPadding) {
    return Container(
      padding: EdgeInsets.fromLTRB(12, topPadding + 12, 20, 22),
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
      child: Row(
        children: [
          const BackButton(color: Colors.white),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Suivi financier',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Résumés, ventes et commission CP',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMonthSelector(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => _changeMonth(-1),
            icon: const Icon(Icons.chevron_left_rounded),
            tooltip: 'Mois précédent',
          ),
          Expanded(
            child: InkWell(
              onTap: _pickMonth,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.calendar_month_rounded,
                        size: 18, color: AppTheme.primaryBlue),
                    const SizedBox(width: 8),
                    Text(
                      _monthLabel,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: _canGoNext ? () => _changeMonth(1) : null,
            icon: const Icon(Icons.chevron_right_rounded),
            tooltip: 'Mois suivant',
          ),
        ],
      ),
    );
  }

  Widget _buildKpiGrid(ThemeData theme) {
    final s = _summary ?? {};
    final production = (s['production'] as Map?) ?? {};
    final sales = (s['sales'] as Map?) ?? {};
    final unsold = (s['unsold'] as Map?) ?? {};
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _KpiCard(
              width: width,
              icon: Icons.description_rounded,
              color: AppTheme.primaryBlue,
              value: '${production['generated_count'] ?? 0}',
              label: 'Résumés générés',
            ),
            _KpiCard(
              width: width,
              icon: Icons.sell_rounded,
              color: AppTheme.success,
              value: '${sales['sold_summaries_count'] ?? 0}',
              label: 'Résumés vendus',
            ),
            _KpiCard(
              width: width,
              icon: Icons.inventory_2_rounded,
              color: const Color(0xFFB45309),
              value: '${unsold['count'] ?? 0}',
              label: 'Non vendus',
            ),
            _KpiCard(
              width: width,
              icon: Icons.trending_up_rounded,
              color: const Color(0xFF7C3AED),
              value: '${(s['commercialization_rate'] ?? 0).toString()} %',
              label: 'Taux de commercialisation',
            ),
          ],
        );
      },
    );
  }

  Widget _buildRevenueCard(ThemeData theme) {
    final s = _summary ?? {};
    final sales = (s['sales'] as Map?) ?? {};
    return _sectionCard(
      theme,
      icon: Icons.payments_rounded,
      title: 'Ventes de résumés',
      child: Column(
        children: [
          _moneyRow('Ventes éligibles', _money(sales['amount']), bold: true),
          const SizedBox(height: 8),
          _moneyRow(
            'Transactions',
            '${sales['transaction_count'] ?? 0}',
          ),
          const SizedBox(height: 4),
          Text(
            'Les abonnements sont exclus de ce calcul.',
            style: TextStyle(color: AppTheme.textLight, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildCommissionCard(ThemeData theme) {
    final s = _summary ?? {};
    final commission = (s['commission'] as Map?) ?? {};
    final rate = (commission['rate'] as num?)?.toStringAsFixed(0) ?? '30';
    final platformRate =
        (commission['platform_rate'] as num?)?.toStringAsFixed(0) ?? '60';
    final statusLabel = commission['status_label']?.toString() ?? 'Non payé';
    final status = commission['status']?.toString() ?? 'unpaid';
    final statusColor = status == 'paid'
        ? AppTheme.success
        : status == 'partial'
            ? const Color(0xFFB45309)
            : AppTheme.error;
    final payments = (commission['payments'] as List?) ?? const [];

    return _sectionCard(
      theme,
      icon: Icons.account_balance_wallet_rounded,
      title: 'Commission CP — $rate %',
      child: Column(
        children: [
          _moneyRow('Commission acquise', _money(commission['acquired']),
              bold: true, color: AppTheme.success),
          const SizedBox(height: 8),
          _moneyRow('Part plateforme — $platformRate %',
              _money(commission['platform_share'])),
          const Divider(height: 22),
          _moneyRow('Déjà payée', _money(commission['paid'])),
          const SizedBox(height: 8),
          _moneyRow('Reste à payer', _money(commission['remaining']),
              bold: true, color: AppTheme.primaryBlue),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Statut du paiement',
                  style: TextStyle(color: AppTheme.textLight, fontSize: 12.5),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                      color: statusColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (payments.isNotEmpty) ...[
            const Divider(height: 22),
            ...payments.map((raw) {
              final p = raw is Map ? raw : const {};
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_date(p['date'])} · ${p['reference'] ?? 'Paiement'}',
                        style: TextStyle(
                            color: AppTheme.textLight, fontSize: 11.5),
                      ),
                    ),
                    Text(_money(p['amount']),
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildSecondaryStats(ThemeData theme) {
    final s = _summary ?? {};
    final production = (s['production'] as Map?) ?? {};
    final comparison = (s['comparison'] as Map?) ?? {};
    final evolution = comparison['evolution_percent'];
    final topDays = (s['top_days'] as List?) ?? const [];
    final bestDay = topDays.isNotEmpty && topDays.first is Map
        ? topDays.first as Map
        : null;
    return _sectionCard(
      theme,
      icon: Icons.insights_rounded,
      title: 'Disponibilité et évolution',
      child: Column(
        children: [
          _moneyRow('Résumés publiés', '${production['published_total'] ?? 0}'),
          const SizedBox(height: 8),
          _moneyRow('Publiés sur la période',
              '${production['published_in_period'] ?? 0}'),
          const SizedBox(height: 8),
          _moneyRow(
            'Évolution des ventes',
            evolution == null ? '—' : '$evolution %',
          ),
          if (bestDay != null) ...[
            const SizedBox(height: 8),
            _moneyRow(
              'Meilleur jour',
              '${_date(bestDay['date'])} · ${_money(bestDay['total'])}',
            ),
          ],
          if (comparison['previous_amount'] != null) ...[
            const SizedBox(height: 6),
            Text(
              'Mois précédent : ${_money(comparison['previous_amount'])}',
              style: TextStyle(color: AppTheme.textLight, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionCard(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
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
              Icon(icon, size: 18, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              Text(title,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _moneyRow(String label, String value,
      {bool bold = false, Color? color}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: AppTheme.textLight,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            color: color ?? null,
          ),
        ),
      ],
    );
  }

  Widget _buildSaleTile(ThemeData theme, dynamic raw) {
    final sale = raw is Map ? raw : const {};
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  sale['summary_title']?.toString() ?? 'Résumé',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _money(sale['amount']),
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryBlue),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${_date(sale['date'])} · ${sale['promotion'] ?? sale['filiere'] ?? sale['course_name'] ?? ''}',
            style: TextStyle(color: AppTheme.textLight, fontSize: 11.5),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Commission CP : ${_money(sale['commission'])}',
                  style: TextStyle(
                      color: AppTheme.success,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.success.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  sale['status_label']?.toString() ?? 'Complété',
                  style: const TextStyle(
                      color: AppTheme.success,
                      fontSize: 10,
                      fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildError(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 70, 24, 40),
      child: Column(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppTheme.error, size: 42),
          const SizedBox(height: 12),
          Text(
            _error ?? 'Erreur de chargement.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTheme.textLight, fontSize: 13),
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _loadAll, child: const Text('Réessayer')),
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final double width;
  final IconData icon;
  final Color color;
  final String value;
  final String label;

  const _KpiCard({
    required this.width,
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 10),
          Text(
            value,
            style: TextStyle(
                fontSize: 21, fontWeight: FontWeight.w800, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
                fontSize: 11.5, color: AppTheme.textLight, height: 1.25),
          ),
        ],
      ),
    );
  }
}
