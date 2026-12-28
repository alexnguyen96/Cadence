import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Stops a transfer that is under way.
class Cancel {
  final _asked = Completer<void>();
  bool get isCancelled => _asked.isCompleted;

  /// Completes when it is called.
  Future<void> get asked => _asked.future;
  void call() {
    if (!isCancelled) _asked.complete();
  }
}

class Cancelled implements Exception {
  const Cancelled();
}

/// Files kept on the device, by name. A name starting with `covers/` may be
/// cleared by the system when space runs out.
abstract interface class LocalFiles {
  Future<bool> has(String name);
  Future<Uint8List?> read(String name);
  Future<void> put(String name, Uint8List bytes);
  Future<void> remove(String name);

  /// Removes all of a folder.
  Future<void> clear(String folder);

  /// The bytes in a folder, or null where only reading all of it would tell.
  Future<int?> size(String folder);

  /// Saves [url] as [name] and returns its size. A file is only there once all
  /// of it is.
  Future<int> fetch(
    String name,
    http.Client client,
    Uri url,
    Map<String, String> headers, {
    void Function(int got, int total)? onProgress,
    Cancel? cancel,
  });

  /// An address the player can open.
  Future<String> url(String name);

  /// Its path, or null in a browser.
  Future<String?> path(String name);
}

class MemoryFiles implements LocalFiles {
  final blobs = <String, Uint8List>{};
  @override
  Future<bool> has(String name) async => blobs.containsKey(name);
  @override
  Future<Uint8List?> read(String name) async => blobs[name];
  @override
  Future<void> put(String name, Uint8List bytes) async => blobs[name] = bytes;
  @override
  Future<void> remove(String name) async => blobs.remove(name);
  @override
  Future<void> clear(String folder) async =>
      blobs.removeWhere((name, _) => name.startsWith('$folder/'));
  @override
  Future<int?> size(String folder) async => blobs.entries
      .where((e) => e.key.startsWith('$folder/'))
      .fold<int>(0, (n, e) => n + e.value.length);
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
    blobs[name] = bytes;
    return bytes.length;
  }

  @override
  Future<String> url(String name) async => 'memory:$name';
  @override
  Future<String?> path(String name) async => null;
}

/// Podcasts lead through one address after another that counts the listeners,
/// often more than the five that are followed by themselves.
const manyRedirects = 20;

/// Sends a request and checks the answer before its body is read.
Future<http.StreamedResponse> open(
  http.Client client,
  Uri url,
  Map<String, String> headers,
) async {
  final request = http.Request('GET', url)
    ..maxRedirects = manyRedirects
    ..headers.addAll(headers);
  final response = await client.send(request);
  if (response.statusCode ~/ 100 != 2) {
    await response.stream.listen(null).cancel();
    throw http.ClientException('The server answered ${response.statusCode}');
  }
  return response;
}

/// The whole body, in memory.
Future<Uint8List> gather(
  http.Client client,
  Uri url,
  Map<String, String> headers,
  void Function(int got, int total)? onProgress,
  Cancel? cancel,
) async {
  final response = await open(client, url, headers);
  final out = BytesBuilder(copy: false);
  await for (final part in response.stream) {
    if (cancel?.isCancelled ?? false) throw const Cancelled();
    out.add(part);
    onProgress?.call(out.length, response.contentLength ?? 0);
  }
  return out.takeBytes();
}
