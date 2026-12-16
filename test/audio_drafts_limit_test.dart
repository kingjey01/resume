import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/models/user.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/audio_draft_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

User _user(int id) => User(
      id: id,
      username: 'u$id',
      email: '',
      groupe: 'ETUDIANT',
    );

AudioDraft _draft(String id) => AudioDraft(
      id: id,
      title: 'Titre $id',
      courseId: 1,
      courseName: 'Cours',
      duration: 10,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('limite de 5 calculée sur les brouillons actifs du compte seulement',
      () async {
    final service = AudioDraftService();
    await AccountScope.bind(_user(101));

    for (var i = 0; i < 5; i++) {
      expect(await service.addDraft(_draft('a-$i')), isTrue);
    }
    expect(await service.isFull(), isTrue);
    expect(await service.addDraft(_draft('a-6')), isFalse);

    // Tous supprimés dans l'interface : plus aucun ne doit être compté.
    for (var i = 0; i < 5; i++) {
      await service.deleteDraft('a-$i');
    }
    expect(await service.count(), 0);
    expect(await service.isFull(), isFalse);
    expect(await service.addDraft(_draft('a-nouveau')), isTrue);

    // Créer/supprimer plusieurs fois successivement.
    await service.deleteDraft('a-nouveau');
    for (var i = 0; i < 8; i++) {
      expect(await service.addDraft(_draft('cycle-$i')), isTrue);
      await service.deleteDraft('cycle-$i');
    }
    expect(await service.addDraft(_draft('cycle-final')), isTrue);
    expect(await service.count(), 1);

    // Un autre compte sur le même appareil a son propre compteur.
    await AccountScope.bind(_user(202));
    expect(await service.count(), 0);
    for (var i = 0; i < 5; i++) {
      expect(await service.addDraft(_draft('b-$i')), isTrue);
    }
    expect(await service.isFull(), isTrue);
    // Retour au compte A : son brouillon est retrouvé, B invisible.
    await AccountScope.bind(_user(101));
    final a = await service.listDraftsForOwner(null);
    expect(a.length, 1);
    expect(a.single.id, 'cycle-final');
  });

  test('brouillon orphelin sans propriétaire ne bloque pas le compte',
      () async {
    SharedPreferences.setMockInitialValues({
      'audio_draft_list': '[' +
          List.generate(
                  5,
                  (i) =>
                      '{"id":"orphelin-$i","title":"x","duration":1,"createdAt":"2026-01-01T00:00:00.000Z"}')
              .join(',') +
          ']',
    });
    final service = AudioDraftService();
    await AccountScope.bind(_user(101));
    expect(await service.count(), 0);
    expect(await service.addDraft(_draft('nouveau')), isTrue);
  });
}
