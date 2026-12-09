import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/features/upload/models/audio_tracking_timeline.dart';

AudioTrackingStepState stateAt(List<AudioTrackingStep> steps, int index) =>
    steps[index].state;

void main() {
  test('la timeline expose exactement les 8 étapes réelles, sans professeur',
      () {
    expect(AudioTrackingTimeline.labels, const [
      'Audio reçu par le serveur — En attente de transcription',
      'Transcription en cours',
      'Transcription terminée',
      'Résumé en attente de génération',
      'Résumé généré',
      'Résumé en attente de validation du CP',
      'Résumé validé par le CP — En attente de publication',
      'Résumé publié — Disponible aux étudiants',
    ]);
    expect(AudioTrackingTimeline.labels.length, 8);
    expect(
      AudioTrackingTimeline.labels.join(' ').toLowerCase(),
      isNot(contains('professeur')),
    );
  });

  test('pending : audio reçu, attente de transcription', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'pending',
    });
    expect(steps.length, 8);
    expect(stateAt(steps, 0), AudioTrackingStepState.current);
    expect(stateAt(steps, 1), AudioTrackingStepState.pending);
  });

  test('processing : transcription en cours', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'processing',
    });
    expect(stateAt(steps, 0), AudioTrackingStepState.done);
    expect(stateAt(steps, 1), AudioTrackingStepState.current);
  });

  test('transcribed : transcription terminée, résumé en attente', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'transcribed',
      'transcription_status': 'completed',
    });
    expect(stateAt(steps, 2), AudioTrackingStepState.done);
    expect(stateAt(steps, 3), AudioTrackingStepState.current);
  });

  test('summarized non validé : attente de validation du CP', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'summarized',
      'has_ai_summary': true,
      'ai_summary_id': 12,
      'ai_summary_is_validated': false,
    });
    expect(stateAt(steps, 4), AudioTrackingStepState.done);
    expect(stateAt(steps, 5), AudioTrackingStepState.current);
    expect(stateAt(steps, 6), AudioTrackingStepState.pending);
    expect(stateAt(steps, 7), AudioTrackingStepState.pending);
    expect(steps[5].detail, contains('Chargé de Promotion'));
  });

  test('summarized validé : validation et publication terminées', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'summarized',
      'has_ai_summary': true,
      'ai_summary_id': 12,
      'ai_summary_is_validated': true,
    });
    expect(
      steps.every((step) => step.state == AudioTrackingStepState.done),
      isTrue,
    );
    expect(steps[6].detail, contains('publie immédiatement'));
    expect(steps[7].detail, contains('visible par les étudiants'));
  });

  test('failed de transcription : étape transcription en échec', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'failed',
      'transcription_status': 'failed',
      'error_message': 'Soniox indisponible',
    });
    expect(stateAt(steps, 1), AudioTrackingStepState.failed);
    expect(steps[1].detail, 'Soniox indisponible');
  });

  test('failed de résumé : étape résumé en échec', () {
    final steps = AudioTrackingTimeline.fromSession({
      'processing_status': 'failed',
      'transcription_status': 'completed',
      'error_message': 'Génération IA échouée',
    });
    expect(stateAt(steps, 2), AudioTrackingStepState.done);
    expect(stateAt(steps, 3), AudioTrackingStepState.failed);
  });

  test('isActive : vrai pendant le traitement, faux après publication', () {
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
      isTrue,
    );
    expect(
      AudioTrackingTimeline.isActive({
        'processing_status': 'summarized',
        'ai_summary_is_validated': true,
      }),
      isFalse,
    );
    expect(
      AudioTrackingTimeline.isActive({'processing_status': 'failed'}),
      isFalse,
    );
  });
}
