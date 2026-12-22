import 'dart:convert';

import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/token_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cache local du profil, strictement isolé par identifiant utilisateur.
/// Le cache n'est jamais une source d'identité : il n'est utilisé qu'après
/// validation du jeton et toujours revalidé auprès du backend (ETag/304).
class ProfileCacheEntry {
  final Map<String, dynamic> data;
  final String? etag;
  final DateTime cachedAt;
  const ProfileCacheEntry(this.data, this.etag, this.cachedAt);
}

class ProfileCacheStore {
  ProfileCacheStore._();

  static String _cle(String ownerId) => 'profile_cache_v2_u_$ownerId';

  static Future<void> save(String ownerId, Map<String, dynamic> data,
      {String? etag}) async {
    if (ownerId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cle(ownerId),
        jsonEncode({
          'data': data,
          'etag': etag,
          'cached_at': DateTime.now().toUtc().toIso8601String(),
        }),
      );
    } catch (_) {}
  }

  static Future<ProfileCacheEntry?> load(String ownerId) async {
    if (ownerId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final brut = prefs.getString(_cle(ownerId));
      if (brut == null || brut.isEmpty) return null;
      final decoded = jsonDecode(brut);
      if (decoded is! Map || decoded['data'] is! Map) return null;
      return ProfileCacheEntry(
        Map<String, dynamic>.from(decoded['data'] as Map),
        decoded['etag']?.toString(),
        DateTime.tryParse(decoded['cached_at']?.toString() ?? '') ??
            DateTime.now().toUtc(),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> remove(String ownerId) async {
    if (ownerId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cle(ownerId));
    } catch (_) {}
  }

  /// Propriétaire authentifié déduit du jeton JWT (jamais d'un cache).
  static Future<String?> ownerFromToken(String? token) async =>
      ownerIdFromJwt(token);

  /// Cache du compte actif (pour affichage immédiat pendant le chargement).
  static Future<ProfileCacheEntry?> loadActive() async {
    final owner = AccountScope.currentOwnerId;
    if (owner == null || owner.isEmpty) return null;
    return load(owner);
  }
}
