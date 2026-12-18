import 'package:resume_plus_clean/services/api_service.dart';

/// Construit l'URL affichable de la photo de profil :
/// - force HTTPS (évite le blocage mixed-content des PWA servies en HTTPS) ;
/// - accepte une URL relative `/media/...` et la préfixe avec le domaine API.
String? resolveProfilePictureUrl(dynamic raw) {
  if (raw == null) return null;
  var s = raw.toString().trim();
  if (s.isEmpty) return null;
  if (s.startsWith('http://')) {
    s = 'https://${s.substring('http://'.length)}';
  }
  if (s.startsWith('https://')) return s;
  final base = ApiService.baseUrl.replaceAll('/api', '');
  return '$base${s.startsWith('/') ? '' : '/'}$s';
}
