import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/utils/unique_append.dart';

void main() {
  test('fusionne les pages sans répéter les éléments déjà affichés', () {
    final page1 = [
      {'id': 1, 'titre': 'A'},
      {'id': 2, 'titre': 'B'},
    ];
    final page2 = [
      {'id': 2, 'titre': 'B'},
      {'id': 3, 'titre': 'C'},
    ];

    final result = appendUnique(page1, page2, (item) => item['id']);

    expect(result.map((e) => e['id']), [1, 2, 3]);
  });

  test('une page entièrement déjà connue ne change pas la liste', () {
    final page1 = [1, 2, 3];
    final result = appendUnique(page1, [3, 2, 1], (item) => item);

    expect(identical(result, page1), isTrue);
    expect(result, [1, 2, 3]);
  });
}
