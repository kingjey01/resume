/// Fusionne une page supplémentaire avec la liste déjà affichée sans jamais
/// répéter un même élément.
///
/// La pagination par offset peut renvoyer deux fois le même élément si une
/// ligne est insérée entre deux requêtes. Toutes les listes paginées de
/// l'application passent par cette fonction pour que la recherche et le
/// défilement n'affichent jamais de doublons.
List<T> appendUnique<T>(
  List<T> current,
  Iterable<T> incoming,
  Object? Function(T item) keyOf,
) {
  final seen = current.map(keyOf).toSet();
  final ajouts = <T>[];
  for (final item in incoming) {
    if (seen.add(keyOf(item))) ajouts.add(item);
  }
  return ajouts.isEmpty ? current : [...current, ...ajouts];
}
