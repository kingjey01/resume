import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Maintient au mieux le transfert et avertit avant fermeture de l'onglet.
///
/// - Wake Lock API (si disponible) : empêche l'écran de se verrouiller pendant
///   l'envoi, ce qui réduit les suspensions du navigateur ;
/// - `beforeunload` : demande confirmation avant fermeture/rechargement de
///   l'onglet pendant un transfert.
///
/// Ces mécanismes sont best-effort : aucun navigateur ne garantit qu'un
/// transfert continue quand l'onglet est fermé ou le processus suspendu.
@JS('navigator')
external JSObject? get _navigator;

@JS('window')
external JSObject? get _window;

@JS('document')
external JSObject? get _document;

class UploadKeepAlive {
  static int _active = 0;
  static JSObject? _sentinel;
  static bool _visibilityListenerInstalled = false;

  static Future<void> begin() async {
    _active++;
    if (_active == 1) {
      _installBeforeUnload();
      _installVisibilityListener();
      await _requestWakeLock();
    }
  }

  static Future<void> end() async {
    if (_active == 0) return;
    _active--;
    if (_active == 0) {
      _removeBeforeUnload();
      await _releaseWakeLock();
    }
  }

  static void _installBeforeUnload() {
    _window?.setProperty(
      'onbeforeunload'.toJS,
      ((JSAny? event) {
        if (_active == 0) return null;
        try {
          final jsEvent = event as JSObject;
          jsEvent.callMethod('preventDefault'.toJS);
          jsEvent.setProperty('returnValue'.toJS, ''.toJS);
        } catch (_) {}
        return ''.toJS;
      }).toJS,
    );
  }

  static void _removeBeforeUnload() {
    _window?.setProperty('onbeforeunload'.toJS, null);
  }

  static void _installVisibilityListener() {
    if (_visibilityListenerInstalled) return;
    _visibilityListenerInstalled = true;
    try {
      _document?.callMethod(
        'addEventListener'.toJS,
        'visibilitychange'.toJS,
        ((JSAny? _) {
          if (_active == 0) return;
          final state = _document?.getProperty('visibilityState'.toJS);
          if (state != null && state.dartify() == 'visible') {
            // Le navigateur relâche le wake lock quand l'onglet est masqué.
            _requestWakeLock();
          }
        }).toJS,
      );
    } catch (_) {}
  }

  static Future<void> _requestWakeLock() async {
    final navigator = _navigator;
    if (navigator == null) return;
    final wakeLock = navigator.getProperty('wakeLock'.toJS);
    if (wakeLock == null || wakeLock.isUndefinedOrNull) return;

    try {
      final promise = (wakeLock as JSObject)
          .callMethod('request'.toJS, 'screen'.toJS) as JSPromise;
      final sentinel = await promise.toDart;
      if (sentinel != null && !sentinel.isUndefinedOrNull) {
        _sentinel = sentinel as JSObject;
      }
    } catch (_) {
      // API absente, onglet masqué, permission refusée : le transfert continue
      // sans verrou d'écran.
    }
  }

  static Future<void> _releaseWakeLock() async {
    final sentinel = _sentinel;
    _sentinel = null;
    if (sentinel == null) return;
    try {
      final promise = sentinel.callMethod('release'.toJS) as JSPromise;
      await promise.toDart;
    } catch (_) {}
  }
}
