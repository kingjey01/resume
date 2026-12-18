import 'package:resume_plus_clean/models/user.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;

/// Cloisonnement local par identifiant utilisateur permanent (User.id).
class AccountScope {
  static String? _currentOwnerId;
  static String? get currentOwnerId => _currentOwnerId;

  static Future<void> bind(User? user) async {
    final owner = user?.id.toString();
    _currentOwnerId = owner;
    ApiService.invalidateAllSessionCaches();
    try {
      await local.setOwnerId(owner);
    } catch (_) {
      // Plateforme sans plugin SQLite (tests/desktop) : le propriétaire en
      // mémoire reste fixé pour les services qui en dépendent.
    }
  }

  static Future<void> clear() async {
    _currentOwnerId = null;
    ApiService.invalidateAllSessionCaches();
    try {
      await local.setOwnerId(null);
    } catch (_) {}
  }
}
