import 'web_wake_lock_stub.dart'
    if (dart.library.js_interop) 'web_wake_lock_web.dart' as impl;

class WakeLockService {
  WakeLockService._();
  static final WakeLockService instance = WakeLockService._();
  final impl.WebWakeLock _impl = impl.WebWakeLock();

  bool get isSupported => impl.WebWakeLock.supported;
  bool get isActive => _impl.active;
  String? get lastError => _impl.lastError;

  Future<bool> request() => _impl.request();
  Future<void> release() => _impl.release();
}
