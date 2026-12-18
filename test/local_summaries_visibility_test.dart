import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/features/summaries/providers/summary_feed_provider.dart';
import 'package:resume_plus_clean/models/summary.dart';
import 'package:resume_plus_clean/services/personal_content_store.dart';
import 'package:resume_plus_clean/services/personal_course_service.dart';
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

  test('résumé local retrouvé par course_id serveur ou par nom de cours', () {
    final payload = {
      'id': 12,
      'titre': 'Cours de Mathématiques',
      'texte_resume': 'cont',
      'course': 42,
      'course_name': 'Mathématiques',
      'author_user': 101,
      'scope': 'personal',
    };
    expect(PersonalContentStore.resumeCorrespondAuCours(payload, 42, null),
        isTrue);
    expect(PersonalContentStore.resumeCorrespondAuCours(payload, 99, null),
        isFalse);
    expect(
        PersonalContentStore.resumeCorrespondAuCours(
            payload, -3, 'Mathématiques'),
        isTrue);
    expect(
        PersonalContentStore.resumeCorrespondAuCours(payload, -3, 'Physique'),
        isFalse);
  });

  test('cours filtrés strictement par owner_id (doublons entre comptes)', () {
    final rows = [
      {'client_id': 'a1', 'nom': 'Mathématiques', 'owner_id': '101'},
      {'client_id': 'b1', 'nom': 'Mathématiques', 'owner_id': '202'},
      {'client_id': 'x', 'nom': 'Ancien', 'owner_id': null},
    ];
    final a = PersonalCourseService.filtrerCoursDuCompte(rows, '101');
    expect(a.map((r) => r['client_id']), ['a1']);
    final b = PersonalCourseService.filtrerCoursDuCompte(rows, '202');
    expect(b.map((r) => r['client_id']), ['b1']);
    expect(PersonalCourseService.filtrerCoursDuCompte(rows, null), isEmpty);
  });
}
