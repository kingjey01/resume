import 'dart:async';

/// Paramètres partagés par toutes les recherches textuelles de l'application.
const Duration kSearchDebounce = Duration(milliseconds: 400);
const int kSearchMinCharacters = 3;

/// Debounce centralisé pour les champs de recherche.
///
/// - annule le timer précédent à chaque frappe ;
/// - n'émet une recherche qu'après 400 ms sans nouvelle saisie ;
/// - n'émet jamais de recherche pour moins de 3 caractères utiles ;
/// - ramène l'écran à l'état initial quand le texte est vide ou trop court ;
/// - ne réémet pas la même requête deux fois.
///
/// Le callback [onSearch] reçoit une chaîne déjà `trim()`.
class SearchDebouncer {
  SearchDebouncer({
    required this.onSearch,
    this.delay = kSearchDebounce,
  });

  final void Function(String query) onSearch;
  final Duration delay;

  Timer? _timer;
  String _lastQuery = '';

  String get lastQuery => _lastQuery;

  /// À appeler depuis `onChanged` du champ de recherche.
  void update(String rawText) {
    _timer?.cancel();
    final query = rawText.trim();

    if (query.length < kSearchMinCharacters) {
      // Texte vide ou trop court : retour à l'état initial, sans requête pour
      // ces caractères. Si une recherche précédente était active, l'écran est
      // ramené à sa liste initiale.
      _emit('');
      return;
    }

    _timer = Timer(delay, () => _emit(query));
  }

  /// Vide le champ / réinitialise la recherche sans attendre.
  void clear() {
    _timer?.cancel();
    _emit('');
  }

  void _emit(String query) {
    if (query == _lastQuery) return;
    _lastQuery = query;
    onSearch(query);
  }

  void dispose() {
    _timer?.cancel();
  }
}
