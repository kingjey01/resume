import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/features/auth/providers/auth_provider.dart';
import 'package:resume_plus_clean/features/auth/repositories/auth_repository.dart';
import 'package:resume_plus_clean/models/user.dart';
import 'package:resume_plus_clean/services/account_scope.dart';
import 'package:resume_plus_clean/services/api_service.dart';
import 'package:resume_plus_clean/services/storage_service.dart';
import 'package:resume_plus_clean/services/token_utils.dart';

User _user(int id) =>
    User(id: id, username: 'u$id', email: '', groupe: 'ETUDIANT');

class _FakeStorage extends StorageService {
  String? token = 'token-initial';
  @override
  Future<Map<String, String?>> readTokens() async =>
      {'access': token, 'refresh': 'r'};
  @override
  Future<String?> get accessToken async => token;
  @override
  Future<Map<String, dynamic>?> getCachedUserProfile() async => null;
  @override
  Future<void> clearAllCache() async {}
  @override
  Future<void> deleteTokens() async {
    token = null;
  }

  @override
  Future<void> resetGeneralOnboarding() async {}
}

class _FakeRepo extends AuthRepository {
  final List<Completer<User?>> enAttente = [];
  _FakeRepo() : super(apiService: ApiService(), storageService: _FakeStorage());
  @override
  Future<User?> getCurrentUser() {
    final c = Completer<User?>();
    enAttente.add(c);
    return c.future;
  }

  @override
  Future<void> logout() async {}
}

void main() {
  test('ownerIdFromJwt lit le user_id sans exposer le jeton', () {
    // JWT factice : header.payload.signature (payload non signé pour le test)
    const payload = 'eyJ1c2VyX2lkIjoyNDJ9'; // {"user_id":242}
    expect(ownerIdFromJwt('aaa.$payload.ccc'), '242');
    expect(ownerIdFromJwt('invalide'), isNull);
    expect(ownerIdFromJwt(null), isNull);
  });

  test('réponse tardive du compte A ignorée après connexion du compte B',
      () async {
    final storage = _FakeStorage();
    final repo = _FakeRepo();
    final notifier = AuthNotifier(repo, storage, ApiService());
    // Laisser l'initialisation lancer sa requête (A).
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(repo.enAttente, isNotEmpty);
    // Connexion explicite du compte B pendant que A est en vol.
    await notifier.loginAs(_user(202));
    expect(AccountScope.currentOwnerId, '202');
    expect(notifier.state.valueOrNull?.id, 202);
    // A termine en retard : ne doit ni changer l'état ni le compte local.
    repo.enAttente.last.complete(_user(101));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(notifier.state.valueOrNull?.id, 202);
    expect(AccountScope.currentOwnerId, '202');

    // Même course avec refreshUser lancé pour A puis B connecté.
    final ancienRefresh = notifier.refreshUser();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await notifier.loginAs(_user(202));
    repo.enAttente.last.complete(_user(101));
    await ancienRefresh;
    expect(notifier.state.valueOrNull?.id, 202);
    expect(AccountScope.currentOwnerId, '202');

    // B se déconnecte : l'état ne doit plus contenir de compte.
    storage.token = null;
    await notifier.logout();
    expect(notifier.state.valueOrNull, isNull);
    expect(AccountScope.currentOwnerId, isNull);
  });
}
