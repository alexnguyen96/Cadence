import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/settings.dart';
import '../servers/server.dart';
import 'theme.dart';

/// The player's two colours. Whatever is on it is this ink, or less of it.
class PlayerColors {
  const PlayerColors(
    this.ground,
    this.ink, {
    this.blurred = false,
    this.eink = false,
    this.cover,
  });
  static const night = PlayerColors(Color(0xff000000), Color(0xffffffff));
  final Color ground;
  final Color ink;

  /// The cover lies out of focus behind it.
  final bool blurred;

  /// E-ink has few greys, and shows the light ones as dots.
  final bool eink;

  /// The colour of the cover itself, once it is known.
  final Color? cover;

  Color get dim => blurred
      ? ink.withValues(alpha: .8)
      : quiet(ink, ground, eink ? .85 : .62);
  Color get faint => ink.withValues(alpha: eink ? 1 : .16);
  bool get dark => ink.computeLuminance() > .5;

  /// For what is drawn elsewhere too.
  Palette get palette => Palette(
    dark: dark,
    paper: ground,
    card: ground,
    ink: ink,
    dim: dim,
    fill: Color.alphaBlend(ink.withValues(alpha: eink ? 0 : .12), ground),
    hair: faint,
    eink: eink,
  );

  static PlayerColors of(PlayerLook look, Palette app, Color? cover) {
    const white = Color(0xffffffff), black = Color(0xff000000);
    switch (look) {
      case PlayerLook.match:
        return PlayerColors(app.paper, app.ink, cover: cover);
      case PlayerLook.white:
        return PlayerColors(white, black, cover: cover);
      case PlayerLook.black:
        return PlayerColors(black, white, cover: cover);
      case PlayerLook.cover:
        if (cover == null) return PlayerColors(app.paper, app.ink);
        // Not the very same colour, or nobody could tell where a cover ends.
        final ground = readable(cover, apart: 1.7);
        return PlayerColors(ground, inkOn(ground), cover: cover);
      case PlayerLook.blurred:
        return PlayerColors(
          cover == null
              ? const Color(0xff3a3a3c)
              : Color.lerp(cover, black, .62)!,
          white,
          blurred: true,
          cover: cover,
        );
    }
  }
}

/// Finds the player's colours for a cover, and fades from the last ones.
class PlayerPaint extends StatefulWidget {
  const PlayerPaint({
    super.key,
    required this.cover,
    required this.builder,
    this.look,
  });
  final CoverSource? cover;
  final Widget Function(BuildContext context, PlayerColors colors) builder;

  /// Instead of the one from the settings, to show what it looks like.
  final PlayerLook? look;

  @override
  State<PlayerPaint> createState() => _PlayerPaintState();
}

class _PlayerPaintState extends State<PlayerPaint> {
  Color? _color;
  CoverSource? _of;
  StreamSubscription<String>? _wait;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _find();
  }

  @override
  void dispose() {
    unawaited(_wait?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(PlayerPaint oldWidget) {
    super.didUpdateWidget(oldWidget);
    _find();
  }

  Future<void> _find() async {
    final cover = widget.cover;
    if (cover == _of) return;
    _of = cover;
    final covers = App.of(context).covers;
    // At once, or a player that opens would change its colour on the way.
    if (cover != null && covers.known.containsKey(cover.key)) {
      _color = covers.known[cover.key];
      return;
    }
    final c = cover == null ? null : await covers.color(cover);
    if (!mounted || _of != cover) return;
    setState(() => _color = c);
    if (c != null || cover == null) return;
    // Its picture may still come.
    _wait ??= covers.came.listen((key) {
      if (key != _of?.key || _color != null) return;
      _of = null;
      _find();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final look = widget.look ?? (s.paper ? s.look.onPaper : s.look);
        final to = PlayerColors.of(look, context.colors, _color);
        if (s.paper) {
          return widget.builder(
            context,
            PlayerColors(to.ground, to.ink, eink: true),
          );
        }
        return TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: to.ground),
          duration: const Duration(milliseconds: 350),
          builder: (context, ground, _) => widget.builder(
            context,
            PlayerColors(ground!, to.ink, blurred: to.blurred, cover: to.cover),
          ),
        );
      },
    );
  }
}

/// The ground itself, with the cover in it when the look asks for that.
class PlayerGround extends StatelessWidget {
  const PlayerGround({
    super.key,
    required this.colors,
    required this.cover,
    required this.child,
  });
  final PlayerColors colors;
  final CoverSource? cover;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: colors.ground,
    child: !colors.blurred || cover == null
        ? child
        : Stack(
            children: [
              Positioned.fill(child: Haze(cover!)),
              child,
            ],
          ),
  );
}

/// A cover out of focus. It is blurred once and kept as a small picture, as
/// doing it again for every step of a moving player makes the player stutter.
class Haze extends StatefulWidget {
  const Haze(this.cover, {super.key});
  final CoverSource cover;
  @override
  State<Haze> createState() => _HazeState();
}

class _HazeState extends State<Haze> {
  static const _size = 96.0;

  /// The last ones, for the player that opens next and rows that come back.
  static final _kept = <CoverSource, ui.Image>{};

  ui.Image? _image;
  CoverSource? _of;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_find());
  }

  @override
  void didUpdateWidget(Haze oldWidget) {
    super.didUpdateWidget(oldWidget);
    unawaited(_find());
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  void _show(ui.Image image) {
    _image?.dispose();
    _image = image.clone();
  }

  Future<void> _find() async {
    final cover = widget.cover;
    if (cover == _of) return;
    _of = cover;
    if (_kept.remove(cover) case final image?) {
      _kept[cover] = image;
      return _show(image);
    }
    try {
      final bytes = await App.of(context).covers.bytes(cover);
      if (bytes == null) return;
      final image = await _blur(bytes);
      _kept.remove(cover)?.dispose();
      _kept[cover] = image;
      if (_kept.length > 24) _kept.remove(_kept.keys.first)?.dispose();
      if (mounted && _of == cover) setState(() => _show(image));
    } catch (_) {
      // The ground alone will do.
    }
  }

  static Future<ui.Image> _blur(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: _size.round(),
    );
    final sharp = (await codec.getNextFrame()).image;
    codec.dispose();
    const all = Rect.fromLTWH(0, 0, _size, _size);
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..clipRect(all)
      ..drawImageRect(
        sharp,
        // The middle, if it is not square.
        Alignment.center.inscribe(
          Size.square(sharp.width < sharp.height ? _size : sharp.height * 1.0),
          Rect.fromLTWH(0, 0, sharp.width * 1.0, sharp.height * 1.0),
        ),
        all,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: _size * .045,
            sigmaY: _size * .045,
            tileMode: TileMode.clamp,
          ),
      )
      // Even a white cover is dark enough for white then.
      ..drawColor(const Color(0x9e000000), BlendMode.srcATop);
    final picture = recorder.endRecording();
    final image = await picture.toImage(_size.round(), _size.round());
    picture.dispose();
    sharp.dispose();
    return image;
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Transform.scale(
      scale: 1.4,
      child: RawImage(
        image: _image,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    ),
  );
}
