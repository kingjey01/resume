import 'package:flutter_test/flutter_test.dart';
import 'package:resume_plus_clean/services/wake_lock_service.dart';

void main() {
  test('hors Web : Wake Lock non supporté, demande sans effet', () async {
    final service = WakeLockService.instance;
    expect(service.isSupported, isFalse);
    expect(await service.request(), isFalse);
    expect(service.isActive, isFalse);
    expect(service.lastError, isNull);
    await service.release();
    expect(service.isActive, isFalse);
  });
}
