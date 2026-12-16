import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/features/upload/models/audio_tracking_timeline.dart';

AudioTrackingStepState stateAt(List<AudioTrackingStep> steps, int index) =>
    steps[index].state;

void main() {
  test('exactement les 6 étapes personnelles, sans validation CP', () {
    expect(AudioTrackingTimeline.labels, const [
      'Audio reçu par le serveur',
      'En attente de transcription',
      'Transcription en cours',
      'Transcription terminée',
      'Résumé en attente de génération',
      'Résumé généré',
    ]);
    expect(AudioTrackingTimeline.labels.length, 6);
    final texte = AudioTrackingTimeline.labels.join(' ').toLowerCase();
    expect(texte, isNot(contains('cp')));
    expect(texte, isNot(contains('validation')));
    expect(texte, isNot(contains('publication')));
    expect(texte, isNot(contains('publié')));
  });

  test('pending : audio reçu, attente de transcription', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'pending',
    });
    expect(steps.length, 6);
    expect(stateAt(steps, 0), AudioTrackingStepState.done);
    expect(stateAt(steps, 1), AudioTrackingStepState.current);
    expect(stateAt(steps, 2), AudioTrackingStepState.pending);
  });

  test('processing : transcription en cours', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'processing',
    });
    expect(stateAt(steps, 0), AudioTrackingStepState.done);
    expect(stateAt(steps, 1), AudioTrackingStepState.done);
    expect(stateAt(steps, 2), AudioTrackingStepState.current);
  });

  test('transcribed : transcription terminée, résumé en attente', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'transcribed',
      'transcription_status': 'completed',
    });
    expect(stateAt(steps, 3), AudioTrackingStepState.done);
    expect(stateAt(steps, 4), AudioTrackingStepState.current);
    expect(stateAt(steps, 5), AudioTrackingStepState.pending);
  });

  test('summarized : résumé généré = étape finale, historique CP ignoré', () {
    for (final valide in [false, true]) {
      final steps = AudioTrackingTimeline.fromSession({
        'processing_status': 'summarized',
        'has_ai_summary': true,
        'ai_summary_id': 12,
        'ai_summary_is_validated': valide,
      });
      expect(steps.length, 6);
      expect(
        steps.every((s) => s.state == AudioTrackingStepState.done),
        isTrue,
      );
      expect(steps.last.label, 'Résumé généré');
    }
  });

  test('statut historique inconnu avec résumé → Résumé généré terminé', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'published',
      'has_ai_summary': true,
      'ai_summary_id': 9,
    });
    expect(steps.last.state, AudioTrackingStepState.done);
  });

  test('failed de transcription : étape transcription en échec', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'failed',
      'transcription_status': 'failed',
      'error_message': 'Soniox indisponible',
    });
    expect(stateAt(steps, 2), AudioTrackingStepState.failed);
    expect(steps[2].detail, 'Soniox indisponible');
  });

  test('failed de résumé : étape génération en échec', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'failed',
      'transcription_status': 'completed',
      'error_message': 'Génération IA échouée',
    });
    expect(stateAt(steps, 3), AudioTrackingStepState.done);
    expect(stateAt(steps, 4), AudioTrackingStepState.failed);
  });

  test('isActive : vrai pendant le traitement, faux après résumé', () {
    expect(
      AudioTrackingTimeline.isActive({'processing_status': 'pending'}),
      isTrue,
    );
    expect(
      AudioTrackingTimeline.isActive({'processing_status': 'transcribed'}),
      isTrue,
    );
    expect(
      AudioTrackingTimeline.isActive({
        'processing_status': 'summarized',
        'ai_summary_is_validated': false,
      }),
      isFalse,
    );
    expect(
      AudioTrackingTimeline.isActive({'processing_status': 'failed'}),
      isFalse,
    );
  });
}
