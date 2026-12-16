/// Timeline de traitement audio personnel, dérivée des statuts réels Django.
///
/// Parcours personnel uniquement : la génération du résumé est l'étape finale.
/// Aucune validation ou publication CP n'intervient après.
enum AudioTrackingStepState { done, current, pending, failed }

class AudioTrackingStep {
  final String label;
  final AudioTrackingStepState state;
  final String? detail;

  const AudioTrackingStep(this.label, this.state, {this.detail});
}

class AudioTrackingTimeline {
  AudioTrackingTimeline._();

  /// Les six étapes autorisées du parcours personnel, dans l'ordre.
  static const List<String> labels = [
    'Audio reçu par le serveur',
    'En attente de transcription',
    'Transcription en cours',
    'Transcription terminée',
    'Résumé en attente de génération',
    'Résumé généré',
  ];

  static List<AudioTrackingStep> fromSession(Map<String, dynamic> session) {
    final status = (session['processing_status'] ?? 'pending').toString();
    final transcription =
        (session['transcription_status'] as String?)?.toString();
    final hasSummary =
        session['has_ai_summary'] == true || session['ai_summary_id'] != null;
    final error = session['error_message']?.toString();

    var currentIndex = 1; // Audio reçu, en attente de transcription.
    var failedIndex = -1;
    var completedThrough =
        0; // Audio reçu est acquis dès que la session existe.

    switch (status) {
      case 'processing':
        completedThrough = 1;
        currentIndex = 2;
        break;
      case 'transcribed':
        completedThrough = 3;
        currentIndex = 4;
        break;
      case 'summarized':
        // Résumé généré = étape finale du parcours personnel.
        completedThrough = 5;
        currentIndex = 5;
        break;
      case 'failed':
        final transcriptionFailed =
            transcription == null || transcription != 'completed';
        failedIndex = transcriptionFailed ? 2 : 4;
        completedThrough = failedIndex - 1;
        currentIndex = failedIndex;
        break;
      case 'pending':
      default:
        // Statuts historiques éventuels (validation/publication CP) : le
        // résumé existe déjà, donc l'étape finale est atteinte.
        if (hasSummary) {
          completedThrough = 5;
          currentIndex = 5;
        } else {
          completedThrough = 0;
          currentIndex = 1;
        }
        break;
    }

    if (hasSummary && status != 'failed') {
      completedThrough = 5;
      currentIndex = 5;
    }

    final steps = <AudioTrackingStep>[];
    for (var i = 0; i < labels.length; i++) {
      AudioTrackingStepState state;
      if (failedIndex == i) {
        state = AudioTrackingStepState.failed;
      } else if (i <= completedThrough) {
        state = AudioTrackingStepState.done;
      } else if (i == currentIndex) {
        state = AudioTrackingStepState.current;
      } else {
        state = AudioTrackingStepState.pending;
      }

      String? detail;
      if (state == AudioTrackingStepState.failed) {
        detail = error;
      } else if (i == 2 && transcription != null) {
        detail = 'Transcription : $transcription';
      } else if (i == 5 && session['ai_summary_created_at'] != null) {
        detail = session['ai_summary_created_at'].toString();
      }
      steps.add(AudioTrackingStep(labels[i], state, detail: detail));
    }
    return steps;
  }

  /// Vrai si le traitement serveur est encore susceptible d'évoluer.
  static bool isActive(Map<String, dynamic> session) {
    final status = (session['processing_status'] ?? 'pending').toString();
    return status == 'pending' ||
        status == 'processing' ||
        status == 'transcribed';
  }
}
