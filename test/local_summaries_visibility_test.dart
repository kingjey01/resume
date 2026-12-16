import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/features/summaries/providers/summary_feed_provider.dart';
import 'package:resume_plus_clean/models/summary.dart';
import 'package:resume_plus_clean/utils/unique_append.dart';

Summary _resume(int id, String titre, {bool gratuit = false}) => Summary(
      id: id,
      title: titre,
      subject: 'Mathématiques',
      imageUrl: '',
      content: 'Contenu de $titre sur les dérivées',
      price: gratuit ? 0 : 500,
      isFree: gratuit,
      authorName: 'Moi',
      createdAt: DateTime(2026, 12, 16, 10, id),
      courseId: 7,
      scope: 'personal',
    );

void main() {
  final locaux = [
    _resume(1, 'Mathématiques chapitre 1'),
    _resume(2, 'Mathématiques chapitre 2', gratuit: true),
  ];

  test('onglet Résumé fusionne locaux et serveur sans doublon', () {
    final serveur = [
      _resume(1, 'Mathématiques chapitre 1'),
      _resume(3, 'Public')
    ];
    final fusion = appendUnique(locaux, serveur, (s) => s.id);
    expect(fusion.map((s) => s.id).toList(), [1, 2, 3]);
    expect(fusion.length, 3);
  });

  test('filtres onglets et recherche appliqués aux résumés locaux', () {
    expect(
        filtrerResumesLocaux(locaux, 'all', const SummaryFeedFilter()).length,
        2);
    expect(
        filtrerResumesLocaux(locaux, 'paid', const SummaryFeedFilter())
            .single
            .id,
        1);
    expect(
        filtrerResumesLocaux(locaux, 'free', const SummaryFeedFilter())
            .single
            .id,
        2);
    expect(
        filtrerResumesLocaux(
                locaux, 'all', const SummaryFeedFilter(search: 'chapitre 2'))
            .single
            .id,
        2);
    expect(
        filtrerResumesLocaux(
            locaux, 'all', const SummaryFeedFilter(search: 'introuvable')),
        isEmpty);
    // Tri décroissant par date.
    expect(
        filtrerResumesLocaux(locaux, 'all', const SummaryFeedFilter())
            .map((s) => s.id)
            .toList(),
        [2, 1]);
  });
}
