import 'package:web/web.dart' as web;

import 'storage_base.dart';

/// Only used by the browser preview.
Storage createStorage() => _WebStorage();

class _WebStorage implements Storage {
  @override
  Future<String?> read(String name) async =>
      web.window.localStorage.getItem('cadence.$name');

  @override
  Future<void> write(String name, String contents) async =>
      web.window.localStorage.setItem('cadence.$name', contents);

  @override
  Future<void> delete(String name) async =>
      web.window.localStorage.removeItem('cadence.$name');
}
