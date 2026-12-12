import 'dart:convert';

import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_content_service.dart';

/// Migration assistée : exporte le contenu personnel existant, le chiffre
/// localement, pousse le blob et confirme. Aucune suppression n'est effectuée.
class E2eeMigrationService {
  E2eeMigrationService({ApiService? api, E2eeContentService? contents})
      : _api = api ?? ApiService(),
        _contents = contents ?? E2eeContentService();

  final ApiService _api;
  final E2eeContentService _contents;

  Future<Map<String, dynamic>> rapport() => _api.e2eeMigrationReport();

  Future<Map<String, int>> migrerTout({
    void Function(int traites, int total)? progression,
  }) async {
    final rapport = await _api.e2eeMigrationReport();
    final items = (rapport['items'] as List?) ?? [];
    final aMigrer = items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) => e['status'] != 'verified')
        .toList();

    var migres = 0;
    for (var debut = 0; debut < aMigrer.length; debut += 50) {
      final lot = aMigrer.sublist(debut, (debut + 50).clamp(0, aMigrer.length));
      final demandes = lot
          .map((e) => {
                'kind': e['kind'],
                'source_id': e['source_id'],
              })
          .toList();

      final exports = await _api.e2eeMigrationExport(demandes);
      final confirmations = <Map<String, dynamic>>[];
      for (final brut in exports) {
        final exporte = Map<String, dynamic>.from(brut as Map);
        if (exporte['status'] != 'exported' || exporte['payload'] == null) {
          if (exporte['status'] == 'already_verified') migres++;
          continue;
        }
        final contenu = jsonEncode(exporte['payload'] as Map<String, dynamic>);
        final contentId = await _contents.sauvegarder(
          kind: exporte['kind'] as String,
          plaintext: contenu,
        );
        confirmations.add({
          'kind': exporte['kind'],
          'source_id': exporte['source_id'],
          'content_id': contentId,
        });
      }

      if (confirmations.isNotEmpty) {
        final resultats = await _api.e2eeMigrationConfirm(confirmations);
        migres += resultats
            .whereType<Map>()
            .where((r) => r['status'] == 'verified')
            .length;
      }
      progression?.call(migres, aMigrer.length);
    }

    return {'migres': migres, 'total': aMigrer.length};
  }
}
