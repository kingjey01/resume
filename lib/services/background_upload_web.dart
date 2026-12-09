import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Transfert audio Web via la **Background Fetch API** (tâche 78).
///
/// C'est la seule API navigateur qui poursuit réellement une requête lorsque
/// l'onglet est masqué ou fermé, sur les navigateurs qui l'implémentent
/// (Chrome Android notamment). Safari iOS ne la fournit pas : dans ce cas
/// `uploadEnArrierePlan` renvoie `null` et l'appelant retombe sur l'envoi
/// classique, avec conservation du brouillon.
///
/// Ce fichier n'est compilé que sur Web (import conditionnel).
@JS('navigator')
external JSObject? get _navigator;

@JS('FormData')
external JSFunction? get _formDataCtor;

@JS('Blob')
external JSFunction? get _blobCtor;

@JS('Request')
external JSFunction? get _requestCtor;

@JS('caches')
external JSObject? get _caches;

const String _uploadResultsCache = 'muhtasari-upload-results';

Future<String?> _readCachedResult(String taskId) async {
  final cacheStorage = _caches;
  if (cacheStorage == null || cacheStorage.isUndefinedOrNull) return null;
  try {
    final cachePromise = cacheStorage.callMethod(
      'open'.toJS,
      _uploadResultsCache.toJS,
    ) as JSPromise;
    final cache = await cachePromise
        .toDart
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (cache == null || cache.isUndefinedOrNull) return null;

    final key = '/__upload_result__/${Uri.encodeComponent(taskId)}';
    final matchPromise =
        (cache as JSObject).callMethod('match'.toJS, key.toJS) as JSPromise;
    final response = await matchPromise
        .toDart
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (response == null || response.isUndefinedOrNull) return null;

    final textPromise =
        (response as JSObject).callMethod('text'.toJS) as JSPromise;
    final text = await textPromise
        .toDart
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (text == null || text.isUndefinedOrNull) return null;
    return (text as JSString).toDart;
  } catch (_) {
    return null;
  }
}

Future<JSObject?> _backgroundFetchManager() async {
  final navigator = _navigator;
  if (navigator == null) return null;

  try {
    final serviceWorker = navigator.getProperty('serviceWorker'.toJS);
    if (serviceWorker == null || serviceWorker.isUndefinedOrNull) return null;

    final ready = (serviceWorker as JSObject).getProperty('ready'.toJS);
    if (ready == null || ready.isUndefinedOrNull) return null;

    // `navigator.serviceWorker.ready` ne se résout JAMAIS s'il n'existe aucune
    // registration active (Première visite, service worker en échec, mode
    // privé…) : sans délai, l'upload restait bloqué sur « Préparation de
    // l'envoi… » au lieu de basculer sur l'envoi classique.
    final registration = await (ready as JSPromise)
        .toDart
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (registration == null || registration.isUndefinedOrNull) return null;

    final manager =
        (registration as JSObject).getProperty('backgroundFetch'.toJS);
    if (manager == null || manager.isUndefinedOrNull) return null;
    return manager as JSObject;
  } catch (_) {
    return null;
  }
}

Future<JSObject?> _registrationFor(String taskId) async {
  final manager = await _backgroundFetchManager();
  if (manager == null) return null;
  try {
    final promise = manager.callMethod('get'.toJS, taskId.toJS) as JSPromise;
    final registration = await promise
        .toDart
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (registration == null || registration.isUndefinedOrNull) return null;
    return registration as JSObject;
  } catch (_) {
    return null;
  }
}

/// Vrai si le navigateur expose Background Fetch (exposé pour le diagnostic).
Future<bool> isBackgroundFetchSupported() async {
  return (await _backgroundFetchManager()) != null;
}

/// Vrai si le moteur Background Fetch est disponible pour ce navigateur.
Future<bool> transfertArrierePlanDisponible() async {
  return isBackgroundFetchSupported();
}

/// Abandonne une Background Fetch existante (ancien jeton) avant d'en créer
/// une nouvelle avec un jeton frais.
Future<void> annulerTacheArrierePlan(String taskId) async {
  final registration = await _registrationFor(taskId);
  if (registration == null) return;
  try {
    final promise = registration.callMethod('abort'.toJS) as JSPromise;
    await promise.toDart;
  } catch (_) {
    // Déjà terminée ou non annulable : la nouvelle tâche utilise un autre id.
  }
}

Future<void> initialiserEnvoiArrierePlan() async {
  // Aucun démarrage nécessaire : le service worker est déjà enregistré par
  // index.html et `backgroundFetch` est interrogé à la demande.
}

Future<String?> statutTacheArrierePlan(String taskId) async {
  final cached = await _readCachedResult(taskId);
  if (cached != null) {
    try {
      final decoded = jsonDecode(cached);
      if (decoded is Map) {
        if (decoded['success'] == true) return 'complete';
        if (decoded['success'] == false) return 'failed';
      }
    } catch (_) {}
  }

  final registration = await _registrationFor(taskId);
  if (registration == null) return null;
  try {
    final result = registration.getProperty('result'.toJS)?.dartify();
    if (result == 'success') return 'complete';
    if (result == 'failure') return 'failed';
    return 'running';
  } catch (_) {
    return null;
  }
}

Future<Map<String, dynamic>?> uploadEnArrierePlan({
  required String url,
  required String? filePath,
  required Uint8List? bytes,
  required String fileName,
  required String mimeType,
  required Map<String, String> fields,
  required Map<String, String> headers,
  required String taskId,
  void Function(int sent, int total)? onProgress,
  void Function(String status)? onStatus,
}) async {
  final manager = await _backgroundFetchManager();
  if (manager == null) {
    debugPrint('BG stage: manager absent');
    return null; // Safari iOS / navigateur non compatible.
  }

  final formDataCtor = _formDataCtor;
  final blobCtor = _blobCtor;
  final requestCtor = _requestCtor;
  if (formDataCtor == null ||
      blobCtor == null ||
      requestCtor == null ||
      bytes == null ||
      bytes.isEmpty) {
    debugPrint('BG stage: constructeurs/octets absents');
    return null;
  }

  try {
    final formData = formDataCtor.callAsConstructor() as JSObject;
    for (final entry in fields.entries) {
      formData.callMethod('append'.toJS, entry.key.toJS, entry.value.toJS);
    }

    final blob = blobCtor.callAsConstructor([bytes.toJS].toJS) as JSObject;
    formData.callMethod(
      'append'.toJS,
      'audio_file'.toJS,
      blob,
      fileName.toJS,
    );

    final init = <String, Object?>{
      'method': 'POST',
      'headers': <String, String>{
        for (final entry in headers.entries) entry.key: entry.value,
      },
    }.jsify() as JSObject;
    init.setProperty('body'.toJS, formData);

    final request = requestCtor.callAsConstructor(url.toJS, init) as JSObject;

    onStatus?.call('running');
    final fetchPromise = manager.callMethod(
      'fetch'.toJS,
      taskId.toJS,
      [request].toJS,
    ) as JSPromise;
    final registration = await fetchPromise.toDart;
    if (registration == null || registration.isUndefinedOrNull) {
      debugPrint('BG stage: aucune inscription');
      return null;
    }

    final bgFetch = registration as JSObject;
    final completer = Completer<void>();

    void handleProgress(JSAny? _) {
      try {
        final uploaded =
            (bgFetch.getProperty('uploaded'.toJS)?.dartify() as num?)?.toInt();
        final total =
            (bgFetch.getProperty('uploadTotal'.toJS)?.dartify() as num?)
                ?.toInt();
        if (uploaded != null && total != null && total > 0) {
          onProgress?.call(uploaded, total);
        }
        final result = bgFetch.getProperty('result'.toJS)?.dartify();
        if ((result == 'success' || result == 'failure') &&
            !completer.isCompleted) {
          completer.complete();
        }
      } catch (_) {
        if (!completer.isCompleted) completer.complete();
      }
    }

    bgFetch.callMethod(
      'addEventListener'.toJS,
      'progress'.toJS,
      ((JSAny? event) => handleProgress(event)).toJS,
    );
    handleProgress(null);

    try {
      await completer.future.timeout(const Duration(minutes: 60));
    } catch (_) {
      return null;
    }

    final result = bgFetch.getProperty('result'.toJS)?.dartify();
    if (result != 'success') {
      debugPrint('BG stage: résultat=$result');
      onStatus?.call('failed');
      return null;
    }

    // Le service worker stocke la réponse dans le cache : il peut y avoir un
    // léger décalage entre la fin du fetch et l'écriture du cache.
    String? cachedText;
    for (var i = 0; i < 25; i++) {
      cachedText = await _readCachedResult(taskId);
      if (cachedText != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (cachedText != null) {
      try {
        final decoded = jsonDecode(cachedText);
        if (decoded is Map && decoded['success'] != true) {
          onStatus?.call('failed');
        } else {
          onStatus?.call('complete');
        }
        if (decoded is Map<String, dynamic>) return decoded;
        return <String, dynamic>{'data': decoded};
      } catch (_) {
        // Réponse illisible : on tente matchAll ci-dessous.
      }
    }

    // La réponse serveur est conservée par Background Fetch. On la relit pour
    // appliquer les mêmes règles que l'envoi natif (succès/erreur métier).
    final recordsPromise = bgFetch.callMethod('matchAll'.toJS) as JSPromise;
    final records = await recordsPromise.toDart;
    if (records == null || records.isUndefinedOrNull) {
      debugPrint('BG stage: records absents');
      return null;
    }

    final array = records as JSArray<JSObject>;
    if (array.toDart.isEmpty) {
      debugPrint('BG stage: aucun record');
      return null;
    }

    final record = array.toDart.first;
    final responseReady = record.getProperty('responseReady'.toJS);
    if (responseReady == null || responseReady.isUndefinedOrNull) {
      debugPrint('BG stage: responseReady absent');
      return null;
    }

    final response = await (responseReady as JSPromise).toDart;
    if (response == null || response.isUndefinedOrNull) {
      debugPrint('BG stage: réponse absente');
      return null;
    }

    final textPromise =
        (response as JSObject).callMethod('text'.toJS) as JSPromise;
    final textValue = await textPromise.toDart;
    if (textValue == null || textValue.isUndefinedOrNull) {
      debugPrint('BG stage: texte absent');
      return null;
    }
    final text = (textValue as JSString).toDart;

    onStatus?.call('complete');
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    return <String, dynamic>{'data': decoded};
  } catch (e) {
    debugPrint('↻ Background Fetch indisponible ($e) : repli classique.');
    onStatus?.call('failed');
    return null;
  }
}
