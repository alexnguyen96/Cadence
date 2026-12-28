import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'storage_base.dart';

Storage createStorage() => _WebStorage();

/// Only one tab may work on the stored tasks. A second one would write its own
/// older version over them. True when this tab is the one.
Future<bool> claimStorage() {
  final mine = Completer<bool>();
  JSPromise<JSAny?> hold(web.Lock? lock) {
    mine.complete(lock != null);
    // Held until the tab is closed.
    return (lock == null ? Future<JSAny?>.value() : Completer<JSAny?>().future)
        .toJS;
  }

  try {
    web.window.navigator.locks.request(
      // As in versions from when the app was called Canto, which may be open.
      'canto',
      web.LockOptions(ifAvailable: true),
      hold.toJS,
    );
  } catch (_) {
    // Old browsers cannot tell, and pages without HTTPS are not allowed to.
    return Future.value(true);
  }
  return mine.future;
}

/// IndexedDB, for documents and files. The simpler local storage ends at 5 MB,
/// which a large library fills.
class BrowserDatabase {
  BrowserDatabase._();
  static const documents = 'documents', files = 'files';
  static final instance = BrowserDatabase._();
  late final Future<web.IDBDatabase> _db = _open();

  static Future<web.IDBDatabase> _open() async {
    // The app's first name. Under another one the library would be empty.
    final request = web.window.indexedDB.open('canto', 1);
    request.onupgradeneeded = ((web.Event _) {
      (request.result! as web.IDBDatabase)
        ..createObjectStore(documents)
        ..createObjectStore(files);
    }).toJS;
    final db = await _done(request) as web.IDBDatabase;
    // Asks the browser not to clear it when the disk gets full.
    unawaited(
      web.window.navigator.storage.persist().toDart.catchError(
        (_) => false.toJS,
      ),
    );
    return db;
  }

  static Future<JSAny?> _done(web.IDBRequest request) {
    final done = Completer<JSAny?>();
    request
      ..onsuccess = ((web.Event _) => done.complete(request.result)).toJS
      ..onerror = ((web.Event _) => done.completeError(
        StateError('Browser storage: ${request.error?.message}'),
      )).toJS;
    return done.future;
  }

  Future<web.IDBObjectStore> _in(String store, String mode) async =>
      (await _db).transaction(store.toJS, mode).objectStore(store);

  Future<JSAny?> get(String store, String key) async =>
      _done((await _in(store, 'readonly')).get(key.toJS));

  Future<int> count(String store, String key) async =>
      ((await _done((await _in(store, 'readonly')).count(key.toJS)))!
              as JSNumber)
          .toDartInt;

  Future<void> put(String store, String key, JSAny value) async =>
      _done((await _in(store, 'readwrite')).put(value, key.toJS));

  Future<void> delete(String store, String key) async =>
      _done((await _in(store, 'readwrite')).delete(key.toJS));

  /// All whose name starts with [folder] and a slash, which `0` comes after.
  Future<void> deleteFolder(String store, String folder) async => _done(
    (await _in(store, 'readwrite')).delete(
      web.IDBKeyRange.bound('$folder/'.toJS, '${folder}0'.toJS, false, true),
    ),
  );
}

class _WebStorage implements Storage {
  final _db = BrowserDatabase.instance;

  @override
  Future<String?> read(String name) async =>
      (await _db.get(BrowserDatabase.documents, name) as JSString?)?.toDart;

  @override
  Future<void> write(String name, String contents) =>
      _db.put(BrowserDatabase.documents, name, contents.toJS);

  @override
  Future<void> delete(String name) =>
      _db.delete(BrowserDatabase.documents, name);
}
