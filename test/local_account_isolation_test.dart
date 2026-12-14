import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/local_db/local_db_stub.dart'
    as local;

void main() {
  test('isole cours et contenus personnels par identifiant de compte',
      () async {
    await local.setOwnerId('101');
    await local.upsertCourse({
      'client_id': 'a-1',
      'nom': 'Cours A',
      'updated_at': '2026-01-01',
      'deleted': 0,
      'dirty': 0,
    });
    await local.upsertPersonalSummary({
      'client_id': 'summary-a',
      'server_id': 1,
      'payload': '{}',
      'created_at': '2026-01-01',
      'deleted': 0,
    });
    expect((await local.listCourses()).length, 1);
    expect((await local.listPersonalSummaries()).length, 1);

    await local.setOwnerId('202');
    expect(await local.listCourses(), isEmpty);
    expect(await local.listPersonalSummaries(), isEmpty);
    await local.upsertCourse({
      'client_id': 'b-1',
      'nom': 'Cours B',
      'updated_at': '2026-01-02',
      'deleted': 0,
      'dirty': 0,
    });
    expect((await local.listCourses()).single['nom'], 'Cours B');

    // A se reconnecte : ses données sont intactes et B invisible.
    await local.setOwnerId('101');
    expect((await local.listCourses()).single['nom'], 'Cours A');
    expect(
        (await local.listPersonalSummaries()).single['client_id'], 'summary-a');
  });

  test('la file sync et les référentiels sont aussi isolés', () async {
    await local.setOwnerId('301');
    await local.enqueue({
      'idempotence_key': 'k-a',
      'entity': 'course',
      'action': 'create',
      'client_id': 'a',
      'payload': '{}',
      'created_at': '2026',
      'attempts': 0,
    });
    await local.upsertPersonalRef({
      'client_id': 'ref-a',
      'type': 'universite',
      'nom': 'UL',
      'created_at': '2026',
      'deleted': 0,
    });
    await local.setOwnerId('302');
    expect(await local.pendingOperations(), isEmpty);
    expect(await local.listPersonalRefs(), isEmpty);
    await local.setOwnerId('301');
    expect((await local.pendingOperations()).single['idempotence_key'], 'k-a');
    expect((await local.listPersonalRefs()).single['nom'], 'UL');
  });
}
