import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/features/upload/models/audio_upload_messages.dart';

/// Harmonisation 2026-11-14 — le texte doit être STRICTEMENT identique sur
/// Android, iOS et PWA. Ce test verrouille la formulation exacte.
void main() {
  test('message de téléversement unique et exact', () {
    expect(
      audioUploadWarningText,
      'Ne quittez pas l’application et gardez cette page ouverte pendant le '
      'téléversement pour éviter toute interruption de l’envoi.',
    );
  });

  test('aucune promesse de poursuite en arrière-plan', () {
    final texte = audioUploadWarningText.toLowerCase();
    expect(texte, isNot(contains('arrière-plan')));
    expect(texte, isNot(contains('reprend')));
    expect(texte, isNot(contains('continuer à utiliser')));
    expect(texte, isNot(contains('verrouiller')));
  });
}
