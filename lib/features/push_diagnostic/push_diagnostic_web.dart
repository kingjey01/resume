import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:resume_plus_clean/services/fcm_web_permission_web.dart';
import 'package:resume_plus_clean/services/fcm_web_settings_web.dart';

import 'push_diagnostic_result.dart';

/// Diagnostic Push Web (tâche 74 — instrumentation temporaire).
///
/// Ce fichier est compilé uniquement pour le Web via import conditionnel.
/// Il n'est jamais exécuté sur Android/iOS natif.

@JS('window')
external JSObject? get _window;

@JS('document')
external JSObject? get _document;

@JS('navigator')
external JSObject? get _navigator;

@JS('PushManager')
external JSObject? get _pushManager;

@JS('MUHTASARI_FIREBASE_CONFIG')
external JSObject? get _rawConfig;

@JS('MUHTASARI_VAPID_KEY')
external JSString? get _rawVapid;

String? _propString(JSObject? obj, String name) {
  if (obj == null || obj.isUndefinedOrNull) return null;
  final value = obj.getProperty(name.toJS);
  if (value == null || value.isUndefinedOrNull) return null;
  return (value as JSString).toDart;
}

JSObject? _propObject(JSObject? obj, String name) {
  if (obj == null || obj.isUndefinedOrNull) return null;
  final value = obj.getProperty(name.toJS);
  if (value == null || value.isUndefinedOrNull) return null;
  return value as JSObject;
}

bool? _propBool(JSObject? obj, String name) {
  if (obj == null || obj.isUndefinedOrNull) return null;
  final value = obj.getProperty(name.toJS);
  if (value == null || value.isUndefinedOrNull) return null;
  final dartified = value.dartify();
  return dartified is bool ? dartified : null;
}

String _describeError(Object error) {
  if (error is FirebaseException) {
    return '${error.code}: ${error.message ?? ''} — $error';
  }
  return error.toString();
}

String _presence(JSAny? value) {
  if (value == null || value.isUndefinedOrNull) return 'absent';
  return 'présent';
}

Future<List<String>> _describeRegistrations() async {
  final navigator = _navigator;
  if (navigator == null) return ['navigator absent'];
  final container = _propObject(navigator, 'serviceWorker');
  if (container == null) return ['serviceWorker absent'];

  try {
    final promise = container.callMethod('getRegistrations'.toJS) as JSPromise;
    final raw = await promise.toDart;
    if (raw == null || raw.isUndefinedOrNull) return ['aucun enregistrement'];
    final array = raw as JSArray<JSAny?>;
    final registrations = array.toDart;
    if (registrations.isEmpty) return ['aucun enregistrement'];

    final lines = <String>[];
    for (final item in registrations) {
      final reg = item as JSObject;
      final scope = _propString(reg, 'scope') ?? '?';
      final active = _propObject(reg, 'active');
      final installing = _propObject(reg, 'installing');
      final waiting = _propObject(reg, 'waiting');
      final worker = active ?? installing ?? waiting;
      final script =
          worker == null ? '?' : (_propString(worker, 'scriptURL') ?? '?');
      final state = worker == null
          ? 'aucun worker'
          : (_propString(worker, 'state') ?? '?');
      lines.add('scope=$scope | script=$script | état=$state');
    }
    return lines;
  } catch (e) {
    return ['erreur getRegistrations: $e'];
  }
}

Future<PushDiagnosticResult> runPushWebDiagnostic() async {
  final steps = <PushDiagnosticStep>[];
  String? token;

  try {
    // ── 1. Permission, EN PREMIER, dans le geste utilisateur ──────────────
    var permission = webNotificationPermission();
    if (permission == 'default') {
      final requested = await requestWebNotificationPermission();
      steps.add(
        PushDiagnosticStep(
          label: 'Permission',
          ok: requested == 'granted',
          detail: 'default → $requested (demande effectuée)',
        ),
      );
      permission = requested;
    } else {
      steps.add(
        PushDiagnosticStep(
          label: 'Permission',
          ok: permission == 'granted',
          detail: permission,
        ),
      );
    }

    // ── 2. Contexte de la PWA ─────────────────────────────────────────────
    final location = _propObject(_window, 'location');
    final href = _propString(location, 'href') ?? location?.toString() ?? '?';
    final secure = _propBool(_window, 'isSecureContext');
    final ua = _propString(_navigator, 'userAgent') ?? '?';
    final navigatorStandalone = _propBool(_navigator, 'standalone');

    String displayMode = '?';
    try {
      final window = _window;
      if (window != null) {
        final mql = window.callMethod(
          'matchMedia'.toJS,
          '(display-mode: standalone)'.toJS,
        ) as JSObject;
        displayMode =
            _propBool(mql, 'matches') == true ? 'standalone' : 'browser';
      }
    } catch (_) {}

    steps.add(
      PushDiagnosticStep(
        label: 'Contexte',
        ok: secure == true,
        detail: 'URL=$href | secureContext=$secure | display=$displayMode | '
            'navigator.standalone=$navigatorStandalone | UA=$ua',
      ),
    );

    // ── 3. Disponibilité des API navigateur ───────────────────────────────
    final notificationApi = isWebNotificationApiAvailable;
    final serviceWorkerApi = _propObject(_navigator, 'serviceWorker') != null;
    final pushManagerApi = _pushManager != null;
    steps.add(
      PushDiagnosticStep(
        label: 'API navigateur',
        ok: notificationApi && serviceWorkerApi && pushManagerApi,
        detail:
            'Notification=$notificationApi | serviceWorker=$serviceWorkerApi | '
            'PushManager=$pushManagerApi',
      ),
    );

    // ── 4. Service workers ────────────────────────────────────────────────
    final swBefore = await _describeRegistrations();
    steps.add(
      PushDiagnosticStep(
        label: 'Service workers (avant)',
        ok: swBefore.any(
          (line) => line.contains('firebase-cloud-messaging-push-scope'),
        ),
        detail: swBefore.join('\n'),
      ),
    );

    // ── 5. Configuration Firebase servie ──────────────────────────────────
    final raw = _rawConfig;
    final apiKey = _propString(raw, 'apiKey') ?? '';
    final appId = _propString(raw, 'appId') ?? '';
    final projectId = _propString(raw, 'projectId') ?? '';
    final senderId = _propString(raw, 'messagingSenderId') ?? '';
    final vapid = _rawVapid?.toDart ?? '';
    final hasPlaceholder = [apiKey, appId, vapid].any(
      (value) => value.contains('REMPLACER'),
    );
    final configOk = !hasPlaceholder &&
        apiKey.isNotEmpty &&
        appId.isNotEmpty &&
        vapid.isNotEmpty;

    steps.add(
      PushDiagnosticStep(
        label: 'Configuration Firebase',
        ok: configOk,
        detail:
            'apiKey=${apiKey.isEmpty ? "absente" : "présente (${apiKey.length})"} | '
            'appId=${appId.isEmpty ? "absent" : "présent (${appId.length})"} | '
            'vapid=${vapid.isEmpty ? "absente" : "présente (${vapid.length})"} | '
            'projectId=$projectId | senderId=$senderId | '
            'placeholder=$hasPlaceholder',
      ),
    );

    // ── 6. Environnement d'initialisation du SDK ─────────────────────────
    final trustedTypes = _window?.getProperty('trustedTypes'.toJS);
    final firebaseCoreGlobal = _window?.getProperty('firebase_core'.toJS);
    final documentHead = _propObject(_document, 'head');
    steps.add(
      PushDiagnosticStep(
        label: 'Environnement SDK',
        ok: documentHead != null,
        detail: 'trustedTypes=${_presence(trustedTypes)} | '
            'window.firebase_core=${_presence(firebaseCoreGlobal)} | '
            'document.head=${documentHead != null ? "présent" : "absent"}',
      ),
    );

    // ── 7. Initialisation Firebase ────────────────────────────────────────
    final settings = FirebaseWebSettings.read();
    var firebaseOk = false;
    var firebaseDetail = '';
    try {
      if (settings.options == null) {
        throw StateError('Configuration Firebase Web absente ou invalide.');
      }
      // Tâche 74 — ne pas interroger Firebase.apps avant initializeApp :
      // sur Safari iOS, le global firebase_core n'est pas encore chargé.
      try {
        await Firebase.initializeApp(options: settings.options);
      } on FirebaseException catch (e) {
        if (e.code != 'duplicate-app') rethrow;
      }
      firebaseOk = true;
      firebaseDetail =
          'initialisé — projet ${Firebase.apps.first.options.projectId}';
    } catch (e, st) {
      final coreAfter = _window?.getProperty('firebase_core'.toJS);
      final messagingAfter = _window?.getProperty('firebase_messaging'.toJS);
      final triggerAfter =
          _window?.getProperty('ff_trigger_firebase_core'.toJS);
      firebaseDetail = 'erreur: ${_describeError(e)}\n'
          'Après échec: window.firebase_core=${_presence(coreAfter)} | '
          'window.firebase_messaging=${_presence(messagingAfter)} | '
          'ff_trigger_firebase_core=${_presence(triggerAfter)}\n'
          'STACK:\n$st';
      debugPrint('❌ [Diag Web] Firebase init: $e\n$st');
    }
    steps.add(
      PushDiagnosticStep(
        label: 'Firebase',
        ok: firebaseOk,
        detail: firebaseDetail,
      ),
    );

    // ── 8. Génération du token FCM ────────────────────────────────────────
    if (!configOk) {
      steps.add(
        const PushDiagnosticStep(
          label: 'Token FCM',
          ok: false,
          detail: 'non tenté — configuration VAPID absente ou placeholder',
        ),
      );
    } else if (!firebaseOk) {
      steps.add(
        const PushDiagnosticStep(
          label: 'Token FCM',
          ok: false,
          detail: 'non tenté — Firebase non initialisé',
        ),
      );
    } else if (permission != 'granted') {
      steps.add(
        PushDiagnosticStep(
          label: 'Token FCM',
          ok: false,
          detail: 'non tenté — permission=$permission',
        ),
      );
    } else {
      final vapidKey = settings.vapidKey ?? vapid;
      try {
        final firstToken = await FirebaseMessaging.instance.getToken(
          vapidKey: vapidKey,
        );
        if (firstToken == null || firstToken.isEmpty) {
          steps.add(
            const PushDiagnosticStep(
              label: 'Token FCM',
              ok: false,
              detail: 'échec — getToken a renvoyé null',
            ),
          );
        } else {
          token = firstToken;
          steps.add(
            PushDiagnosticStep(
              label: 'Token FCM',
              ok: true,
              detail: 'généré (${firstToken.length} caractères)',
            ),
          );
        }
      } catch (firstError) {
        final firstMessage = _describeError(firstError);
        try {
          await Future<void>.delayed(const Duration(seconds: 2));
          final secondToken = await FirebaseMessaging.instance.getToken(
            vapidKey: vapidKey,
          );
          if (secondToken == null || secondToken.isEmpty) {
            steps.add(
              PushDiagnosticStep(
                label: 'Token FCM',
                ok: false,
                detail:
                    'échec — null au second essai. Premier essai: $firstMessage',
              ),
            );
          } else {
            token = secondToken;
            steps.add(
              PushDiagnosticStep(
                label: 'Token FCM',
                ok: true,
                detail:
                    'généré au second essai (${secondToken.length} caractères). '
                    'Premier essai: $firstMessage',
              ),
            );
          }
        } catch (secondError) {
          steps.add(
            PushDiagnosticStep(
              label: 'Token FCM',
              ok: false,
              detail: 'échec. Premier essai: $firstMessage | '
                  'Second essai: ${_describeError(secondError)}',
            ),
          );
        }
      }
    }

    // ── 9. Service workers après la tentative de token ────────────────────
    final swAfter = await _describeRegistrations();
    steps.add(
      PushDiagnosticStep(
        label: 'Service workers (après)',
        ok: swAfter.any(
          (line) => line.contains('firebase-cloud-messaging-push-scope'),
        ),
        detail: swAfter.join('\n'),
      ),
    );
  } catch (e, st) {
    steps.add(
      PushDiagnosticStep(
        label: 'Erreur fatale',
        ok: false,
        detail: '${_describeError(e)}\nSTACK:\n$st',
      ),
    );
  }

  return PushDiagnosticResult(
    steps: steps,
    token: token,
    generatedAt: DateTime.now(),
  );
}
