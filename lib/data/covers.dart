import 'dart:async';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;

import '../servers/api.dart';
import '../servers/server.dart';
import '../servers/through.dart';
import 'files.dart';

/// What was asked for is no picture, or there is none.
class NoCover implements Exception {
  const NoCover();
}

/// Covers, kept on the device after the first look, and their colours.
class Covers {
  Covers(this.client, this.files);
  final http.Client client;
  final LocalFiles files;

  /// How many are asked for at once, as in browsers. Some servers make each of
  /// them from a larger one, and give up when that is asked of them for fifty.
  static const _atOnce = 6;

  /// How long to wait before one that did not come is asked for again.
  static Duration pause(int misses) =>
      Duration(seconds: const [2, 10, 60][misses.clamp(0, 2)]);

  final _woken = StreamController<void>.broadcast();
  bool _rests = false;

  /// While nobody looks, nothing is tried.
  bool get rests => _rests;
  void rest() => _rests = true;

  /// Those that did not come are asked for at once.
  void tryAgain() {
    _rests = false;
    _woken.add(null);
  }

  Stream<void> get woken => _woken.stream;

  final _came = StreamController<String>.broadcast();

  /// The keys of those that have just arrived.
  Stream<String> get came => _came.stream;

  final _loading = <String, Future<Uint8List?>>{};
  final _colors = <String, Future<Color?>>{};

  static String nameOf(CoverSource s) => s.url.startsWith('file:')
      ? s.url.substring(5)
      : 'covers/${sha1.convert(s.key.codeUnits)}';

  Future<Uint8List?> bytes(CoverSource s) =>
      // The braces matter: a future handed back here would wait for itself.
      _loading[s.key] ??= _load(s).whenComplete(() {
        unawaited(_loading.remove(s.key));
      });

  Future<Uint8List?> _load(CoverSource s) async {
    final name = nameOf(s);
    final here = await files.read(name);
    if (here != null || s.url.startsWith('file:')) return here;
    final url = Uri.parse(s.url);
    final r = await _inTurn(url.host, () async {
      final headers = {...agentHeader, ...?await s.headers?.call()};
      return client
          .get(url, headers: headers)
          .timeout(const Duration(seconds: 30));
    });
    if (const [400, 404, 410].contains(r.statusCode)) return null;
    if (r.statusCode != 200 || r.bodyBytes.length < 64) {
      throw http.ClientException('No cover, but ${r.statusCode}', url);
    }
    if (_isWhole(r.bodyBytes)) await files.put(name, r.bodyBytes);
    unawaited(_colors.remove(s.key));
    _came.add(s.key);
    return r.bodyBytes;
  }

  /// A server that is still writing its smaller copy may hand out a part of it.
  static bool _isWhole(Uint8List b) {
    if (b[0] != 0xff || b[1] != 0xd8) return true;
    // Where a JPEG ends. Some have a few bytes after that.
    for (var i = b.length - 2; i > 1 && i > b.length - 4096; i--) {
      if (b[i] == 0xff && b[i + 1] == 0xd9) return true;
    }
    return false;
  }

  final _asking = <String, int>{};
  final _waiting = <String, List<Completer<void>>>{};

  Future<T> _inTurn<T>(String host, Future<T> Function() ask) async {
    final queue = _waiting[host] ??= [];
    if ((_asking[host] ?? 0) < _atOnce) {
      _asking[host] = (_asking[host] ?? 0) + 1;
    } else {
      final turn = Completer<void>();
      queue.add(turn);
      await turn.future;
    }
    try {
      return await ask();
    } finally {
      // The last one is what someone looks at now.
      if (queue.isNotEmpty) {
        queue.removeLast().complete();
      } else {
        _asking[host] = _asking[host]! - 1;
      }
    }
  }

  /// Forgets a file that turned out to be no picture, such as the page of a
  /// server that was starting.
  Future<void> drop(CoverSource s) async {
    if (!s.url.startsWith('file:')) await files.remove(nameOf(s));
  }

  /// The cover as a file, for the lock screen. Browsers get its address.
  Future<Uri?> file(CoverSource s) async {
    try {
      if (await bytes(s) == null) return null;
      final path = await files.path(nameOf(s));
      return path != null
          ? Uri.file(path)
          : s.headers == null
          ? Uri.parse(leadTo(s.url))
          : null;
    } on Exception {
      return null;
    }
  }

  /// The colours found so far, for what is drawn without waiting.
  final known = <String, Color?>{};

  /// The colour a cover is remembered by.
  Future<Color?> color(CoverSource s) => _colors[s.key] ??= () async {
    try {
      final b = await bytes(s);
      return b == null ? null : known[s.key] = await mainColor(b);
    } catch (_) {
      _colors.remove(s.key);
      return null;
    }
  }();
}

/// The colour most of a picture has, with a preference for real colours over
/// greys.
Future<Color?> mainColor(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: 48);
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData();
  image.dispose();
  codec.dispose();
  return data == null ? null : mainColorOf(data.buffer.asUint8List());
}

/// Of pixels in red, green, blue and alpha.
Color? mainColorOf(Uint8List p) {
  final weight = <int, double>{};
  final sums = <int, List<double>>{};
  for (var i = 0; i + 3 < p.length; i += 4) {
    if (p[i + 3] < 128) continue;
    final hsl = HSLColor.fromColor(
      Color.fromARGB(255, p[i], p[i + 1], p[i + 2]),
    );
    final grey =
        hsl.saturation < .15 || hsl.lightness < .08 || hsl.lightness > .94;
    // Alike colours count together: twelve hues in three shades, and greys.
    final key = grey
        ? -1 - (hsl.lightness * 4).floor()
        : (hsl.hue / 30).floor() * 3 + (hsl.lightness * 2.99).floor();
    final w = grey ? .35 : .6 + hsl.saturation;
    weight.update(key, (v) => v + w, ifAbsent: () => w);
    final s = sums[key] ??= [0, 0, 0, 0];
    s[0] += p[i];
    s[1] += p[i + 1];
    s[2] += p[i + 2];
    s[3] += 1;
  }
  if (weight.isEmpty) return null;
  final best = weight.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  final [r, g, b, n] = sums[best]!;
  return Color.fromARGB(255, (r / n).round(), (g / n).round(), (b / n).round());
}

/// Draws a cover from [Covers].
class CoverImage extends ImageProvider<CoverImage> {
  const CoverImage(this.covers, this.source);
  final Covers covers;
  final CoverSource source;

  @override
  Future<CoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CoverImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        scale: 1,
        codec: () async {
          final b = await covers.bytes(source);
          if (b == null) throw const NoCover();
          try {
            return await decode(await ui.ImmutableBuffer.fromUint8List(b));
          } catch (_) {
            await covers.drop(source);
            throw const NoCover();
          }
        }(),
      );

  @override
  bool operator ==(Object other) =>
      other is CoverImage && other.source == source;
  @override
  int get hashCode => source.hashCode;
}
