import 'dart:convert';
import 'dart:typed_data';

import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_db/local_db_io.dart'
    if (dart.library.html) 'package:resume_plus_clean/services/local_db/local_db_web.dart'
    as local;
import 'package:resume_plus_clean/services/local_audio_storage_stub.dart'
    if (dart.library.io) 'package:resume_plus_clean/services/local_audio_storage_io.dart'
    if (dart.library.js_interop) 'package:resume_plus_clean/services/local_audio_storage_web.dart'
    as audio;
import 'package:resume_plus_clean/services/personal_content_store.dart';

/// Archivage local vérifié d'une session personnelle puis confirmation serveur.
///
/// Le serveur n'est purgé (`confirm-local`) qu'après :
/// 1) résumé + QCM écrits et relus dans SQLite,
/// 2) transcription complète écrite et relue,
/// 3) fichier audio écrit dans le stockage privé et vérifié (taille),
/// 4) métadonnées de session relues avec cohérence des identifiants.
/// Tout échec laisse le serveur intact pour récupération ultérieure.
class PersonalArchiveService {
  PersonalArchiveService._();
  static final PersonalArchiveService instance = PersonalArchiveService._();
  final ApiService _api = ApiService();
  final Set<int> _enCours = <int>{};

  Future<bool> archiveSession(int sessionId) async {
    if (_enCours.contains(sessionId)) return false;
    final owner = AccountScope.currentOwnerId;
    if (owner == null) return false;
    _enCours.add(sessionId);
    try {
      final pkg = await _api.getSessionLocalPackage(sessionId);
      final session = Map<String, dynamic>.from(pkg['session'] as Map);
      final summaryRaw = pkg['summary'];
      if (summaryRaw is! Map) return false;
      final summary = Map<String, dynamic>.from(summaryRaw);
      final summaryId = (summary['id'] as num?)?.toInt();
      if (summaryId == null) return false;
      if (AccountScope.currentOwnerId != owner) return false;

      // 1) Résumé vérifié dans SQLite (écriture + relecture réelle).
      final texteResume = (summary['texte_resume'] ?? '').toString();
      if (texteResume.trim().isEmpty) return false;
      if ((summary['titre'] ?? '').toString().trim().isEmpty) return false;
      if (!await PersonalContentStore.saveSummary(summary)) return false;
      final reluResume = await PersonalContentStore.findSummary(summaryId);
      if (reluResume == null) return false;
      if (reluResume.id != summaryId) return false;
      if (reluResume.content.trim().isEmpty) return false;
      if (reluResume.title != (summary['titre'] ?? '').toString()) return false;
      final sessionCourseId = (session['course_id'] as num?)?.toInt();
      if (sessionCourseId == null) return false;
      if ((session['course_name'] ?? '').toString().trim().isEmpty) {
        return false;
      }

      // 2) QCM personnalisés éventuels.
      for (final brut in (pkg['exercises'] as List? ?? const [])) {
        if (brut is Map) {
          await PersonalContentStore.saveExercise(
              Map<String, dynamic>.from(brut));
        }
      }

      // 3) Transcription complète.
      final transcriptionRaw = pkg['transcription'];
      String transcriptionText = '';
      int? transcriptionId;
      if (transcriptionRaw is Map) {
        transcriptionText =
            (transcriptionRaw['texte_transcription'] ?? '').toString();
        transcriptionId = (transcriptionRaw['id'] as num?)?.toInt();
      }
      // Un résumé personnel généré possède une transcription : ne pas purger
      // le serveur si elle manque (évite toute perte).
      if (transcriptionText.trim().isEmpty) return false;

      // 4) Audio dans le stockage privé (si le serveur en a encore un).
      String? audioPath;
      String audioMime = '';
      int audioSize = 0;
      final audioUrl = pkg['audio_url']?.toString() ?? '';
      if (audioUrl.isNotEmpty) {
        final bytes = await _api.telechargerFichier(audioUrl);
        if (bytes.isEmpty) return false;
        audioMime = 'audio/mp4';
        if (audioUrl.contains('.webm')) audioMime = 'audio/webm';
        if (audioUrl.contains('.mp3')) audioMime = 'audio/mpeg';
        if (audioUrl.contains('.wav')) audioMime = 'audio/wav';
        audioPath = await audio.saveLocalAudio(
          ownerId: owner,
          sessionId: sessionId,
          bytes: Uint8List.fromList(bytes),
          mimeType: audioMime,
        );
        if (audioPath == null) return false;
        audioSize = bytes.length;
        if (!await audio.verifyLocalAudio(audioPath, expectedSize: audioSize)) {
          return false;
        }
      }

      // 4 bis) Garantir le cours personnel local lié (indépendant du serveur
      // après suppression du cours temporaire) et rattaché au compte actif.
      try {
        final cid = sessionCourseId.toString();
        final pkgClientId = session['course_client_id']?.toString() ?? '';
        final existants = await local.listAllCoursesRaw();
        Map<String, dynamic> existant = <String, dynamic>{};
        if (pkgClientId.isNotEmpty) {
          existant = existants.firstWhere(
            (c) => c['client_id']?.toString() == pkgClientId,
            orElse: () => <String, dynamic>{},
          );
        }
        if (existant.isEmpty) {
          existant = existants.firstWhere(
            (c) => (c['server_id'] as num?)?.toInt() == sessionCourseId,
            orElse: () => <String, dynamic>{},
          );
        }
        if (existant.isEmpty) {
          existant = existants.firstWhere(
            (c) => c['client_id']?.toString() == 'legacy-$cid',
            orElse: () => <String, dynamic>{},
          );
        }
        final maintenantCours = DateTime.now().toUtc().toIso8601String();
        final clientIdFinal = existant['client_id']?.toString() ??
            (pkgClientId.isNotEmpty ? pkgClientId : 'legacy-$cid');
        await local.upsertCourse({
          ...existant,
          'client_id': clientIdFinal,
          'server_id': sessionCourseId,
          'nom': existant['nom']?.toString().isNotEmpty == true
              ? existant['nom']
              : (session['course_name']?.toString() ?? 'Cours personnel'),
          'description': existant['description']?.toString() ?? '',
          'scope': 'personal',
          'owner_id': owner,
          'updated_at': existant['updated_at']?.toString() ?? maintenantCours,
          'dirty': 0,
          'deleted': 0,
        });
        if (clientIdFinal != 'legacy-$cid' &&
            existants.any((c) => c['client_id']?.toString() == 'legacy-$cid')) {
          await local.deleteLocalCourse('legacy-$cid');
        }
      } catch (_) {}

      // 5) Métadonnées de session + statut final.
      final maintenant = DateTime.now().toUtc().toIso8601String();
      await local.upsertLocalSession({
        'session_server_id': sessionId,
        'course_server_id': (session['course_id'] as num?)?.toInt(),
        'course_name': session['course_name']?.toString() ?? '',
        'title': session['summary_title']?.toString() ?? '',
        'processing_status':
            session['processing_status']?.toString() ?? 'summarized',
        'transcription_text': transcriptionText,
        'transcription_id': transcriptionId,
        'summary_id': summaryId,
        'summary_payload': jsonEncode(summary),
        'audio_local_path': audioPath,
        'audio_mime': audioMime,
        'audio_size': audioSize,
        'payload': jsonEncode(pkg),
        'created_at': maintenant,
        'updated_at': maintenant,
        'deleted': 0,
      });

      // 6) Relecture complète avant confirmation.
      final relu = await local.findLocalSession(sessionId);
      if (relu == null) return false;
      if (relu['summary_id'] != summaryId) return false;
      if (relu['course_server_id'] != sessionCourseId) return false;
      if ((relu['transcription_text'] ?? '').toString() != transcriptionText) {
        return false;
      }
      try {
        final resumeRelu = jsonDecode(relu['summary_payload'] as String);
        if (resumeRelu is! Map ||
            (resumeRelu['id'] as num?)?.toInt() != summaryId ||
            (resumeRelu['texte_resume'] ?? '').toString().trim().isEmpty) {
          return false;
        }
        final pkgRelu = jsonDecode(relu['payload'] as String);
        if (pkgRelu is! Map ||
            (pkgRelu['session'] is! Map) ||
            (pkgRelu['session']['id'] as num?)?.toInt() != sessionId) {
          return false;
        }
      } catch (_) {
        return false;
      }
      if (audioPath != null &&
          !await audio.verifyLocalAudio(relu['audio_local_path']?.toString(),
              expectedSize: audioSize)) {
        return false;
      }

      // 7) Confirmation explicite au serveur (idempotente côté serveur),
      // uniquement si le compte actif n'a pas changé entre-temps.
      if (AccountScope.currentOwnerId != owner) return false;
      await _api.confirmLocalArchive(sessionId);
      return true;
    } catch (_) {
      return false;
    } finally {
      _enCours.remove(sessionId);
    }
  }

  Future<List<Map<String, dynamic>>> listQueueLocal() async {
    final rows = await local.listLocalSessions();
    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      out.add({
        'id': r['session_server_id'],
        'course_name': r['course_name'] ?? '',
        'summary_title': r['title'] ?? '',
        'date': r['created_at'],
        'submitted_at': r['created_at'],
        'processed_at': r['updated_at'],
        'audio_duration': 0,
        'audio_duration_formatted': '',
        'processing_status': r['processing_status'] ?? 'summarized',
        'has_ai_summary': true,
        'ai_summary_id': r['summary_id'],
        'is_validated': true,
        'error_message': '',
        '_localOnly': true,
        '_localAudioPath': r['audio_local_path'],
        '_transcription': r['transcription_text'],
      });
    }
    return out;
  }

  static Future<void> deleteLocalArchive(int sessionId) async {
    final row = await local.findLocalSession(sessionId);
    if (row != null) {
      await audio.deleteLocalAudio(row['audio_local_path']?.toString());
      final sid = (row['summary_id'] as num?)?.toInt();
      if (sid != null) await local.deletePersonalSummary(sid);
    }
    await local.deleteLocalSession(sessionId);
  }

  /// À appeler à l'ouverture de l'app ou de la file : récupère les sessions
  /// terminées non encore archivées localement.
  Future<void> archiverSessionsEnAttente(
      List<Map<String, dynamic>> sessions) async {
    for (final s in sessions) {
      final id = (s['id'] as num?)?.toInt();
      if (id == null) continue;
      if (s['processing_status'] != 'summarized') continue;
      if (s['has_ai_summary'] != true && s['ai_summary_id'] == null) continue;
      final locale = await local.findLocalSession(id);
      if (locale != null) continue;
      // Séquentiel pour limiter la charge réseau/stockage.
      await archiveSession(id);
    }
  }
}
