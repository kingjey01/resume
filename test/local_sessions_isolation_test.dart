import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/local_audio_storage_stub.dart'
    as audio;
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    as local;

Map<String, dynamic> _session(int id, String transcription) => {
      'session_server_id': id,
      'course_server_id': 5,
      'course_name': 'Cours',
      'title': 'Résumé $id',
      'processing_status': 'summarized',
      'transcription_text': transcription,
      'transcription_id': 10 + id,
      'summary_id': 20 + id,
      'summary_payload': '{}',
      'audio_local_path': 'stub://101/$id',
      'audio_mime': 'audio/mp4',
      'audio_size': 3,
      'payload': '{}',
      'created_at': '2026-12-16T10:00:00Z',
      'updated_at': '2026-12-16T10:00:00Z',
      'deleted': 0,
    };

void main() {
  test('sessions archivées isolées par compte, relues et supprimables',
      () async {
    await local.setOwnerId('101');
    await local.upsertLocalSession(_session(1, 'transcription complète A'));
    final relu = await local.findLocalSession(1);
    expect(relu!['transcription_text'], 'transcription complète A');
    expect(relu['summary_id'], 21);

    await local.setOwnerId('202');
    expect(await local.listLocalSessions(), isEmpty);

    await local.setOwnerId('101');
    expect((await local.listLocalSessions()).length, 1);
    await local.deleteLocalSession(1);
    expect(await local.findLocalSession(1), isNull);
  });

  test('audio local vérifié en taille et supprimé', () async {
    final path = await audio.saveLocalAudio(
      ownerId: '101',
      sessionId: 1,
      bytes: Uint8List.fromList([1, 2, 3]),
      mimeType: 'audio/mp4',
    );
    expect(path, isNotNull);
    expect(await audio.verifyLocalAudio(path, expectedSize: 3), isTrue);
    expect(await audio.verifyLocalAudio(path, expectedSize: 4), isFalse);
    await audio.deleteLocalAudio(path);
    expect(await audio.verifyLocalAudio(path), isFalse);
  });
}
