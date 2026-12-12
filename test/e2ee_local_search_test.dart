import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/utils/text_normalize.dart';

void main() {
  test('normalisation accents, casse et espaces', () {
    expect(normaliserRecherche('  ÉCONOMIE   Générale '), 'economie generale');
    expect(normaliserRecherche('Droit civil'), normaliserRecherche('DROIT   CIVIL'));
    expect(normaliserRecherche('Résumé'), 'resume');
    expect(normaliserRecherche('Çà et Là'), 'ca et la');
  });

  test('une requête sans accent retrouve un texte accentué', () {
    final index = normaliserRecherche('Cours de mathématiques appliquées');
    expect(index.contains(normaliserRecherche('mathematiques')), isTrue);
    expect(index.contains(normaliserRecherche('  MATHÉMATIQUES ')), isTrue);
    expect(index.contains(normaliserRecherche('physique')), isFalse);
  });
}
