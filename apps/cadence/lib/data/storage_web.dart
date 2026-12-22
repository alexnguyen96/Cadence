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
      'cadence',
      web.LockOptions(ifAvailable: true),
      hold.toJS,
    );
  } catch (_) {
    // Old browsers cannot tell, and pages without HTTPS are not allowed to.
    return Future.value(true);
  }
  return mine.future;
}

/// Documents in IndexedDB. The simpler local storage ends at 5 MB, which years
/// of calendar events can fill.
class _WebStorage implements Storage {
  static const _store = 'documents';
  late final Future<web.IDBDatabase> _db = _open();

  static Future<web.IDBDatabase> _open() async {
    final request = web.window.indexedDB.open('cadence', 1);
    request.onupgradeneeded = ((web.Event _) {
      (request.result! as web.IDBDatabase).createObjectStore(_store);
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

  Future<web.IDBObjectStore> _in(String mode) async =>
      (await _db).transaction(_store.toJS, mode).objectStore(_store);

  @override
  Future<String?> read(String name) async {
    final value = await _done((await _in('readonly')).get(name.toJS));
    return (value as JSString?)?.toDart;
  }

  @override
  Future<void> write(String name, String contents) async =>
      _done((await _in('readwrite')).put(contents.toJS, name.toJS));

  @override
  Future<void> delete(String name) async =>
      _done((await _in('readwrite')).delete(name.toJS));
}
