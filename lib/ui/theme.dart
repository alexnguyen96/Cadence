import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The system's font on Apple devices, Inter elsewhere.
String? get uiFont =>
    !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)
    ? null
    : 'Inter';

/// Only for the titles of the tabs; everything else is set in [uiFont].
const serif = 'Cadence Display';

/// Where a window has a mouse and keys, or any size at all: the Mac and the web.
/// Cadence takes the shape that fits there; elsewhere it looks like Books.
bool get onDesk => kIsWeb || defaultTargetPlatform == TargetPlatform.macOS;

/// How the app is laid out around its pages.
enum Room {
  /// Tabs at the bottom, as on a phone.
  tabs,

  /// The tabs as a narrow column at the side.
  rail,

  /// A column with everything there is to go to.
  sidebar;

  static Room of(Size window) => onDesk
      ? window.width >= 1080
            ? sidebar
            : window.width >= 640
            ? rail
            : tabs
      : window.width >= 820
      ? sidebar
      : tabs;
}

/// Tells pages what stands around them.
class Shell extends InheritedWidget {
  const Shell({super.key, required this.room, required super.child});
  final Room room;
  @override
  bool updateShouldNotify(Shell oldWidget) => room != oldWidget.room;
}

/// The few colours there are. Books uses ink on paper and nothing else.
class Palette {
  const Palette({
    required this.dark,
    required this.paper,
    required this.card,
    required this.ink,
    required this.dim,
    required this.fill,
    required this.hair,
    this.eink = false,
  });

  final bool dark;

  /// Lines instead of tints, which e-ink can only do with dots.
  final bool eink;
  final Color paper;

  /// What lies on the paper: sheets, menus and groups of settings.
  final Color card;
  final Color ink;

  /// For what matters less.
  final Color dim;

  /// Behind buttons and fields.
  final Color fill;
  final Color hair;

  static const light = Palette(
    dark: false,
    paper: Color(0xffffffff),
    card: Color(0xffffffff),
    ink: Color(0xff000000),
    dim: Color(0xff75757a),
    fill: Color(0xffefeff0),
    hair: Color(0x2e3c3c43),
  );
  static const night = Palette(
    dark: true,
    paper: Color(0xff000000),
    card: Color(0xff1c1c1e),
    ink: Color(0xffffffff),
    dim: Color(0xff98989e),
    fill: Color(0xff242426),
    hair: Color(0x5c545458),
  );

  static const ink16 = Palette(
    dark: false,
    paper: Color(0xffffffff),
    card: Color(0xffffffff),
    ink: Color(0xff000000),
    dim: Color(0xff333333),
    fill: Color(0xffffffff),
    hair: Color(0xff000000),
    eink: true,
  );

  /// The same the other way round, for a black player.
  static const night16 = Palette(
    dark: true,
    paper: Color(0xff000000),
    card: Color(0xff000000),
    ink: Color(0xffffffff),
    dim: Color(0xffcccccc),
    fill: Color(0xff000000),
    hair: Color(0xffffffff),
    eink: true,
  );

  /// Around what has a tint elsewhere.
  BoxBorder? get edge => eink ? Border.all(color: ink) : null;

  static Palette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Tinted>()?.palette ??
      _for(CupertinoTheme.brightnessOf(context), context.isEink);

  static Palette _for(Brightness b, bool eink) =>
      b == Brightness.dark ? (eink ? night16 : night) : (eink ? ink16 : light);
}

/// Colours of its own for what is shared with other places.
class Tinted extends InheritedWidget {
  Tinted(this.palette, {super.key, required Widget child})
    : super(
        child: CupertinoTheme(
          data: themeOf(
            palette.dark ? Brightness.dark : Brightness.light,
            eink: palette.eink,
          ),
          child: child,
        ),
      );
  final Palette palette;
  @override
  bool updateShouldNotify(Tinted oldWidget) => palette != oldWidget.palette;
}

/// Tells everything below that it is drawn on an e-ink screen.
class Eink extends InheritedWidget {
  const Eink({super.key, required this.on, required super.child});
  final bool on;
  @override
  bool updateShouldNotify(Eink oldWidget) => on != oldWidget.on;
}

const red = Color(0xffe0352b);

CupertinoThemeData themeOf(Brightness brightness, {bool eink = false}) {
  final p = Palette._for(brightness, eink);
  final text = TextStyle(
    inherit: false,
    fontFamily: uiFont ?? 'CupertinoSystemText',
    fontSize: 17,
    letterSpacing: uiFont == null ? -.41 : -.2,
    color: p.ink,
    decoration: TextDecoration.none,
  );
  final pressed = text.copyWith(fontWeight: FontWeight.w500);
  return CupertinoThemeData(
    brightness: brightness,
    primaryColor: p.ink,
    primaryContrastingColor: p.paper,
    scaffoldBackgroundColor: p.paper,
    barBackgroundColor: eink ? p.paper : p.paper.withValues(alpha: .86),
    textTheme: CupertinoTextThemeData(
      primaryColor: p.ink,
      textStyle: text,
      actionTextStyle: pressed,
      navActionTextStyle: pressed,
      navTitleTextStyle: text.copyWith(fontWeight: FontWeight.w600),
      navLargeTitleTextStyle: text.copyWith(
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -.3,
      ),
      tabLabelTextStyle: text.copyWith(fontSize: 10, letterSpacing: -.1),
    ),
  );
}

/// The clock and the rest around the app, to be read on a page that is
/// [brightness].
SystemUiOverlayStyle barsOn(Brightness brightness) =>
    (brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark)
        .copyWith(
          statusBarColor: const Color(0x00000000),
          systemNavigationBarColor: const Color(0x00000000),
        );

/// Text in the app's few sizes.
extension Type on BuildContext {
  Palette get colors => Palette.of(this);

  /// Nothing moves here, and there are two colours.
  bool get isEink => dependOnInheritedWidgetOfExactType<Eink>()?.on ?? false;
  TextStyle get _base => CupertinoTheme.of(this).textTheme.textStyle;

  TextStyle get body => _base;
  TextStyle get strong => _base.copyWith(fontWeight: FontWeight.w600);

  /// Whatever can be pressed or chosen: rows, buttons, menus and tiles.
  TextStyle get label => _base.copyWith(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    letterSpacing: -.2,
  );
  TextStyle get small => _base.copyWith(fontSize: 15, letterSpacing: -.2);
  TextStyle get note =>
      _base.copyWith(fontSize: 13, letterSpacing: -.08, color: colors.dim);
  TextStyle get section => _base.copyWith(
    fontSize: 21,
    fontWeight: FontWeight.w700,
    letterSpacing: -.4,
  );
  TextStyle get headline => _base.copyWith(
    fontSize: 27,
    fontWeight: FontWeight.w700,
    letterSpacing: -.5,
    height: 1.15,
  );

  /// More than a phone's width. Within the tabs this is the page's own.
  bool get isWide => MediaQuery.sizeOf(this).width >= (onDesk ? 640 : 820);

  /// What stands around this page.
  Room get room =>
      dependOnInheritedWidgetOfExactType<Shell>()?.room ?? Room.tabs;
}

/// How well [a] reads on [b], as WCAG counts it: from 1 to 21.
double contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

const _white = Color(0xffffffff), _black = Color(0xff000000);

/// Black or white, whichever reads better on [ground].
Color inkOn(Color ground) =>
    contrast(_white, ground) >= contrast(_black, ground) ? _white : _black;

/// [ground] itself, or as much darker or lighter as it takes for white or
/// black to read well on it. Seven to one is the stricter of WCAG's two marks,
/// and leaves room for quieter texts above the other, 4.5.
///
/// With [apart], what has the colour of [ground] can be told from the result
/// by that much contrast.
Color readable(Color ground, {double apart = 1}) {
  final hsl = HSLColor.fromColor(ground);
  (double, Color)? dark, light;
  for (var by = 0.0; by <= 1 && (dark == null || light == null); by += .01) {
    for (final way in [-1, 1]) {
      final l = (hsl.lightness + way * by).clamp(0.0, 1.0);
      final c = hsl.withLightness(l).toColor();
      if (contrast(c, ground) < apart) continue;
      if (contrast(_white, c) >= 7) dark ??= (by, c);
      if (contrast(_black, c) >= 7) light ??= (by, c);
    }
  }
  if (dark == null || light == null) return (dark ?? light)?.$2 ?? _black;
  // Where both are as near, white on dark looks more like the cover.
  return dark.$1 <= light.$1 * 1.4 ? dark.$2 : light.$2;
}

/// [ink] mixed into [ground], as little as can still be read.
Color quiet(Color ink, Color ground, [double least = .62]) {
  for (var t = least; t < 1; t += .03) {
    final c = Color.lerp(ground, ink, t)!;
    if (contrast(c, ground) >= 4.5) return c;
  }
  return ink;
}
