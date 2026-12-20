import 'dart:convert';

import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mémorise localement le dernier paiement en cours du compte actif pour
/// retrouver son suivi après fermeture/actualisation de l'application.
/// Le backend Django reste la source de vérité du statut.
class PendingPaymentStore {
  PendingPaymentStore._();

  static String? _cle() {
    final owner = AccountScope.currentOwnerId;
    if (owner == null || owner.isEmpty) return null;
    return 'pending_payment_u_$owner';
  }

  static Future<void> save(Map<String, dynamic> data) async {
    final cle = _cle();
    if (cle == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cle, jsonEncode(data));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> load() async {
    final cle = _cle();
    if (cle == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final brut = prefs.getString(cle);
      if (brut == null || brut.isEmpty) return null;
      final decoded = jsonDecode(brut);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    final cle = _cle();
    if (cle == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(cle);
    } catch (_) {}
  }
}
