/// Tâche 76 — timeline de traitement audio, dérivée des statuts réels Django.
///
/// Le backend ne fournit pas un pourcentage pour la transcription ni pour la
/// génération du résumé : on affiche donc des étapes et leur état, sans
/// progression fictive.
enum AudioTrackingStepState { done, current, pending, failed }

class AudioTrackingStep {
  final String label;
  final AudioTrackingStepState state;
  final String? detail;

  const AudioTrackingStep(this.label, this.state, {this.detail});
}

class AudioTrackingTimeline {
  AudioTrackingTimeline._();

  /// Étapes réelles du workflow Django, dans l'ordre où elles se produisent.
  ///
  /// La validation et la publication restent UNE opération backend
  /// (`Summary.is_validated`) : la ligne « validé — en attente de publication »
  /// décrit le passage de relais, immédiatement suivi de la publication. Aucun
  /// état artificiel n'est inventé : quand `is_validated` est vrai, les deux
  /// dernières étapes sont terminées.
  static const List<String> labels = [
    'Audio reçu par le serveur — En attente de transcription',
    'Transcription en cours',
    'Transcription terminée',
    'Résumé en attente de génération',
    'Résumé généré',
    'Résumé en attente de validation du CP',
    'Résumé validé par le CP — En attente de publication',
    'Résumé publié — Disponible aux étudiants',
  ];

  /// Construit la timeline à partir d'une session renvoyée par
  /// `/courses/sessions/audio/queue/`.
  static List<AudioTrackingStep> fromSession(Map<String, dynamic> session) {
    final status = (session['processing_status'] ?? 'pending').toString();
    final transcription =
        (session['transcription_status'] as String?)?.toString();
    final hasSummary =
        session['has_ai_summary'] == true || session['ai_summary_id'] != null;
    final validated = session['ai_summary_is_validated'];
    final error = session['error_message']?.toString();

    var currentIndex = 0; // Audio reçu, en attente de transcription.
    var failedIndex = -1;
    var completedThrough = -1; // Aucune étape terminée tant que rien n'a avancé.

    switch (status) {
      case 'processing':
        completedThrough = 0;
        currentIndex = 1;
        break;
      case 'transcribed':
        completedThrough = 2;
        currentIndex = 3;
        break;
      case 'summarized':
        completedThrough = 4;
        if (validated == true) {
          completedThrough = labels.length - 1;
          currentIndex = labels.length - 1;
        } else {
          currentIndex = 5;
        }
        break;
      case 'failed':
        final transcriptionFailed =
            transcription == 'failed' || transcription != 'completed';
        failedIndex = transcriptionFailed ? 1 : 3;
        completedThrough = failedIndex - 1;
        currentIndex = failedIndex;
        break;
      case 'pending':
      default:
        completedThrough = -1;
        currentIndex = 0;
        break;
    }

    // Un résumé généré est une preuve plus forte que le seul statut.
    if (hasSummary && status != 'failed') {
      completedThrough = completedThrough < 4 ? 4 : completedThrough;
      if (currentIndex < 4) currentIndex = 4;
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
      } else if (i == 1 && transcription != null) {
        detail = 'Transcription : $transcription';
      } else if (i == 4 && session['ai_summary_created_at'] != null) {
        detail = session['ai_summary_created_at'].toString();
      } else if (i == 5 && validated == false) {
        detail = 'Le résumé attend la validation du Chargé de Promotion.';
      } else if (i == 6 && validated == true) {
        detail = 'La validation du CP publie immédiatement le résumé.';
      } else if (i == 7 && validated == true) {
        detail = 'Le résumé est visible par les étudiants.';
      }

      steps.add(AudioTrackingStep(labels[i], state, detail: detail));
    }
    return steps;
  }

  /// Vrai si le traitement serveur est encore susceptible d'évoluer.
  static bool isActive(Map<String, dynamic> session) {
    final status = (session['processing_status'] ?? 'pending').toString();
    if (status == 'pending' ||
        status == 'processing' ||
        status == 'transcribed') {
      return true;
    }
    if (status == 'summarized' && session['ai_summary_is_validated'] == false) {
      return true; // En attente de validation.
    }
    return false;
  }
}
