import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'files_base.dart';
import 'transfers.dart';

LocalFiles createFiles() => _DiskFiles();

/// A file in pieces, for a background isolate.
Iterable<Uint8List> piecesOf(String path) sync* {
  final file = File(path).openSync();
  try {
    while (true) {
      final piece = file.readSync(1 << 18);
      if (piece.isEmpty) return;
      yield piece;
    }
  } finally {
    file.closeSync();
  }
}

class _DiskFiles implements LocalFiles {
  late final _support = getApplicationSupportDirectory();
  late final _cache = getApplicationCacheDirectory();

  Future<File> _file(String name) async {
    final root = await (name.startsWith('covers/') ? _cache : _support);
    final file = File('${root.path}/files/$name');
    await file.parent.create(recursive: true);
    return file;
  }

  @override
  Future<bool> has(String name) async => (await _file(name)).exists();

  @override
  Future<Uint8List?> read(String name) async {
    final file = await _file(name);
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<void> put(String name, Uint8List bytes) async {
    final file = await _file(name);
    final part = File('${file.path}.part');
    await part.writeAsBytes(bytes);
    await part.rename(file.path);
  }

  @override
  Future<void> remove(String name) async {
    final file = await _file(name);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> clear(String folder) async {
    final all = (await _file('$folder/x')).parent;
    if (await all.exists()) await all.delete(recursive: true);
  }

  @override
  Future<int?> size(String folder) async {
    final all = (await _file('$folder/x')).parent;
    var n = 0;
    await for (final f in all.list(recursive: true)) {
      // One may go while the others are counted.
      if (f is File) n += math.max(0, (await f.stat()).size);
    }
    return n;
  }

  @override
  Future<int> fetch(
    String name,
    http.Client client,
    Uri url,
    Map<String, String> headers, {
    void Function(int got, int total)? onProgress,
    Cancel? cancel,
  }) async {
    final file = await _file(name);
    if (Platform.isIOS || Platform.isAndroid) {
      return Transfers.instance.fetch(
        name,
        file,
        url,
        headers,
        onProgress: onProgress,
        cancel: cancel,
      );
    }
    final part = File('${file.path}.part');
    final response = await open(client, url, headers);
    final total = response.contentLength ?? 0;
    final sink = part.openWrite();
    var got = 0;
    try {
      await for (final bytes in response.stream) {
        if (cancel?.isCancelled ?? false) throw const Cancelled();
        sink.add(bytes);
        got += bytes.length;
        onProgress?.call(got, total);
        // Waits for the disk now and then, or a fast network fills the memory.
        if (got % (4 << 20) < bytes.length) await sink.flush();
      }
      await sink.close();
      if (total > 0 && got < total) {
        throw const HttpException('The connection ended early');
      }
    } catch (_) {
      await sink.close().catchError((Object _) {});
      if (await part.exists()) await part.delete();
      rethrow;
    }
    await part.rename(file.path);
    return got;
  }

  @override
  Future<String> url(String name) async =>
      Uri.file((await path(name))!).toString();

  @override
  Future<String?> path(String name) async => (await _file(name)).path;
}
