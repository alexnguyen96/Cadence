import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'storage_base.dart';

Storage createStorage() => _FileStorage();

/// The system never runs the app twice.
Future<bool> claimStorage() async => true;

class _FileStorage implements Storage {
  Future<void> _tail = Future.value();

  late final _folder = _open();

  static Future<Directory> _open() async {
    final dir = await getApplicationSupportDirectory();
    if (!dir.existsSync()) await dir.create(recursive: true);
    if (Platform.isMacOS) {
      // The sign-ins are here too, so nobody else on this Mac may look inside.
      try {
        await Process.run('/bin/chmod', ['700', dir.path]);
      } on ProcessException {
        // The folder around it is closed to others anyway.
      }
    }
    return dir;
  }

  Future<File> _file(String name) async =>
      File('${(await _folder).path}/$name.json');

  @override
  Future<String?> read(String name) async {
    final file = await _file(name);
    return file.existsSync() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String name, String contents) => _queued(() async {
    final file = await _file(name);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(contents, flush: true);
    await temp.rename(file.path);
  });

  @override
  Future<void> delete(String name) => _queued(() async {
    final file = await _file(name);
    if (file.existsSync()) await file.delete();
  });

  /// One after the other: two writes at once would race on the temporary file.
  Future<void> _queued(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return next;
  }
}
