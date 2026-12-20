import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/theme/app_theme.dart';
import 'package:resume_plus_clean/providers/purchase_badge_provider.dart';
import 'package:resume_plus_clean/services/pending_payment_store.dart';

/// Écran de suivi du statut de paiement après initiation FlexPay.
/// Affiche un état d'attente, puis succès ou échec selon le callback.
class PaymentStatusScreen extends ConsumerStatefulWidget {
  final String transactionRef;
  final String summaryTitle;
  final String amount;
  final String currency;

  /// Callback optionnel appelé quand le paiement est confirmé (ex: créer abonnement)
  final Future<void> Function()? onPaymentConfirmed;
  final String successMessage;
  final String successSubtitle;

  /// Tâche 70 : achat/abonnement offert à un autre étudiant. Le payeur suit
  /// la transaction, mais l'attribution et le badge concernent le bénéficiaire.
  final bool isGift;
  final String? beneficiaryName;
  final String? operationTitle;
  final String? operationType;
  final String? phoneNumber;

  const PaymentStatusScreen({
    super.key,
    required this.transactionRef,
    required this.summaryTitle,
    required this.amount,
    this.currency = 'CDF',
    this.onPaymentConfirmed,
    this.successMessage = 'Paiement réussi !',
    this.successSubtitle =
        'Votre résumé est maintenant disponible\ndans « Mes Achats ».',
    this.isGift = false,
    this.beneficiaryName,
    this.operationTitle,
    this.operationType,
    this.phoneNumber,
  });

  @override
  ConsumerState<PaymentStatusScreen> createState() =>
      _PaymentStatusScreenState();
}

enum _PaymentState { waiting, success, failed, timeout }

class _PaymentStatusScreenState extends ConsumerState<PaymentStatusScreen>
    with SingleTickerProviderStateMixin {
  final ApiService _apiService = ApiService();
  Timer? _pollingTimer;
  Timer? _slowPollingTimer;
  _PaymentState _state = _PaymentState.waiting;
  int _elapsedSeconds = 0;
  late AnimationController _pulseController;

  /// Tâche 78 : état de vérification renvoyé par le serveur.
  /// `verifying` = réconciliation FlexPay en cours ; `review` = vérification
  /// manuelle requise. Le front ne déclenche jamais lui-même FlexPay.
  String _serverVerification = 'verifying';
  String _serverNote = '';

  static const int _pollIntervalSec = 5;
  static const int _timeoutSec = 120; // 2 minutes d'attente rapide
  static const int _slowPollIntervalSec = 30; // puis suivi lent, sans blocage

  String? _dernierEtatAffiche;
  bool _erreurReseau = false;

  @override
  void initState() {
    super.initState();
    _sauvegarderPaiementEnCours();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _startPolling();
  }

  void _sauvegarderPaiementEnCours() {
    if (widget.transactionRef.isEmpty) return;
    PendingPaymentStore.save({
      'reference': widget.transactionRef,
      'title': widget.summaryTitle,
      'amount': widget.amount,
      'currency': widget.currency,
      'operation_title': widget.operationTitle,
      'operation_type': widget.operationType,
      'phone_number': widget.phoneNumber,
      'is_gift': widget.isGift,
      'beneficiary_name': widget.beneficiaryName,
    });
    debugPrint(
        'FLUTTER_PAYMENT_REFERENCE_RECEIVED ref=${widget.transactionRef} '
        'title=${widget.summaryTitle} amount=${widget.amount} ${widget.currency}');
    debugPrint('FLUTTER_PAYMENT_STARTED ref=${widget.transactionRef}');
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    _slowPollingTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  void _startPolling() {
    // Premier check immédiat après 3s (laisser le temps au push)
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) _checkStatus();
    });

    _pollingTimer = Timer.periodic(
      const Duration(seconds: _pollIntervalSec),
      (_) {
        _elapsedSeconds += _pollIntervalSec;
        if (_elapsedSeconds >= _timeoutSec) {
          _pollingTimer?.cancel();
          if (mounted && _state == _PaymentState.waiting) {
            setState(() => _state = _PaymentState.timeout);
            _startSlowPolling();
          }
          return;
        }
        if (mounted && _state == _PaymentState.waiting) {
          _checkStatus();
        }
      },
    );
  }

  /// Après le délai d'attente rapide, on continue à lire l'état du serveur
  /// à intervalle lent : le paiement peut encore être confirmé par la
  /// réconciliation FlexPay. L'utilisateur n'est jamais invité à repayer.
  void _startSlowPolling() {
    _slowPollingTimer?.cancel();
    _slowPollingTimer = Timer.periodic(
      const Duration(seconds: _slowPollIntervalSec),
      (_) {
        if (mounted && _state == _PaymentState.timeout) {
          _checkStatus();
        }
      },
    );
  }

  Future<void> _checkStatus() async {
    final ref = widget.transactionRef;
    debugPrint('FLUTTER_PAYMENT_STATUS_CHECK ref=$ref');
    try {
      final result = await _apiService.checkPurchaseStatus(ref);
      if (!mounted) return;
      final status = result['status']?.toString().toLowerCase() ?? '';
      final paymentState =
          (result['payment_state'] ?? status).toString().toLowerCase();
      final verification =
          result['verification_state']?.toString() ?? 'verifying';
      final note = result['reconciliation_note']?.toString() ?? '';
      final message = result['message']?.toString() ?? '';
      final solde = result['wallet_balance_minutes'];
      debugPrint('FLUTTER_PAYMENT_STATUS_RESPONSE ref=$ref status=$status '
          'payment_state=$paymentState verification=$verification '
          'wallet_minutes=$solde message=$message');
      if (_erreurReseau) {
        if (mounted) setState(() => _erreurReseau = false);
      }
      if (verification != _serverVerification || note != _serverNote) {
        setState(() {
          _serverVerification = verification;
          _serverNote = note;
        });
      }

      if (paymentState == 'success' || status == 'completed') {
        _pollingTimer?.cancel();
        _slowPollingTimer?.cancel();
        await PendingPaymentStore.clear();
        debugPrint(
            'FLUTTER_PAYMENT_SUCCESS ref=$ref status=$status solde=$solde');
        // Afficher le succès IMMÉDIATEMENT ; le rafraîchissement du
        // portefeuille/abonnement suit sans bloquer l'interface.
        if (mounted) {
          setState(() => _state = _PaymentState.success);
          _dernierEtatAffiche = 'success';
          debugPrint('FLUTTER_PAYMENT_UI_UPDATED ref=$ref etat=success');
        }
        if (!widget.isGift && widget.onPaymentConfirmed != null) {
          debugPrint('FLUTTER_WALLET_REFRESH ref=$ref debut');
          try {
            await widget.onPaymentConfirmed!();
            debugPrint('FLUTTER_WALLET_REFRESH ref=$ref termine');
          } catch (_) {}
        }
        if (!mounted) return;
        if (!widget.isGift) {
          this.ref.read(purchaseBadgeCountProvider.notifier).incrementBadge();
        }
      } else if (paymentState == 'failed' ||
          paymentState == 'cancelled' ||
          status == 'failed' ||
          status == 'refunded') {
        _pollingTimer?.cancel();
        _slowPollingTimer?.cancel();
        await PendingPaymentStore.clear();
        debugPrint('FLUTTER_PAYMENT_FAILURE ref=$ref status=$status '
            'payment_state=$paymentState');
        if (mounted) {
          setState(() => _state = _PaymentState.failed);
          _dernierEtatAffiche = 'failed';
          debugPrint('FLUTTER_PAYMENT_UI_UPDATED ref=$ref etat=failed');
        }
      } else if (paymentState == 'verification_unavailable' ||
          verification == 'review') {
        _pollingTimer?.cancel();
        _slowPollingTimer?.cancel();
        if (mounted && _state != _PaymentState.timeout) {
          setState(() => _state = _PaymentState.timeout);
        }
        debugPrint(
            'FLUTTER_PAYMENT_PENDING ref=$ref etat=verification_unavailable');
      } else {
        if (_dernierEtatAffiche != 'pending') {
          debugPrint('FLUTTER_PAYMENT_PENDING ref=$ref status=$status '
              'verification=$verification');
        }
      }
    } catch (e) {
      // Erreur réseau temporaire : ne jamais transformer en échec définitif.
      debugPrint('FLUTTER_PAYMENT_STATUS_RESPONSE ref=$ref erreur_reseau=$e');
      if (mounted && !_erreurReseau) setState(() => _erreurReseau = true);
    }
  }

  Future<void> _actualiserMaintenant() async {
    debugPrint(
        'FLUTTER_PAYMENT_STATUS_CHECK ref=${widget.transactionRef} manuel=true');
    await _checkStatus();
    if (!mounted) return;
    if (_state == _PaymentState.timeout) {
      _pollingTimer?.cancel();
      _pollingTimer = null;
      _slowPollingTimer?.cancel();
      _slowPollingTimer = null;
      setState(() {
        _state = _PaymentState.waiting;
        _elapsedSeconds = 0;
      });
      _startPolling();
    }
  }

  void _goHome() {
    // Si succès, pop avec true (utile pour le screen abonnement qui attend un résultat)
    // Si le screen a été pushReplacement (achat résumé), pop(true) revient à la route précédente
    if (_state == _PaymentState.success) {
      Navigator.of(context).pop(true);
    } else {
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _state != _PaymentState.waiting,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Column(
              children: [
                const Spacer(flex: 2),
                _buildStateWidget(),
                const SizedBox(height: 32),
                _buildInfoCard(),
                const Spacer(flex: 3),
                _buildBottomActions(),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStateWidget() {
    switch (_state) {
      case _PaymentState.waiting:
        return _buildWaitingState();
      case _PaymentState.success:
        return _buildSuccessState();
      case _PaymentState.failed:
        return _buildFailedState();
      case _PaymentState.timeout:
        return _buildTimeoutState();
    }
  }

  // ─── WAITING ────────────────────────────────────────────

  Widget _buildWaitingState() {
    return Column(
      children: [
        AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final scale = 1.0 + (_pulseController.value * 0.08);
            return Transform.scale(scale: scale, child: child);
          },
          child: Container(
            width: 110,
            height: 110,
            decoration: BoxDecoration(
              color: AppTheme.primaryBlue.withOpacity(0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.phone_android_rounded,
                size: 52, color: AppTheme.primaryBlue),
          ),
        ),
        const SizedBox(height: 28),
        Text(
          widget.operationTitle ?? 'Validation en cours…',
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurface,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          'Veuillez confirmer le paiement\nsur votre téléphone mobile.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                height: 1.5,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: 180,
          child: LinearProgressIndicator(
            backgroundColor: AppTheme.primaryBlue.withOpacity(0.15),
            valueColor: const AlwaysStoppedAnimation(AppTheme.primaryBlue),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
        if (_erreurReseau) ...[
          const SizedBox(height: 12),
          Text(
            'Vérification momentanément impossible (réseau). '
            'Le paiement n\'est pas en échec : nouvelle tentative automatique.',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: Colors.orange.shade800, height: 1.4),
            textAlign: TextAlign.center,
          ),
        ],
        if (_serverVerification == 'review') ...[
          const SizedBox(height: 16),
          Text(
            'Une vérification supplémentaire est en cours. '
            'Notre équipe a été notifiée : ne payez pas à nouveau.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.orange.shade800,
                  height: 1.4,
                ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  // ─── SUCCESS ────────────────────────────────────────────

  Widget _buildSuccessState() {
    return Column(
      children: [
        Container(
          width: 110,
          height: 110,
          decoration: BoxDecoration(
            color: AppTheme.success.withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.check_circle_rounded,
              size: 60, color: AppTheme.success),
        ),
        const SizedBox(height: 28),
        Text(
          widget.isGift ? 'Paiement réussi !' : widget.successMessage,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppTheme.success,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          widget.isGift
              ? '${widget.beneficiaryName ?? 'Le bénéficiaire'} a reçu '
                  '« ${widget.summaryTitle} ».\n'
                  'Vous êtes enregistré comme payeur.'
              : widget.successSubtitle,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                height: 1.5,
              ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ─── FAILED ─────────────────────────────────────────────

  Widget _buildFailedState() {
    return Column(
      children: [
        Container(
          width: 110,
          height: 110,
          decoration: BoxDecoration(
            color: AppTheme.error.withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child:
              const Icon(Icons.cancel_rounded, size: 60, color: AppTheme.error),
        ),
        const SizedBox(height: 28),
        Text(
          'Paiement échoué',
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppTheme.error,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          'Le paiement n\'a pas abouti.\nVeuillez réessayer ou utiliser\nun autre moyen de paiement.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                height: 1.5,
              ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ─── TIMEOUT ────────────────────────────────────────────

  Widget _buildTimeoutState() {
    return Column(
      children: [
        Container(
          width: 110,
          height: 110,
          decoration: BoxDecoration(
            color: Colors.orange.withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.hourglass_bottom_rounded,
              size: 52, color: Colors.orange),
        ),
        const SizedBox(height: 28),
        Text(
          'En attente de confirmation',
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: Colors.orange.shade700,
              ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          _serverVerification == 'review'
              ? 'Le paiement a été débité mais nécessite une vérification '
                  'supplémentaire. Notre équipe a été notifiée : '
                  'ne payez pas une deuxième fois.'
              : 'Le paiement est toujours en cours de traitement.\n'
                  'La vérification se poursuit automatiquement, même si vous '
                  'quittez cet écran. Ne payez pas une deuxième fois.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                height: 1.5,
              ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ─── INFO CARD ──────────────────────────────────────────

  Widget _buildInfoCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppTheme.softShadow,
      ),
      child: Column(
        children: [
          if (widget.operationTitle != null) ...[
            _infoRow('Opération', widget.operationTitle!),
            const Divider(height: 20),
          ],
          _infoRow(widget.operationType == 'hour_pack' ? 'Forfait' : 'Résumé',
              widget.summaryTitle),
          const Divider(height: 20),
          _infoRow('Montant', '${widget.amount} ${widget.currency}'),
          if (widget.phoneNumber != null && widget.phoneNumber!.isNotEmpty) ...[
            const Divider(height: 20),
            _infoRow('Téléphone', widget.phoneNumber!),
          ],
          const Divider(height: 20),
          _infoRow('Réf. transaction', widget.transactionRef),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
              ),
        ),
        const Spacer(),
        Flexible(
          child: Text(
            value,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  // ─── BOTTOM ACTIONS ─────────────────────────────────────

  Widget _buildBottomActions() {
    switch (_state) {
      case _PaymentState.waiting:
        return TextButton(
          onPressed: () {
            _pollingTimer?.cancel();
            setState(() => _state = _PaymentState.timeout);
          },
          child: Text(
            'Fermer sans attendre',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
              fontSize: 14,
            ),
          ),
        );

      case _PaymentState.success:
        return SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton.icon(
            onPressed: _goHome,
            icon: const Icon(Icons.home_rounded),
            label: const Text('Retour à l\'accueil',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.success,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
        );

      case _PaymentState.failed:
        return Column(
          children: [
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: () => Navigator.of(context).pop(), // retour au form
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Réessayer',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _goHome,
              child: const Text('Retour à l\'accueil'),
            ),
          ],
        );

      case _PaymentState.timeout:
        return Column(
          children: [
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _actualiserMaintenant,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Actualiser le statut',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _goHome,
              child: const Text('Retour à l\'accueil'),
            ),
          ],
        );
    }
  }
}
