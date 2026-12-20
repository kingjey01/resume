import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/services/pending_payment_store.dart';
import 'package:resume_plus_clean/features/purchases/screens/payment_status_screen.dart';

/// Portefeuille de crédits d'heures : solde, consommation, achats, bonus,
/// historique. Réutilisé dans Paramètres → Abonnements et dans l'onglet
/// Résumé (4e navigation) sans second système de portefeuille.
enum HourCreditsMode { wallet, packs }

class HourCreditsScreen extends StatefulWidget {
  final bool embedded;
  final HourCreditsMode mode;
  const HourCreditsScreen({
    super.key,
    this.embedded = false,
    this.mode = HourCreditsMode.packs,
  });

  @override
  State<HourCreditsScreen> createState() => _HourCreditsScreenState();
}

class _HourCreditsScreenState extends State<HourCreditsScreen> {
  final ApiService _api = ApiService();
  Map<String, dynamic>? _wallet;
  List<Map<String, dynamic>> _packs = [];
  bool _loading = true;
  String? _error;
  int? _busyPackId;
  Map<String, dynamic>? _pendingPayment;

  static const Map<String, String> _labels = {
    'purchase': 'Achat de forfait',
    'trial_signup': "Crédit d'essai à l'inscription",
    'referral_signup': "Bonus d'inscription parrainage",
    'referral_bonus': 'Bonus de parrainage',
    'reservation': 'Réservation',
    'consumption': 'Consommation',
    'release': 'Libération de réservation',
    'refund': 'Remboursement',
    'adjustment': 'Ajustement administratif',
  };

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
      final packs = widget.mode == HourCreditsMode.packs
          ? await _api.getHourPacks()
          : <Map<String, dynamic>>[];
      final pending = await PendingPaymentStore.load();
      if (!mounted) return;
      setState(() {
        _wallet = wallet;
        _packs = packs;
        _pendingPayment = pending;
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

  String _formatMinutes(dynamic secondes) {
    final total = ((secondes as num?)?.toDouble() ?? 0) / 60.0;
    final h = total ~/ 60;
    final m = (total - h * 60).round();
    if (h > 0) return m > 0 ? '$h h $m min' : '$h h';
    return '$m min';
  }

  Future<void> _acheter(Map<String, dynamic> pack) async {
    final phoneCtrl = TextEditingController();
    final choix = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) {
        var mode = 'mobile_money';
        return StatefulBuilder(builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text('Acheter ${pack['nom']}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Moyen de paiement',
                    style: TextStyle(fontSize: 12.5)),
                const SizedBox(height: 8),
                ChoiceChip(
                  label: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.phone_android_rounded, size: 18),
                      SizedBox(width: 6),
                      Text('Mobile Money'),
                    ],
                  ),
                  selected: mode == 'mobile_money',
                  onSelected: (_) =>
                      setDialogState(() => mode = 'mobile_money'),
                ),
                const SizedBox(height: 8),
                ChoiceChip(
                  label: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.credit_card_rounded, size: 18),
                      SizedBox(width: 6),
                      Text('Carte bancaire'),
                    ],
                  ),
                  selected: mode == 'card',
                  onSelected: (_) => setDialogState(() => mode = 'card'),
                ),
                const SizedBox(height: 12),
                if (mode == 'mobile_money')
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Numéro Mobile Money',
                      hintText: '0996816806',
                    ),
                  )
                else
                  const Text(
                    'Vous serez redirigé vers la page de paiement sécurisée '
                    'FlexPay pour saisir votre carte bancaire.',
                    style: TextStyle(fontSize: 12.5),
                  ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Annuler')),
              ElevatedButton(
                onPressed: () {
                  if (mode == 'mobile_money' && phoneCtrl.text.trim().isEmpty) {
                    return;
                  }
                  Navigator.pop(ctx, {
                    'method': mode,
                    'phone':
                        mode == 'mobile_money' ? phoneCtrl.text.trim() : '',
                  });
                },
                child: Text(mode == 'card' ? 'Payer par carte' : 'Payer'),
              ),
            ],
          );
        });
      },
    );
    if (choix == null) return;
    final methode = choix['method'] ?? 'mobile_money';
    final phone = choix['phone'] ?? '';
    final packId = pack['id'] as int;
    setState(() => _busyPackId = packId);
    try {
      final r =
          await _api.purchaseHourPack(packId, phone, paymentMethod: methode);
      if (!mounted) return;
      final ref = (r['transaction_id'] ?? '').toString();
      final statut = (r['status'] ?? '').toString();
      final paymentUrl = (r['payment_url'] ?? '').toString();
      if (methode == 'card') {
        if (paymentUrl.isNotEmpty) {
          try {
            final ouvert = await launchUrl(Uri.parse(paymentUrl),
                mode: LaunchMode.externalApplication);
            if (!ouvert && mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(
                      'Impossible d\'ouvrir la page de paiement carte : $paymentUrl')));
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content:
                      Text('Lien de paiement carte invalide : $paymentUrl')));
            }
          }
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Le paiement carte n\'a pas reçu de lien de paiement du fournisseur. Réessayez ou consultez le suivi.')));
        }
      }
      if (!mounted) return;
      await PendingPaymentStore.save({
        'reference': ref,
        'title': pack['nom']?.toString() ?? "Forfait d'heures",
        'amount': (r['amount'] ?? pack['price']).toString(),
        'currency': (r['currency'] ?? pack['currency'] ?? 'CDF').toString(),
        'operation_title': "Achat de forfait d'heures",
        'operation_type': 'hour_pack',
        'phone_number': phone,
      });
      await _ouvrirSuivi(
        ref: ref,
        title: pack['nom']?.toString() ?? "Forfait d'heures",
        amount: (r['amount'] ?? pack['price']).toString(),
        currency: (r['currency'] ?? pack['currency'] ?? 'CDF').toString(),
        phone: phone,
      );
      if (statut == 'pending' && r['provider_unavailable'] == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Le fournisseur répond lentement : le paiement reste en cours de vérification.')));
      }
      await _charger();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(ApiService.getErrorMessage(e)),
            backgroundColor: AppTheme.error));
      }
    } finally {
      if (mounted) setState(() => _busyPackId = null);
    }
  }

  Future<void> _ouvrirSuivi({
    required String ref,
    required String title,
    required String amount,
    required String currency,
    String phone = '',
  }) async {
    if (ref.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentStatusScreen(
          transactionRef: ref,
          summaryTitle: title,
          amount: amount,
          currency: currency,
          operationTitle: "Achat de forfait d'heures",
          operationType: 'hour_pack',
          phoneNumber: phone,
          successMessage: 'Forfait crédité !',
          successSubtitle:
              'Vos crédits d\'heures ont été ajoutés à votre portefeuille.',
          onPaymentConfirmed: _charger,
        ),
      ),
    );
    if (mounted) await _charger();
  }

  Widget _buildPendingBanner() {
    final p = _pendingPayment;
    if (p == null) return const SizedBox.shrink();
    final ref = (p['reference'] ?? '').toString();
    if (ref.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: AppTheme.primaryBlue.withOpacity(0.06),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        leading: const Icon(Icons.pending_actions_rounded,
            color: AppTheme.primaryBlue),
        title: Text('Paiement en cours : ${p['title'] ?? ''}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text('Réf. $ref — suivez son statut'),
        trailing: ElevatedButton(
          onPressed: () => _ouvrirSuivi(
            ref: ref,
            title: (p['title'] ?? "Forfait d'heures").toString(),
            amount: (p['amount'] ?? '').toString(),
            currency: (p['currency'] ?? 'CDF').toString(),
            phone: (p['phone_number'] ?? '').toString(),
          ),
          child: const Text('Suivre'),
        ),
      ),
    );
  }

  Widget _sectionTitle(String titre) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(titre,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      );

  Widget _buildContent() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(_error!)),
          TextButton(onPressed: _charger, child: const Text('Réessayer')),
        ]),
      );
    }
    final wallet = _wallet ?? const {};
    final tx = (wallet['transactions'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final consommations =
        tx.where((t) => t['operation'] == 'consumption').toList();
    final secondesConsommees = consommations.fold<int>(0,
        (acc, t) => acc + ((t['metadata']?['seconds'] as num?)?.toInt() ?? 0));
    final achats = tx.where((t) => t['operation'] == 'purchase').toList();
    final secondesAchetees = achats.fold<int>(
        0, (acc, t) => acc + (((t['seconds'] as num?) ?? 0).toInt()));

    final walletMode = widget.mode == HourCreditsMode.wallet;
    return RefreshIndicator(
      onRefresh: _charger,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
        children: [
          _buildPendingBanner(),
          // A. Solde disponible
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      Icon(Icons.account_balance_wallet_rounded,
                          color: AppTheme.primaryBlue, size: 20),
                      SizedBox(width: 8),
                      Text('Solde disponible',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(_formatMinutes(wallet['solde_secondes']),
                      style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryBlue)),
                  const SizedBox(height: 8),
                  Text(
                      "Essai : ${_formatMinutes(wallet['essai_secondes'])} • Bonus : ${_formatMinutes(wallet['bonus_secondes'])} • Acheté : ${_formatMinutes(wallet['achete_secondes'])}"),
                  const SizedBox(height: 6),
                  const Text(
                      "1 h d'enregistrement = 1 h débitée une seule fois (transcription + résumé). Fichier limité à 3 h maximum.",
                      style:
                          TextStyle(fontSize: 11.5, color: AppTheme.textLight)),
                ],
              ),
            ),
          ),
          // B. Consommation
          _sectionTitle('Consommation'),
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ListTile(
              leading: const Icon(Icons.timelapse_rounded,
                  color: AppTheme.primaryBlue),
              title:
                  Text('${_formatMinutes(secondesConsommees * 60)} utilisées'),
              subtitle: Text(
                  '${consommations.length} session${consommations.length > 1 ? 's' : ''} traitée${consommations.length > 1 ? 's' : ''}'),
            ),
          ),
          // D. Bonus et crédits d'essai
          _sectionTitle("Bonus et crédits d'essai"),
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Column(
              children: [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.card_giftcard_rounded,
                      color: AppTheme.primaryBlue),
                  title: const Text("Minutes d'essai à l'inscription"),
                  trailing: Text(_formatMinutes(wallet['essai_secondes']),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                const Divider(height: 1),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.people_alt_rounded,
                      color: AppTheme.primaryBlue),
                  title: const Text('Heures reçues par parrainage'),
                  trailing: Text(_formatMinutes(wallet['bonus_secondes']),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          if (!walletMode) ...[
            // C. Forfaits à acheter (données Django Admin)
            _sectionTitle("Forfaits d'heures disponibles"),
            if (_packs.isEmpty)
              const Card(
                margin: EdgeInsets.only(bottom: 6),
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text("Aucun forfait disponible pour le moment."),
                ),
              )
            else
              for (final p in _packs)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  elevation: 1,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(p['nom']?.toString() ?? '',
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700)),
                            ),
                            if (p['is_promo'] == true)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppTheme.success.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Text('Promo',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.success,
                                        fontWeight: FontWeight.w700)),
                              ),
                          ],
                        ),
                        if ((p['description'] ?? '').toString().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(p['description'].toString(),
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary)),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${p['minutes']} min — ${p['price']} ${p['currency']}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primaryBlue),
                              ),
                            ),
                            ElevatedButton.icon(
                              onPressed:
                                  _busyPackId == (p['id'] as num?)?.toInt()
                                      ? null
                                      : () => _acheter(p),
                              icon: _busyPackId == (p['id'] as num?)?.toInt()
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.shopping_cart_outlined,
                                      size: 18),
                              label: const Text('Acheter'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            // Achats de forfaits (résumé)
            _sectionTitle('Mes achats de forfaits'),
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                leading: const Icon(Icons.shopping_bag_rounded,
                    color: AppTheme.primaryBlue),
                title: Text(
                    '${achats.length} forfait${achats.length > 1 ? 's' : ''} acheté${achats.length > 1 ? 's' : ''}'),
                subtitle: Text('${_formatMinutes(secondesAchetees)} achetées'),
              ),
            ),
            // E. Historique des mouvements
            _sectionTitle('Historique des mouvements'),
            if (tx.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Aucun mouvement de crédits pour le moment.'),
              )
            else
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                child: Column(
                  children: [
                    for (var i = 0; i < tx.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        dense: true,
                        leading: Icon(
                          ((tx[i]['seconds'] as num?) ?? 0) >= 0
                              ? Icons.add_circle_outline_rounded
                              : Icons.remove_circle_outline_rounded,
                          color: ((tx[i]['seconds'] as num?) ?? 0) >= 0
                              ? AppTheme.success
                              : AppTheme.error,
                        ),
                        title: Text(_labels[tx[i]['operation']] ??
                            (tx[i]['operation'] ?? '').toString()),
                        subtitle: Text(
                            '${tx[i]['status']} • solde après : ${_formatMinutes(tx[i]['balance_after'])}'),
                        trailing: Text(
                          '${((tx[i]['seconds'] as num?) ?? 0) >= 0 ? '+' : '-'}${_formatMinutes(((tx[i]['seconds'] as num?) ?? 0).abs())}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: ((tx[i]['seconds'] as num?) ?? 0) >= 0
                                ? AppTheme.success
                                : AppTheme.error,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return _buildContent();
    }
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(widget.mode == HourCreditsMode.wallet
            ? "Crédits d'heures"
            : "Forfaits d'heures"),
        backgroundColor: AppTheme.primaryBlue,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
              onPressed: _loading ? null : _charger,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _buildContent(),
    );
  }
}
