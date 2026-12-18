import 'dart:convert';

/// Extrait l'identifiant utilisateur (claim `user_id`) d'un JWT sans vérifier
/// la signature (la validité est vérifiée par le serveur). Retourne null si
/// le jeton est illisible. Sert uniquement à garantir que la session locale
/// correspond bien au jeton courant (isolation des comptes).
String? ownerIdFromJwt(String? token) {
  if (token == null || token.isEmpty) return null;
  final parties = token.split('.');
  if (parties.length < 2) return null;
  try {
    var payload = parties[1].replaceAll('-', '+').replaceAll('_', '/');
    while (payload.length % 4 != 0) {
      payload += '=';
    }
    final data = jsonDecode(utf8.decode(base64.decode(payload)));
    if (data is Map && data['user_id'] != null) {
      return data['user_id'].toString();
    }
  } catch (_) {}
  return null;
}
