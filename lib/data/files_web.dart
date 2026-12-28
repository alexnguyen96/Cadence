import 'dart:js_interop';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'files_base.dart';
import 'storage_web.dart';

LocalFiles createFiles() => _BrowserFiles();

/// Browsers have no paths.
Iterable<Uint8List> piecesOf(String path) => throw UnsupportedError(path);

class _BrowserFiles implements LocalFiles {
  final _db = BrowserDatabase.instance;
  final _urls = <String, String>{};

  @override
  Future<bool> has(String name) async =>
      await _db.count(BrowserDatabase.files, name) > 0;

  @override
  Future<Uint8List?> read(String name) async =>
      (await _db.get(BrowserDatabase.files, name) as JSUint8Array?)?.toDart;

  @override
  Future<void> put(String name, Uint8List bytes) =>
      _db.put(BrowserDatabase.files, name, bytes.toJS);

  @override
  Future<void> remove(String name) {
    final url = _urls.remove(name);
    if (url != null) web.URL.revokeObjectURL(url);
    return _db.delete(BrowserDatabase.files, name);
  }

  @override
  Future<void> clear(String folder) async {
    _urls.removeWhere((name, url) {
      final gone = name.startsWith('$folder/');
      if (gone) web.URL.revokeObjectURL(url);
      return gone;
    });
    await _db.deleteFolder(BrowserDatabase.files, folder);
  }

  @override
  Future<int?> size(String folder) async => null;

  @override
  Future<int> fetch(
    String name,
    http.Client client,
    Uri url,
    Map<String, String> headers, {
    void Function(int got, int total)? onProgress,
    Cancel? cancel,
  }) async {
    final bytes = await gather(client, url, headers, onProgress, cancel);
    await put(name, bytes);
    return bytes.length;
  }

  @override
  Future<String> url(String name) async {
    final known = _urls[name];
    if (known != null) return known;
    final bytes = await read(name);
    if (bytes == null) throw StateError('$name is not on this device');
    final blob = web.Blob([bytes.toJS].toJS);
    return _urls[name] = web.URL.createObjectURL(blob);
  }

  @override
  Future<String?> path(String name) async => null;
}
