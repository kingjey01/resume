import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Accès direct à l'API Notification du navigateur (tâche 73).
///
/// Sur iOS Safari, la demande de permission doit être déclenchée **dans le
/// geste utilisateur**, avant tout appel réseau ou await long. Firebase
/// Messaging passe par un canal asynchrone qui peut faire perdre ce geste :
/// on appelle donc `Notification.requestPermission()` directement ici.

@JS('Notification')
external JSObject? get _notification;

bool get isWebNotificationApiAvailable {
  final notification = _notification;
  return notification != null && !notification.isUndefinedOrNull;
}

String webNotificationPermission() {
  final notification = _notification;
  if (notification == null || notification.isUndefinedOrNull) {
    return 'unsupported';
  }
  final permission = notification.getProperty('permission'.toJS);
  if (permission == null || permission.isUndefinedOrNull) return 'unknown';
  return (permission as JSString).toDart;
}

Future<String> requestWebNotificationPermission() async {
  final notification = _notification;
  if (notification == null || notification.isUndefinedOrNull) {
    return 'unsupported';
  }
  try {
    final promise =
        notification.callMethod('requestPermission'.toJS) as JSPromise;
    final value = await promise.toDart;
    if (value == null || value.isUndefinedOrNull) return 'unknown';
    return (value as JSString).toDart;
  } catch (_) {
    return 'unsupported';
  }
}
