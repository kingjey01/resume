import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

@JS('navigator')
external JSObject get _navigator;

/// Appel direct : si l'API n'existe pas, l'appel lève et est rattrapé.
@JS('navigator.wakeLock.request')
external JSPromise<web.WakeLockSentinel> _requestWakeLock(String type);

/// Wake Lock API : maintient l'écran allumé pendant l'enregistrement.
/// Ne peut pas empêcher un verrouillage manuel ni garantir le micro en
/// arrière-plan.
class WebWakeLock {
  web.WakeLockSentinel? _sentinel;
  bool _wanted = false;
  bool _listenerPose = false;
  String? lastError;

  static bool get supported {
    try {
      return _navigator.has('wakeLock');
    } catch (_) {
      return false;
    }
  }

  bool get active => _sentinel != null && !_sentinel!.released;

  Future<bool> request() async {
    if (!supported) return false;
    _wanted = true;
    _poserEcouteurVisibilite();
    return _acquire();
  }

  Future<bool> _acquire() async {
    if (!supported || !_wanted) return false;
    try {
      if (active) return true;
      final sentinel = await _requestWakeLock('screen').toDart;
      _sentinel = sentinel;
      lastError = null;
      return true;
    } catch (e) {
      lastError = e.toString();
      _sentinel = null;
      return false;
    }
  }

  void _poserEcouteurVisibilite() {
    if (_listenerPose) return;
    _listenerPose = true;
    try {
      web.document.addEventListener(
        'visibilitychange',
        ((web.Event _) {
          if (!_wanted) return;
          if (web.document.visibilityState == 'visible' && !active) {
            unawaited(_acquire());
          }
        }).toJS,
      );
    } catch (_) {}
  }

  Future<void> release() async {
    _wanted = false;
    final s = _sentinel;
    _sentinel = null;
    if (s != null) {
      try {
        await s.release().toDart;
      } catch (_) {}
    }
  }
}
