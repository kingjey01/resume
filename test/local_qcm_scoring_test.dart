import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/local_qcm_scoring.dart';

void main() {
  test('corrige un QCM local et produit les résultats détaillés', () {
    final payload = {
      'exercise': {
        'id': 7,
        'summary_id': 3,
        'summary_title': 'Droit',
        'difficulty': 'medium',
        'difficulty_label': 'Moyen',
      },
      'questions': [
        {
          'index': 0,
          'question_text': 'Q1',
          'options': {'A': 'a', 'B': 'b'},
          'correct_answer': 'B',
          'explanation': 'car B',
        },
        {
          'index': 1,
          'question_text': 'Q2',
          'options': {'A': 'a', 'B': 'b'},
          'correct_answer': 'A',
          'explanation': '',
        },
      ],
    };
    final resultat = evaluerQcmLocal(
      payload: payload,
      answers: {'0': 'B', '1': 'B'},
      exerciseId: 7,
      timeSpentSeconds: 42,
    );
    expect(resultat['score'], 50.0);
    expect(resultat['correct_answers'], 1);
    expect(resultat['total_questions'], 2);
    expect(resultat['summary_id'], 3);
    expect((resultat['results'] as List).length, 2);
    expect((resultat['results'] as List)[1]['is_correct'], false);
  });

  test('refuse un export sans questions', () {
    expect(
      () => evaluerQcmLocal(
          payload: {'questions': []}, answers: {}, exerciseId: 1),
      throwsStateError,
    );
  });
}
