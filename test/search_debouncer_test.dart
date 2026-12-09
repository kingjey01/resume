import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/utils/search_debouncer.dart';

void main() {
  test('moins de 3 caractères : aucune recherche, état initial', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update(' a ');
      debounce.update('ab');
      async.elapse(const Duration(seconds: 1));

      expect(requetes, isEmpty);
      debounce.dispose();
    });
  });

  test('400 ms après la dernière frappe, une seule recherche trimée', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update('  abc');
      async.elapse(const Duration(milliseconds: 399));
      expect(requetes, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      expect(requetes, ['abc']);
      debounce.dispose();
    });
  });

  test('une frappe rapide annule le timer précédent', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update('abc');
      async.elapse(const Duration(milliseconds: 200));
      debounce.update('abcd');
      async.elapse(const Duration(milliseconds: 399));
      expect(requetes, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      expect(requetes, ['abcd']);
      debounce.dispose();
    });
  });

  test('la même requête n’est pas réémise', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update('abc');
      async.elapse(const Duration(milliseconds: 400));
      debounce.update(' abc ');
      async.elapse(const Duration(milliseconds: 400));

      expect(requetes, ['abc']);
      debounce.dispose();
    });
  });

  test('clear ramène immédiatement à l’état initial', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update('abc');
      async.elapse(const Duration(milliseconds: 400));
      debounce.clear();
      async.elapse(const Duration(seconds: 1));

      expect(requetes, ['abc', '']);
      debounce.dispose();
    });
  });

  test('supprimer sous 3 caractères réinitialise sans nouvelle requête', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update('abc');
      async.elapse(const Duration(milliseconds: 400));
      debounce.update('ab');
      async.elapse(const Duration(seconds: 1));

      expect(requetes, ['abc', '']);
      debounce.dispose();
    });
  });

  test('dispose annule le timer en attente', () {
    fakeAsync((async) {
      final requetes = <String>[];
      final debounce = SearchDebouncer(onSearch: requetes.add);

      debounce.update('abc');
      debounce.dispose();
      async.elapse(const Duration(seconds: 1));

      expect(requetes, isEmpty);
    });
  });
}
