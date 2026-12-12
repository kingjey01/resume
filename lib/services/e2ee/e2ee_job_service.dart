import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:resume_plus_clean/exceptions/api_exception.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_content_service.dart';
import 'package:resume_plus_clean/services/e2ee/e2ee_core.dart';

/// Étape 4 : génération IA personnelle via un canal éphémère X25519.
///
/// La clé privée ne quitte jamais l'appareil ; le serveur chiffre le résultat
/// pour la clé publique, le client le déchiffre puis le rechiffre en E2EE.
class E2eeJobService {
  E2eeJobService({
    ApiService? api,
    E2eeContentService? contents,
  })  : _api = api ?? ApiService(),
        _contents = contents ?? E2eeContentService();

  final ApiService _api;
  final E2eeContentService _contents;

  Future<Map<String, dynamic>> genererResumePersonnel(int sessionId) async {
    final algorithme = X25519();
    final paire = await algorithme.newKeyPair();
    final publique = await paire.extractPublicKey();

    final lancement = await _api.processAudioSession(
      sessionId,
      ephemeralPublicKey: base64Encode(publique.bytes),
    );
    final jobId = lancement['e2ee_job_id']?.toString();
    if (jobId == null || jobId.isEmpty) {
      throw ApiException(
        'Le serveur n’a pas créé de job E2EE pour cette génération.',
        type: ApiExceptionType.server,
      );
    }

    final resultat = await _attendreResultat(jobId);
    final clair = await decryptEphemeralJob(resultat, paire, jobId);
    final payload = jsonDecode(utf8.decode(clair)) as Map<String, dynamic>;

    final transcription = payload['transcription']?.toString() ?? '';
    final resume = payload['summary_text']?.toString() ?? '';
    if (transcription.isNotEmpty) {
      await _contents.sauvegarder(
        kind: 'transcription',
        plaintext: transcription,
      );
    }
    if (resume.isNotEmpty) {
      await _contents.sauvegarder(kind: 'summary', plaintext: resume);
    }
    return payload;
  }

  Future<Map<String, dynamic>> _attendreResultat(String jobId) async {
    for (var tentative = 0; tentative < 100; tentative++) {
      final reponse = await _api.getEphemeralJob(jobId);
      final statut = reponse['status']?.toString();
      final http = reponse['_http_status'] as int?;
      if (statut == 'completed' || http == 200) {
        return reponse;
      }
      if (statut == 'failed' || http == 400) {
        throw ApiException(
          reponse['error']?.toString() ?? 'Génération échouée',
          type: ApiExceptionType.server,
        );
      }
      if (statut == 'expired' || http == 410) {
        throw ApiException('Résultat expiré avant récupération',
            type: ApiExceptionType.server);
      }
      await Future.delayed(const Duration(seconds: 3));
    }
    throw ApiException('Délai de génération dépassé',
        type: ApiExceptionType.server);
  }
}
