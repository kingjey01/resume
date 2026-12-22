import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/models/user.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/profile_cache_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

User _u(int id) =>
    User(id: id, username: 'u$id', email: '', groupe: 'ETUDIANT');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('cache profil isolé par compte et revalidé par ETag', () async {
    await ProfileCacheStore.save('101', {'username': 'A', 'first_name': 'Awa'},
        etag: '"e1"');
    await ProfileCacheStore.save(
        '202', {'username': 'B', 'first_name': 'Benoit'},
        etag: '"e2"');
    final a = await ProfileCacheStore.load('101');
    final b = await ProfileCacheStore.load('202');
    expect(a!.data['username'], 'A');
    expect(a.etag, '"e1"');
    expect(b!.data['username'], 'B');
    expect(await ProfileCacheStore.load('303'), isNull);

    await AccountScope.bind(_u(101));
    expect((await ProfileCacheStore.loadActive())!.data['username'], 'A');
    await AccountScope.bind(_u(202));
    expect((await ProfileCacheStore.loadActive())!.data['username'], 'B');
    await AccountScope.bind(_u(101));
    await ProfileCacheStore.remove('101');
    expect(await ProfileCacheStore.load('101'), isNull);
    expect((await ProfileCacheStore.load('202'))!.data['username'], 'B');
    await AccountScope.clear();
  });
}
