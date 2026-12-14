/// Correction d'un QCM entièrement hors ligne, à partir de l'export local
/// (questions + `correct_answer`). Aucune dépendance réseau/DB.
Map<String, dynamic> evaluerQcmLocal({
  required Map<String, dynamic> payload,
  required Map<String, String> answers,
  required int exerciseId,
  int timeSpentSeconds = 0,
}) {
  final questions = (payload['questions'] as List?) ?? const [];
  if (questions.isEmpty) {
    throw StateError('Questions locales indisponibles.');
  }
  final results = <Map<String, dynamic>>[];
  var correct = 0;
  for (var i = 0; i < questions.length; i++) {
    final q = Map<String, dynamic>.from(questions[i] as Map);
    final reponse = answers[i.toString()] ?? '';
    final bonne = (q['correct_answer'] ?? '').toString();
    final ok = reponse.isNotEmpty && reponse == bonne;
    if (ok) correct++;
    results.add({
      'question_index': q['index'] ?? i,
      'question_text': q['question_text'] ?? '',
      'user_answer': reponse,
      'correct_answer': bonne,
      'is_correct': ok,
      'explanation': q['explanation'] ?? '',
      'options': q['options'] ?? {},
      'code_language': q['code_language'],
      'code_block': q['code_block'],
    });
  }
  final total = questions.length;
  final exercise = (payload['exercise'] as Map?) ?? const {};
  final now = DateTime.now();
  return {
    'id': now.millisecondsSinceEpoch,
    'attempt_id': now.millisecondsSinceEpoch,
    'exercise_id': exerciseId,
    'summary_id': exercise['summary_id'],
    'summary_title': exercise['summary_title'] ?? '',
    'difficulty': exercise['difficulty'] ?? 'medium',
    'difficulty_label': exercise['difficulty_label'] ?? 'Moyen',
    'score': total == 0 ? 0.0 : (correct / total) * 100,
    'correct_answers': correct,
    'total_questions': total,
    'time_spent_seconds': timeSpentSeconds,
    'started_at': now.toIso8601String(),
    'completed_at': now.toIso8601String(),
    'message': 'Tentative corrigée hors ligne.',
    'results': results,
    'local': true,
  };
}
