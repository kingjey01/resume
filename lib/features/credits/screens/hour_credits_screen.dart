import 'package:flutter/material.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';

/// Portefeuille de crédits d'heures : solde, forfaits admin, achat, historique.
class HourCreditsScreen extends StatefulWidget {
  const HourCreditsScreen({super.key});

  @override
  State<HourCreditsScreen> createState() => _HourCreditsScreenState();
}

class _HourCreditsScreenState extends State<HourCreditsScreen> {
  final ApiService _api = ApiService();
  Map<String, dynamic>? _wallet;
  List<Map<String, dynamic>> _packs = [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final wallet = await _api.getHourWallet();
      final packs = await _api.getHourPacks();
      if (!mounted) return;
      setState(() {
        _wallet = wallet;
        _packs = packs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiService.getErrorMessage(e);
        _loading = false;
      });
    }
  }

  String _minutes(dynamic secondes) {
    final s = (secondes as num?)?.toDouble() ?? 0;
    final m = s / 60.0;
    if (m == m.roundToDouble()) return '${m.round()} min';
    return '${m.toStringAsFixed(1)} min';
  }

  Future<void> _acheter(Map<String, dynamic> pack) async {
    final phoneCtrl = TextEditingController();
    final phone = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Acheter ${pack['nom']}'),
        content: TextField(
          controller: phoneCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Numéro Mobile Money',
            hintText: '0996816806',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, phoneCtrl.text.trim()),
            child: const Text('Payer'),
          ),
        ],
      ),
    );
    if (phone == null || phone.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await _api.purchaseHourPack(pack['id'] as int, phone);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Paiement en attente de confirmation (réf. ${r['transaction_id']}). Le solde sera crédité après confirmation.'),
      ));
      await _charger();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(ApiService.getErrorMessage(e)),
            backgroundColor: AppTheme.error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wallet = _wallet;
    final tx = (wallet?['transactions'] as List? ?? const []);
    return Scaffold(
      appBar: AppBar(
        title: const Text("Crédits d'heures"),
        backgroundColor: AppTheme.primaryBlue,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
              onPressed: _loading ? null : _charger,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!),
                  TextButton(
                      onPressed: _charger, child: const Text('Réessayer')),
                ]))
              : RefreshIndicator(
                  onRefresh: _charger,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Solde disponible',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              Text(_minutes(wallet?['solde_secondes']),
                                  style: const TextStyle(
                                      fontSize: 28,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryBlue)),
                              const SizedBox(height: 8),
                              Text(
                                  "Essai : ${_minutes(wallet?['essai_secondes'])} • Bonus : ${_minutes(wallet?['bonus_secondes'])} • Acheté : ${_minutes(wallet?['achete_secondes'])}"),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text('Forfaits proposés',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      for (final p in _packs)
                        Card(
                          child: ListTile(
                            title: Text(p['nom']?.toString() ?? ''),
                            subtitle: Text(
                                '${p['description'] ?? ''}\n${p['minutes']} min — ${p['price']} ${p['currency']}${p['is_promo'] == true ? ' (promo)' : ''}'),
                            isThreeLine: true,
                            trailing: ElevatedButton(
                              onPressed: _busy ? null : () => _acheter(p),
                              child: const Text('Acheter'),
                            ),
                          ),
                        ),
                      const SizedBox(height: 16),
                      const Text('Historique',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                      if (tx.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Aucun mouvement de crédits.'),
                        )
                      else
                        for (final t in tx.whereType<Map>())
                          ListTile(
                            dense: true,
                            title: Text((t['operation'] ?? '').toString()),
                            subtitle: Text(
                                '${t['minutes']} min • solde ${_minutes(t['balance_after'])} • ${t['status']}'),
                            trailing: Text(
                                '${(t['seconds'] as num? ?? 0) >= 0 ? '+' : '-'}${_minutes((t['seconds'] as num?)?.abs())}'),
                          ),
                    ],
                  ),
                ),
    );
  }
}
