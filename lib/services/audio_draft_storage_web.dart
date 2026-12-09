import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// Stockage des brouillons audio dans le navigateur via IndexedDB.
///
/// Les métadonnées restent dans SharedPreferences ; les octets audio (qui
/// peuvent peser plusieurs Mo) sont stockés ici pour survivre au rechargement
/// et à la fermeture de la PWA, sans saturer localStorage.
@JS('indexedDB')
external JSObject? get _indexedDB;

const String _dbName = 'muhtasari_audio_drafts';
const String _storeName = 'audio';

JSObject? _db;

Future<JSObject> _openDb() async {
  final cached = _db;
  if (cached != null) return cached;

  final factory = _indexedDB;
  if (factory == null || factory.isUndefinedOrNull) {
    throw StateError('IndexedDB indisponible dans ce navigateur.');
  }

  final completer = Completer<JSObject>();
  final request =
      factory.callMethod('open'.toJS, _dbName.toJS, 1.toJS) as JSObject;

  request.setProperty(
    'onupgradeneeded'.toJS,
    ((JSAny? _) {
      try {
        final database = request.getProperty('result'.toJS) as JSObject;
        final names = database.getProperty('objectStoreNames'.toJS) as JSObject;
        final exists =
            names.callMethod('contains'.toJS, _storeName.toJS).dartify() ==
                true;
        if (!exists) {
          database.callMethod('createObjectStore'.toJS, _storeName.toJS);
        }
      } catch (_) {
        // L'erreur d'ouverture sera remontée par onerror.
      }
    }).toJS,
  );

  request.setProperty(
    'onsuccess'.toJS,
    ((JSAny? _) {
      try {
        final database = request.getProperty('result'.toJS) as JSObject;
        _db = database;
        if (!completer.isCompleted) completer.complete(database);
      } catch (e) {
        if (!completer.isCompleted) completer.completeError(e);
      }
    }).toJS,
  );

  request.setProperty(
    'onerror'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('Ouverture du stockage audio IndexedDB impossible.'),
        );
      }
    }).toJS,
  );

  return completer.future;
}

Future<JSObject> _objectStore(String mode) async {
  final database = await _openDb();
  final transaction = database.callMethod(
    'transaction'.toJS,
    _storeName.toJS,
    mode.toJS,
  ) as JSObject;
  return transaction.callMethod('objectStore'.toJS, _storeName.toJS)
      as JSObject;
}

Future<void> _awaitRequest(JSObject request) {
  final completer = Completer<void>();
  request.setProperty(
    'onsuccess'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS,
  );
  request.setProperty(
    'onerror'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError(
            'Écriture audio impossible : stockage du navigateur plein ou bloqué.',
          ),
        );
      }
    }).toJS,
  );
  return completer.future;
}

Future<String?> storageSaveAudio(
  String id,
  Uint8List bytes,
  String mimeType,
) async {
  final store = await _objectStore('readwrite');
  final request = store.callMethod('put'.toJS, bytes.toJS, id.toJS) as JSObject;
  await _awaitRequest(request);
  return null; // Pas de chemin de fichier sur Web : les octets restent en base.
}

Future<Uint8List?> storageLoadAudio(String id, String? path) async {
  final store = await _objectStore('readonly');
  final request = store.callMethod('get'.toJS, id.toJS) as JSObject;

  final completer = Completer<JSAny?>();
  request.setProperty(
    'onsuccess'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) {
        completer.complete(request.getProperty('result'.toJS));
      }
    }).toJS,
  );
  request.setProperty(
    'onerror'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('Lecture audio IndexedDB impossible.'),
        );
      }
    }).toJS,
  );

  final value = await completer.future;
  if (value == null || value.isUndefinedOrNull) return null;

  try {
    return (value as JSUint8Array).toDart;
  } catch (_) {
    try {
      return (value as JSArrayBuffer).toDart.asUint8List();
    } catch (_) {
      return null;
    }
  }
}

Future<void> storageDeleteAudio(String id, String? path) async {
  final store = await _objectStore('readwrite');
  final request = store.callMethod('delete'.toJS, id.toJS) as JSObject;
  await _awaitRequest(request);
}
