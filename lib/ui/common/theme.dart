import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/device.dart';
import 'paper.dart';

/// Cadence's palette. See docs/design-system.md.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.canvas,
    required this.surface,
    required this.tint,
    required this.ink,
    required this.onInk,
    required this.body,
    required this.faint,
    required this.line,
    required this.accent,
    required this.danger,
  });

  /// Page background.
  final Color canvas;

  /// Cards, sheets and inputs.
  final Color surface;

  /// Icon tiles and quiet fills.
  final Color tint;

  /// Text, rules and filled buttons.
  final Color ink;
  final Color onInk;

  /// Secondary text.
  final Color body;

  /// The light half of a heading. Never carries meaning on its own.
  final Color faint;
  final Color line;
  final Color accent;

  /// Overdue dates, errors and deletion. Independent of the accent.
  final Color danger;

  /// On white every text colour here has a contrast of at least 4.5 to 1.
  static const light = Palette(
    canvas: Color(0xFFFCFCFC),
    surface: Color(0xFFFFFFFF),
    tint: Color(0xFFF5F5FA),
    ink: Color(0xFF24242A),
    onInk: Color(0xFFFFFFFF),
    body: Color(0xFF53545B),
    faint: Color(0xFF6E6F77),
    line: Color(0xFFDCDCE2),
    accent: Color(0xFFA4473C),
    danger: Color(0xFFC0392B),
  );

  static const dark = Palette(
    canvas: Color(0xFF0D0D0F),
    surface: Color(0xFF161619),
    tint: Color(0xFF212126),
    ink: Color(0xFFF3F3F5),
    onInk: Color(0xFF121214),
    body: Color(0xFFA6A7AE),
    faint: Color(0xFF6C6C75),
    line: Color(0xFF2B2B31),
    accent: Color(0xFFE48A7E),
    danger: Color(0xFFFF7A6B),
  );

  /// E-ink shows 16 greys at best and two in its fast modes. Everything that
  /// matters is black, and the few greys fall on a level the screen has.
  static const paper = Palette(
    canvas: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    tint: Color(0xFFDDDDDD),
    ink: Color(0xFF000000),
    onInk: Color(0xFFFFFFFF),
    body: Color(0xFF111111),
    faint: Color(0xFF555555),
    line: Color(0xFF666666),
    accent: Color(0xFF000000),
    danger: Color(0xFF000000),
  );

  /// With Increase Contrast on, the decorative greys become readable text.
  Palette get highContrast => copyWith(faint: body, line: body);

  @override
  Palette copyWith({Color? accent, Color? faint, Color? line}) => Palette(
    canvas: canvas,
    surface: surface,
    tint: tint,
    ink: ink,
    onInk: onInk,
    body: body,
    faint: faint ?? this.faint,
    line: line ?? this.line,
    accent: accent ?? this.accent,
    danger: danger,
  );

  @override
  Palette lerp(Palette? other, double t) => other == null
      ? this
      : Palette(
          canvas: Color.lerp(canvas, other.canvas, t)!,
          surface: Color.lerp(surface, other.surface, t)!,
          tint: Color.lerp(tint, other.tint, t)!,
          ink: Color.lerp(ink, other.ink, t)!,
          onInk: Color.lerp(onInk, other.onInk, t)!,
          body: Color.lerp(body, other.body, t)!,
          faint: Color.lerp(faint, other.faint, t)!,
          line: Color.lerp(line, other.line, t)!,
          accent: Color.lerp(accent, other.accent, t)!,
          danger: Color.lerp(danger, other.danger, t)!,
        );
}

/// Accent pairs the user can choose from: light theme, dark theme.
const accents = <String, (String, Color, Color)>{
  'brick': ('Brick', Color(0xFFA4473C), Color(0xFFE48A7E)),
  'cobalt': ('Cobalt', Color(0xFF2F5BB7), Color(0xFF8FB2FF)),
  'forest': ('Forest', Color(0xFF2E6B45), Color(0xFF7FCB9A)),
  'plum': ('Plum', Color(0xFF7A3E86), Color(0xFFD59BE0)),
  'ochre': ('Ochre', Color(0xFF8A5A00), Color(0xFFE5B65C)),
  'graphite': ('Graphite', Color(0xFF24242A), Color(0xFFF3F3F5)),
};

/// Priority colours keep their meaning in every theme. Index 0 is unused.
const _priorityLight = [0, 0xFFCF3F34, 0xFFB25C00, 0xFF2F6BD8, 0xFF74757C];
const _priorityDark = [0, 0xFFFF7A6B, 0xFFFFA94D, 0xFF7FA9FF, 0xFF7D7D86];

/// What a word means that Quick Add understood: light theme, dark theme.
/// Priorities, projects and labels bring a color of their own.
abstract final class Marks {
  static const date = (0xFF2E6B45, 0xFF7FCB9A);
  static const reminder = (0xFF7A3E86, 0xFFD59BE0);
  static const deadline = (0xFFA8325E, 0xFFF08CB0);
  static const person = (0xFF0B6B7F, 0xFF6CC7DA);
  static const other = (0xFF53545B, 0xFFA6A7AE);

  /// How strongly the ground behind such a word is colored.
  static const tint = .14;
}

/// [color] as a text on a pale tone of itself, moved towards [Palette.ink] as
/// far as it takes to read it. Many project colors are too light for text.
Color readable(Color color, Palette c) {
  final ground = Color.alphaBlend(
    color.withValues(alpha: Marks.tint),
    c.surface,
  ).computeLuminance();
  for (var t = 0.0; t < 1; t += .05) {
    final text = Color.lerp(color, c.ink, t)!;
    final a = text.computeLuminance() + .05;
    final b = ground + .05;
    if ((a > b ? a / b : b / a) >= 4.5) return text;
  }
  return c.ink;
}

/// Corners of everything that can be pressed or typed in. Cards stay square.
abstract final class Corners {
  /// Icon buttons and text buttons.
  static const small = BorderRadius.all(Radius.circular(8));

  /// Block buttons, chips and text fields.
  static const large = BorderRadius.all(Radius.circular(10));
}

abstract final class Motion {
  static const curve = Curves.easeOutCubic;

  /// How far a button shrinks under the finger, and its slightly springy way
  /// back. Both match Todoist's own buttons.
  static const pressScale = .97;
  static const pressCurve = Cubic(.02, 1.505, .745, 1.235);
  static const press = Duration(milliseconds: 120);
  static const state = Duration(milliseconds: 180);
  static const move = Duration(milliseconds: 240);

  /// Zero while the system asks for reduced motion.
  static Duration of(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
}

/// Shrinks its child a little while [down].
class PressScale extends StatelessWidget {
  const PressScale({super.key, required this.down, required this.child});
  final bool down;
  final Widget child;

  /// For the buttons that take their look from the theme.
  static Widget builder(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => PressScale(
    down: states.contains(WidgetState.pressed),
    child: child ?? const SizedBox(),
  );

  @override
  Widget build(BuildContext context) => AnimatedScale(
    // With Reduce Motion only the fill changes.
    scale: down && !MediaQuery.disableAnimationsOf(context)
        ? Motion.pressScale
        : 1,
    duration: Motion.of(context, Motion.state),
    curve: Motion.pressCurve,
    child: child,
  );
}

extension InkContext on BuildContext {
  Palette get ink => Theme.of(this).extension<Palette>()!;
  TextTheme get type => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// The resting fill of secondary buttons.
  Color get quietFill => ink.ink.withValues(alpha: isDark ? .14 : .05);
  Color priorityColor(int priority) =>
      shade((isDark ? _priorityDark : _priorityLight)[priority.clamp(1, 4)]);

  /// One of [Marks].
  Color mark((int, int) pair) => shade(isDark ? pair.$2 : pair.$1);
}

/// A color the user or a service chose. E-ink shows it as black.
Color shade(int argb) => Paper.isOn ? Palette.paper.ink : Color(argb);

/// Ships with iOS and macOS. Android and browsers show Roboto.
const _font = 'Avenir Next';
const _fallback = ['Roboto', 'sans-serif'];

ThemeData cadenceTheme(
  Brightness brightness, {
  String accent = 'brick',
  bool highContrast = false,
}) {
  final dark = brightness == Brightness.dark;
  final pair = accents[accent] ?? accents['brick']!;
  var c = (dark ? Palette.dark : Palette.light).copyWith(
    accent: dark ? pair.$3 : pair.$2,
  );
  if (highContrast) c = c.highContrast;
  final paper = Paper.isOn;
  if (paper) c = Palette.paper;

  // Avenir Next is slim, and dark letters on white look slimmer still. Thin
  // letters break up on e-ink. Weights below this one go up a step.
  final firm = paper
      ? 600
      : !dark && (Device.isIPhone || Device.isMac)
      ? 500
      : 0;
  TextStyle style(double size, FontWeight weight, Color color, double height) =>
      TextStyle(
        // The themes below use these styles directly, and a style without a
        // font would show the one of the system.
        fontFamily: _font,
        fontFamilyFallback: _fallback,
        fontSize: paper && size < 16 ? size + 1 : size,
        fontWeight: weight.value < firm
            ? FontWeight.values[weight.value ~/ 100]
            : weight,
        color: color,
        height: height,
        letterSpacing: size >= 24 ? -0.4 : 0,
      );
  final text = TextTheme(
    displayLarge: style(68, FontWeight.w300, c.ink, 1).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      letterSpacing: -2,
    ),
    headlineLarge: style(28, FontWeight.w700, c.ink, 1.2),
    headlineMedium: style(22, FontWeight.w700, c.ink, 1.25),
    titleLarge: style(18, FontWeight.w600, c.ink, 1.3),
    titleMedium: style(16, FontWeight.w600, c.ink, 1.35),
    titleSmall: style(14, FontWeight.w600, c.ink, 1.35),
    bodyLarge: style(16, FontWeight.w400, c.ink, 1.4),
    bodyMedium: style(15, FontWeight.w400, c.ink, 1.4),
    bodySmall: style(13, FontWeight.w400, c.body, 1.4),
    labelLarge: style(15, FontWeight.w600, c.ink, 1.3),
    labelMedium: style(13, FontWeight.w500, c.body, 1.3),
    labelSmall: style(11, FontWeight.w500, c.body, 1.25),
  );

  const large = RoundedRectangleBorder(borderRadius: Corners.large);
  const small = RoundedRectangleBorder(borderRadius: Corners.small);
  OutlineInputBorder outline(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: Corners.large,
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    brightness: brightness,
    fontFamily: _font,
    fontFamilyFallback: _fallback,
    textTheme: text,
    scaffoldBackgroundColor: c.canvas,
    canvasColor: c.surface,
    dividerTheme: DividerThemeData(color: c.line, space: 1, thickness: 1),
    splashFactory: NoSplash.splashFactory,
    // On e-ink the answer to a tap is its result.
    highlightColor: paper ? Colors.transparent : c.tint,
    extensions: [c],
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.ink,
      onPrimary: c.onInk,
      secondary: c.accent,
      onSecondary: c.onInk,
      error: c.danger,
      onError: c.onInk,
      surface: c.surface,
      onSurface: c.ink,
      onSurfaceVariant: c.body,
      outline: c.line,
      outlineVariant: c.line,
      surfaceContainerHighest: c.tint,
    ),
    iconTheme: IconThemeData(color: c.ink, size: 20),
    appBarTheme: AppBarTheme(
      backgroundColor: c.canvas,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleMedium,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      // A grey page behind a sheet would leave a ghost on e-ink.
      modalBarrierColor: paper
          ? Colors.transparent
          : Colors.black.withValues(alpha: dark ? .6 : .35),
      constraints: const BoxConstraints(maxWidth: 600),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
        side: paper ? BorderSide(color: c.ink, width: 2) : BorderSide.none,
      ),
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        side: paper ? BorderSide(color: c.ink, width: 2) : BorderSide.none,
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium?.copyWith(color: c.body),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      hintStyle: text.bodyMedium?.copyWith(color: c.body),
      labelStyle: text.bodyMedium?.copyWith(color: c.body),
      errorMaxLines: 4,
      enabledBorder: outline(c.line),
      disabledBorder: outline(c.line),
      border: outline(c.line),
      focusedBorder: outline(c.ink, 1.5),
      errorBorder: outline(c.danger),
      focusedErrorBorder: outline(c.danger, 1.5),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: c.onInk),
      actionTextColor: paper
          ? c.onInk
          : dark
          ? pair.$2
          : pair.$3,
      behavior: SnackBarBehavior.floating,
      // Clear of the rise in the line above the tabs.
      insetPadding: const EdgeInsets.fromLTRB(15, 5, 15, 16),
      shape: large,
      elevation: 0,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.onInk : c.body,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.ink : c.tint,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.ink : c.body,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accent,
        overlayColor: c.ink,
        textStyle: text.labelLarge,
        shape: small,
        minimumSize: const Size(44, 44),
        foregroundBuilder: PressScale.builder,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: small,
        minimumSize: const Size(44, 44),
      ).copyWith(foregroundBuilder: PressScale.builder),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.accent,
      selectionColor: c.accent.withValues(alpha: .25),
      selectionHandleColor: c.accent,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.ink,
      linearTrackColor: c.line,
    ),
  );
}
