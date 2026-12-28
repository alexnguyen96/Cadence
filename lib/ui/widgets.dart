import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Tooltip;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../data/covers.dart';
import '../servers/server.dart';
import '../servers/through.dart';
import 'eink.dart';
import 'flight.dart';
import 'theme.dart';

part 'bar.dart';

/// Anything that can be pressed. Fades a little, as on iOS.
class Tap extends StatelessWidget {
  const Tap({
    super.key,
    required this.onTap,
    required this.child,
    this.label,
    this.padding = EdgeInsets.zero,
    this.onLongPress,
    this.minSize = 0,
    this.fades = true,
  });
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;

  /// For screen readers, when the child is a picture.
  final String? label;
  final EdgeInsets padding;
  final double minSize;

  /// Off for what lies over other things, which would shine through it.
  final bool fades;

  @override
  Widget build(BuildContext context) => Semantics(
    // Alone on a page it would lend its name to all of it.
    container: true,
    label: label,
    button: true,
    child: Hovers(
      on: onTap != null && !context.isEink,
      child: GestureDetector(
        // What a finger holds, a mouse presses with its other button.
        onSecondaryTap: onLongPress,
        behavior: HitTestBehavior.opaque,
        onTap: context.isEink ? onTap : null,
        onLongPress: context.isEink ? onLongPress : null,
        child: context.isEink
            ? _still
            : CupertinoButton(
                padding: padding,
                minimumSize: Size.square(minSize),
                pressedOpacity: fades ? .4 : 1,
                onPressed: onTap,
                onLongPress: onLongPress,
                child: child,
              ),
      ),
    ),
  );

  /// Without the fading, which e-ink shows as a stain.
  Widget get _still => ConstrainedBox(
    constraints: BoxConstraints(minWidth: minSize, minHeight: minSize),
    child: Padding(
      padding: padding,
      child: Align(widthFactor: 1, heightFactor: 1, child: child),
    ),
  );
}

/// Gives way a little while a finger rests on it, and stays as solid as it is.
/// Once the finger goes somewhere, it is no longer pressed.
class Presses extends StatefulWidget {
  const Presses({super.key, required this.child});
  final Widget child;

  @override
  State<Presses> createState() => _PressesState();
}

class _PressesState extends State<Presses> {
  Offset? _at;

  void _set(Offset? at) {
    if ((at == null) != (_at == null)) setState(() => _at = at);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) => _set(e.position),
    onPointerMove: (e) {
      if (_at case final at? when (e.position - at).distance > 8) _set(null);
    },
    onPointerUp: (_) => _set(null),
    onPointerCancel: (_) => _set(null),
    child: AnimatedScale(
      scale: _at == null || context.isEink ? 1 : .97,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      child: widget.child,
    ),
  );
}

/// Answers the mouse above it: rows and symbols get a tint, pictures and words
/// fade a little.
class Hovers extends StatefulWidget {
  const Hovers({super.key, required this.child, this.on = true});
  final Widget child;
  final bool on;

  @override
  State<Hovers> createState() => _HoversState();
}

class _HoversState extends State<Hovers> {
  bool _over = false, _tint = false;

  void _enter(_) {
    final size = context.size ?? Size.zero;
    setState(() {
      _over = true;
      _tint =
          size.width >= 180 && size.height <= 130 ||
          size.width <= 60 && size.height <= 60;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!onDesk || !widget.on) return widget.child;
    final over = _over && widget.on;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: _enter,
      onExit: (_) => setState(() => _over = false),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: Color(over && _tint ? 0x1c808080 : 0x00808080),
          borderRadius: BorderRadius.circular(8),
        ),
        child: AnimatedOpacity(
          opacity: over && !_tint ? .78 : 1,
          duration: const Duration(milliseconds: 90),
          child: widget.child,
        ),
      ),
    );
  }
}

/// A row that scrolls sideways. Few mice can do that, so arrows show while one
/// is above it.
class Sideways extends StatefulWidget {
  const Sideways(this.list, {super.key, this.start = 0});

  /// Makes the list, which has to use the controller.
  final Widget Function(ScrollController? controller) list;

  /// How far along it is at first.
  final double start;

  @override
  State<Sideways> createState() => _SidewaysState();
}

class _SidewaysState extends State<Sideways> {
  late final _scroll = ScrollController(initialScrollOffset: widget.start);
  bool _over = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(int way) {
    final p = _scroll.position;
    unawaited(
      _scroll.animateTo(
        (p.pixels + way * p.viewportDimension * .8).clamp(
          p.minScrollExtent,
          p.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!onDesk || context.isEink) {
      return widget.list(widget.start > 0 ? _scroll : null);
    }
    final c = context.colors;
    Widget arrow(int way) => Positioned(
      left: way < 0 ? 8 : null,
      right: way > 0 ? 8 : null,
      top: 0,
      bottom: 0,
      child: ListenableBuilder(
        listenable: _scroll,
        builder: (context, _) {
          final p = _scroll.hasClients ? _scroll.position : null;
          final more =
              p != null &&
              p.hasContentDimensions &&
              (way < 0 ? p.extentBefore : p.extentAfter) > 1;
          return !_over || !more
              ? const SizedBox()
              : Center(
                  child: Tap(
                    label: way < 0 ? 'Back' : 'More',
                    onTap: () => _go(way),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: c.card,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.hair, width: .5),
                        boxShadow: const [
                          BoxShadow(color: Color(0x33000000), blurRadius: 8),
                        ],
                      ),
                      child: Icon(
                        way < 0
                            ? CupertinoIcons.chevron_left
                            : CupertinoIcons.chevron_right,
                        size: 17,
                        color: c.ink,
                      ),
                    ),
                  ),
                );
        },
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: Stack(children: [widget.list(_scroll), arrow(-1), arrow(1)]),
    );
  }
}

/// Says what a symbol does while the mouse rests on it.
class Named extends StatelessWidget {
  const Named(this.name, {super.key, required this.child});
  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!onDesk || context.isEink) return child;
    final c = context.colors;
    return Tooltip(
      message: name,
      waitDuration: const Duration(milliseconds: 500),
      excludeFromSemantics: true,
      // Fingers hold for the menu.
      triggerMode: TooltipTriggerMode.manual,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: c.ink.withValues(alpha: .88),
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: context.note.copyWith(fontSize: 12, color: c.paper),
      child: child,
    );
  }
}

/// A symbol that can be pressed, with room for a finger.
class IconTap extends StatelessWidget {
  const IconTap(
    this.icon, {
    super.key,
    required this.label,
    required this.onTap,
    this.size = 24,
    this.color,
    this.room = 44,
    this.number,
    this.bold = false,
  });
  final IconData icon;

  /// Drawn with heavier lines, see [BoldIcon].
  final bool bold;

  /// Written into the icon.
  final int? number;
  final String label;
  final VoidCallback? onTap;
  final double size;
  final Color? color;
  final double room;

  @override
  Widget build(BuildContext context) => Named(
    label,
    child: Tap(
      label: label,
      onTap: onTap,
      minSize: room,
      child: number == null
          ? bold
                ? BoldIcon(icon, size: size, color: color)
                : Icon(icon, size: size, color: color ?? context.colors.ink)
          : Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: size, color: color ?? context.colors.ink),
                Padding(
                  // The circle's middle lies below the icon's, by its arrow.
                  padding: EdgeInsets.only(top: size * .09),
                  child: Text(
                    '$number',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontFamily: uiFont,
                      fontSize: size * .36,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: color ?? context.colors.ink,
                    ),
                  ),
                ),
              ],
            ),
    ),
  );
}

/// An icon with heavier lines. The icons come in one weight only, so their
/// outline is drawn once more.
class BoldIcon extends StatelessWidget {
  const BoldIcon(
    this.icon, {
    super.key,
    this.size = 24,
    this.color,
    this.by = .028,
  });
  final IconData icon;
  final double size;

  /// How much is added, as a part of the size.
  final double by;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.colors.ink;
    return Stack(
      alignment: Alignment.center,
      children: [
        Icon(icon, size: size, color: ink),
        ExcludeSemantics(
          child: Text(
            String.fromCharCode(icon.codePoint),
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              inherit: false,
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              fontSize: size,
              height: 1,
              leadingDistribution: TextLeadingDistribution.even,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeJoin = StrokeJoin.round
                ..strokeWidth = size * by
                ..color = ink,
            ),
          ),
        ),
      ],
    );
  }
}

/// The round button with three dots.
class MoreButton extends StatelessWidget {
  const MoreButton({
    super.key,
    required this.items,
    this.color,
    this.round = false,
    this.size = 20,
    this.room = 36,
  });
  final List<MenuItem> Function() items;
  final Color? color;
  final bool round;
  final double size;
  final double room;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.colors.ink;
    return Builder(
      builder: (context) => Tap(
        label: 'More',
        minSize: room,
        onTap: () => showMenuAt(context, items()),
        child: round
            ? Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: context.isEink ? null : ink.withValues(alpha: .12),
                  border: context.isEink ? Border.all(color: ink) : null,
                  shape: BoxShape.circle,
                ),
                child: Icon(CupertinoIcons.ellipsis, size: 17, color: ink),
              )
            : Icon(CupertinoIcons.ellipsis, size: size, color: ink),
      ),
    );
  }
}

class MenuItem {
  const MenuItem(
    this.title,
    this.onTap, {
    this.icon,
    this.checked = false,
    this.destructive = false,
    this.apart = false,
    this.about,
    this.child,
  });
  final String title;

  /// A few small words beneath.
  final String? about;

  /// Instead of an icon.
  final Widget? child;

  /// Grey, and not to be pressed, when there is none.
  final VoidCallback? onTap;
  final IconData? icon;
  final bool checked;
  final bool destructive;

  /// Begins a new group.
  final bool apart;
}

/// For what cannot be pressed now.
Color offInk(Palette c) => c.ink.withValues(alpha: c.eink ? .45 : .28);

/// The menus that drop out of a button since iOS 14.
Future<void> showMenuAt(BuildContext anchor, List<MenuItem> items) {
  final box = anchor.findRenderObject()! as RenderBox;
  final overlay =
      Navigator.of(
            anchor,
            rootNavigator: true,
          ).overlay!.context.findRenderObject()!
          as RenderBox;
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  unawaited(HapticFeedback.selectionClick());
  return Navigator.of(
    anchor,
    rootNavigator: true,
  ).push(_MenuRoute(rect, items, CupertinoTheme.of(anchor), anchor.isEink));
}

class _MenuRoute extends PopupRoute<void> {
  _MenuRoute(this.anchor, this.items, this.theme, this.still);
  final Rect anchor;
  final List<MenuItem> items;
  final CupertinoThemeData theme;
  final bool still;

  @override
  Color? get barrierColor => null; // As on the iPhone, nothing goes dark.
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Close the menu';
  @override
  Duration get transitionDuration =>
      still ? Duration.zero : const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
  ) => CupertinoTheme(
    data: theme,
    child: CustomSingleChildLayout(
      delegate: _MenuPlace(anchor, MediaQuery.paddingOf(context)),
      child: _Menu(this),
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) {
    if (still) return child;
    final size = MediaQuery.sizeOf(context);
    return ScaleTransition(
      scale: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeIn,
      ),
      alignment: Alignment(
        (anchor.center.dx / size.width * 2 - 1).clamp(-1, 1),
        (anchor.center.dy / size.height * 2 - 1).clamp(-1, 1),
      ),
      child: FadeTransition(opacity: animation, child: child),
    );
  }
}

class _MenuPlace extends SingleChildLayoutDelegate {
  const _MenuPlace(this.anchor, this.safe);
  final Rect anchor;
  final EdgeInsets safe;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(
    maxWidth: 250,
    maxHeight: c.maxHeight - safe.vertical - 16,
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final below = anchor.bottom + 6;
    final y = below + child.height <= size.height - safe.bottom - 8
        ? below
        : math.max(safe.top + 8, anchor.top - 6 - child.height);
    final x = anchor.center.dx < size.width / 2
        ? anchor.left
        : anchor.right - child.width;
    return Offset(
      x.clamp(8, math.max(8, size.width - child.width - 8)),
      y.clamp(
        safe.top + 8,
        math.max(safe.top + 8, size.height - child.height - 8),
      ),
    );
  }

  @override
  bool shouldRelayout(_MenuPlace old) => old.anchor != anchor;
}

class _Menu extends StatelessWidget {
  const _Menu(this.route);
  final _MenuRoute route;

  static Color _ink(Palette c, MenuItem i) => i.onTap == null
      ? offInk(c)
      : i.destructive
      ? red
      : c.ink;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final checks = route.items.any((i) => i.checked);
    return Container(
      width: 250,
      decoration: c.eink
          ? null
          : BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x38000000),
                  blurRadius: 40,
                  offset: Offset(0, 10),
                ),
                BoxShadow(color: Color(0x1f000000), blurRadius: 2),
              ],
            ),
      child: Frosted(
        radius: 13,
        color: (c.dark ? const Color(0xff252527) : const Color(0xfff7f7f8))
            .withValues(alpha: .92),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 5),
              for (final (n, i) in route.items.indexed) ...[
                // A thin line from the names to the icons, between groups only.
                if (n > 0 && i.apart)
                  Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 5,
                    ),
                    height: c.eink ? 1 : .7,
                    color: c.hair,
                  ),
                Tap(
                  padding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: i.about == null ? 0 : 5,
                  ),
                  minSize: 44,
                  onTap: i.onTap == null
                      ? null
                      : () {
                          Navigator.pop(context);
                          i.onTap!();
                        },
                  child: Row(
                    children: [
                      if (checks)
                        SizedBox(
                          width: 26,
                          child: i.checked
                              ? Icon(
                                  CupertinoIcons.checkmark,
                                  size: 16,
                                  color: c.ink,
                                )
                              : null,
                        ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              i.title,
                              style: context.label.copyWith(color: _ink(c, i)),
                            ),
                            if (i.about != null)
                              Text(
                                i.about!,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: context.note,
                              ),
                          ],
                        ),
                      ),
                      if (i.child != null)
                        i.child!
                      else if (i.icon != null)
                        Icon(i.icon, size: 19, color: _ink(c, i)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 5),
            ],
          ),
        ),
      ),
    );
  }
}

/// Glass over what lies beneath.
class Frosted extends StatelessWidget {
  const Frosted({
    super.key,
    required this.child,
    required this.color,
    this.radius = 0,
  });
  final Widget child;
  final Color color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    if (context.isEink) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.paper,
          borderRadius: shape,
          border: radius > 0 ? context.colors.edge : null,
        ),
        child: ClipRRect(borderRadius: shape, child: child),
      );
    }
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: ColoredBox(color: color, child: child),
      ),
    );
  }
}

/// How sheets move when no finger does it: a spring that does not swing, and
/// takes over the speed of the finger.
Simulation sheetSpring(double from, double to, [double speed = 0]) =>
    SpringSimulation(_spring, from, to, speed, snapToEnd: true);
final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 260);

const _shade = Color(0x52000000);

/// Where a sheet comes from when it is a card on top of the app: out of the bar
/// above the tabs, while the app steps back.
class CardStart {
  const CardStart({required this.spot, this.from = 0, this.speed = 0});

  /// Asked anew every time, as the bar may have come or gone.
  final BarSpot? Function() spot;

  /// How far it was pulled out of there already, 1 being all the way, and how
  /// fast.
  final double from;
  final double speed;

  /// What is left free above the card.
  static double gap(MediaQueryData media) =>
      math.max(media.padding.top + 10, media.size.height * .045);
  double travel(MediaQueryData media) =>
      math.max(1, (spot()?.bar.top ?? media.size.height) - gap(media));
}

/// The app beneath a card. It becomes smaller as the card comes up, and its top
/// looks out behind it.
class StepsBack extends StatelessWidget {
  const StepsBack({super.key, required this.child});
  final Widget child;

  /// How far the card is up.
  static final at = ValueNotifier<double>(0);

  static final _page = GlobalKey();

  /// Where something of the app lies while it has not stepped back.
  static Rect? placeOf(GlobalKey key) {
    final page = _page.currentContext?.findRenderObject();
    final box = key.currentContext?.findRenderObject();
    if (page == null || box is! RenderBox || !box.attached || !box.hasSize) {
      return null;
    }
    // It may have just been moved to where nothing around it has a size yet.
    for (var o = box.parent; o != null && o != page; o = o.parent) {
      if (o is RenderBox && !o.hasSize) return null;
    }
    return MatrixUtils.transformRect(
      box.getTransformTo(page),
      Offset.zero & box.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Its lower edge stays where it is, or black would show beneath it.
    final less = (CardStart.gap(media) - 10) / media.size.height;
    return ValueListenableBuilder(
      valueListenable: at,
      child: RepaintBoundary(key: _page, child: child),
      builder: (context, t, child) => ColoredBox(
        color: Color(t > 0 ? 0xff000000 : 0x00000000),
        child: Transform(
          alignment: Alignment.bottomCenter,
          transform: Matrix4.diagonal3Values(1 - less * t, 1 - less * t, 1),
          child: ClipRRect(
            clipBehavior: t > 0 ? Clip.antiAlias : Clip.none,
            borderRadius: BorderRadius.circular(12 * t),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// A card on its way out of the bar and back, driven by a finger or a spring.
class FlyingCard extends StatefulWidget {
  const FlyingCard(this.motion, this.start, {super.key, required this.child});
  final Animation<double> motion;
  final CardStart start;
  final Widget child;
  @override
  State<FlyingCard> createState() => _FlyingCardState();
}

class _FlyingCardState extends State<FlyingCard> {
  final _frame = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final top = CardStart.gap(MediaQuery.of(context));
    return AnimatedBuilder(
      animation: widget.motion,
      builder: (context, child) {
        final t = widget.motion.value, spot = widget.start.spot();
        final shape = FlightShape(t, spot, top);
        return AnnotatedRegion(
          // The clock stands on black once the app has stepped back.
          value: barsOn(
            t > .5 ? Brightness.dark : CupertinoTheme.brightnessOf(context),
          ),
          child: CustomPaint(
            painter: FlightShadow(shape),
            child: ClipRRect(
              clipper: shape,
              clipBehavior: t < 1 ? Clip.antiAlias : Clip.none,
              child: Transform.translate(
                offset: Offset(
                  0,
                  (1 - t) *
                      ((spot?.bar.top ?? MediaQuery.sizeOf(context).height) -
                          top),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
      child: CardFlight(
        at: widget.motion,
        spot: widget.start.spot,
        frame: _frame,
        top: top,
        child: RepaintBoundary(
          key: _frame,
          child: Align(alignment: Alignment.bottomCenter, child: widget.child),
        ),
      ),
    );
  }
}

/// A card while a finger pulls it out of the bar, before it is a sheet.
class HeldCard extends StatelessWidget {
  const HeldCard(this.motion, this.start, {super.key, required this.child});
  final Animation<double> motion;
  final CardStart start;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return AnimatedBuilder(
      animation: motion,
      builder: (context, child) => ColoredBox(
        color: _shade.withValues(alpha: _shade.a * motion.value),
        child: child,
      ),
      child: FlyingCard(
        motion,
        start,
        child: _surface(
          context,
          Size(media.size.width, media.size.height - CardStart.gap(media)),
          const Color(0x00000000),
          wide: false,
          child: child,
        ),
      ),
    );
  }
}

Widget _surface(
  BuildContext context,
  Size size,
  Color? color, {
  required bool wide,
  required Widget child,
}) {
  final media = MediaQuery.of(context), c = context.colors;
  return Container(
    height: size.height,
    width: size.width,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: color ?? c.card,
      border: c.edge,
      borderRadius: wide
          ? BorderRadius.circular(14)
          : const BorderRadius.vertical(top: Radius.circular(12)),
    ),
    child: MediaQuery(
      data: media.copyWith(
        padding: wide ? EdgeInsets.zero : media.padding.copyWith(top: 0),
        viewInsets: media.viewInsets,
      ),
      child: child,
    ),
  );
}

/// A sheet that slides up, or stands in the middle of a large window.
///
/// [large] is how much of such a window it may take. [theme] is asked again
/// after every change to the settings, for a sheet that changes its own page.
Future<T?> showSheet<T>(
  BuildContext context,
  WidgetBuilder builder, {
  double height = .92,
  Color? color,
  Size large = const Size(560, 760),
  CardStart? card,
  CupertinoThemeData Function(BuildContext)? theme,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  // From a page with colours of its own a sheet takes them along. All others
  // turn dark and light with the app.
  final own =
      context.findAncestorWidgetOfExactType<CupertinoTheme>() !=
      navigator.context.findAncestorWidgetOfExactType<CupertinoTheme>();
  final now = own ? CupertinoTheme.of(context) : null;
  return navigator.push<T>(
    _SheetRoute<T>(
      (context) => Builder(builder: builder),
      height,
      large,
      color,
      App.of(context).settings.paper,
      card,
      theme ?? (now == null ? null : (_) => now),
    ),
  );
}

class _SheetRoute<T> extends PopupRoute<T> {
  _SheetRoute(
    this.builder,
    this.height,
    this.large,
    this.color,
    this.still,
    this.card,
    this.theme,
  );
  final WidgetBuilder builder;
  final double height;
  final Size large;
  final Color? color;
  final bool still;
  final CardStart? card;

  /// For the sheet itself too, or its letters would be of one kind and what is
  /// behind them of another.
  final CupertinoThemeData Function(BuildContext)? theme;
  AnimationController get motion => controller!;

  /// Of the finger that lets go, in ways per second.
  double? _speed;

  @override
  void install() {
    super.install();
    if (card != null && !still) motion.addListener(_stepBack);
  }

  void _stepBack() => StepsBack.at.value = motion.value;

  @override
  void dispose() {
    if (card != null) scheduleMicrotask(() => StepsBack.at.value = 0);
    super.dispose();
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    if (still) return null;
    final speed = _speed ?? (forward ? card?.speed : null) ?? 0;
    _speed = null;
    return sheetSpring(
      forward ? math.max(motion.value, card?.from ?? 0) : motion.value,
      forward ? 1 : 0,
      speed,
    );
  }

  /// The pixels between shut and open.
  double travel(BuildContext context) {
    final media = MediaQuery.of(context);
    return context.isWide
        ? media.size.height
        : card?.travel(media) ?? media.size.height * height;
  }

  @override
  Color? get barrierColor => still ? null : _shade;
  @override
  Curve get barrierCurve => Curves.linear;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Close';
  @override
  Duration get transitionDuration =>
      still ? Duration.zero : const Duration(milliseconds: 380);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
  ) {
    final sheet = _Sheet(this, builder(context)), theme = this.theme;
    return theme == null
        ? sheet
        : ListenableBuilder(
            listenable: App.of(context).settings,
            builder: (context, child) =>
                CupertinoTheme(data: theme(context), child: child!),
            child: sheet,
          );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) => switch (card) {
    _ when still => child,
    final start? when !context.isWide => FlyingCard(
      motion,
      start,
      child: child,
    ),
    _ => AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, (1 - animation.value) * travel(context)),
        child: child,
      ),
    ),
  };
}

class _Sheet extends StatefulWidget {
  const _Sheet(this.route, this.child);
  final _SheetRoute<dynamic> route;
  final Widget child;
  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  double _pulled = 0, _height = 1, _travel = 1;

  /// The sheet goes where the finger goes.
  void _drag(double by) {
    final c = widget.route.motion;
    _pulled += by;
    if (widget.route.still) return;
    c.value -= by / _travel;
  }

  /// [v] is how fast the finger went down as it let go.
  void _drop(double v) {
    final c = widget.route.motion;
    final pulled = _pulled;
    _pulled = 0;
    if (widget.route.still) {
      if (pulled > 60) Navigator.pop(context);
      return;
    }
    // Where it would come to rest.
    final end = (1 - c.value) * _travel + v * .15;
    if (v > 600 || v > -100 && end > _height * .33) {
      widget.route._speed = -v / _travel;
      Navigator.pop(context);
    } else {
      unawaited(c.animateWith(sheetSpring(c.value, 1, -v / _travel)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final wide = context.isWide, route = widget.route;
    final height = wide
        ? math.min(
            media.size.height - (media.size.height < 500 ? 16 : 80),
            route.large.height,
          )
        : route.card != null
        ? media.size.height - CardStart.gap(media)
        : media.size.height * route.height;
    _height = math.max(1, height);
    _travel = math.max(1, route.travel(context));
    final surface = GestureDetector(
      onVerticalDragUpdate: (d) => _drag(d.delta.dy),
      onVerticalDragEnd: (d) => _drop(d.velocity.pixelsPerSecond.dy),
      child: _surface(
        context,
        Size(
          wide
              ? math.min(route.large.width, media.size.width - 48)
              : media.size.width,
          height,
        ),
        route.color,
        wide: wide,
        child: route.still
            // Lists turn page by page there. Before the first there is none.
            ? Pulls(
                onPull: () => Navigator.maybePop(context),
                child: widget.child,
              )
            : widget.child,
      ),
    );
    return Align(
      alignment: wide ? Alignment.center : Alignment.bottomCenter,
      child: surface,
    );
  }
}

/// For a list that fills a sheet: at its top, the finger that pulls it pulls
/// the sheet.
class SheetScroll extends ScrollController {
  SheetScroll(BuildContext context)
    : _sheet = context.findAncestorStateOfType<_SheetState>();
  final _SheetState? _sheet;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _SheetPosition(
    _sheet,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _SheetPosition extends ScrollPositionWithSingleContext {
  _SheetPosition(
    this.sheet, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });
  final _SheetState? sheet;

  /// By this list, and not by something else on the sheet.
  bool _pulling = false;

  @override
  void applyUserOffset(double delta) {
    final s = sheet;
    if (s == null || !s.mounted) return super.applyUserOffset(delta);
    if (!_pulling) {
      if (delta <= 0 || pixels > minScrollExtent) {
        return super.applyUserOffset(delta);
      }
      _pulling = true;
      s._pulled = 0;
    }
    // Back up no further than where it was.
    final by = math.max(delta, -s._pulled);
    s._drag(by);
    if (s._pulled <= 0) {
      _pulling = false;
      if (delta < by) super.applyUserOffset(delta - by);
    }
  }

  @override
  void goBallistic(double velocity) {
    if (!_pulling) return super.goBallistic(velocity);
    _pulling = false;
    super.goBallistic(0);
    if (sheet!.mounted) sheet!._drop(-velocity);
  }
}

/// The bar at the top of a sheet: a title with something to press beside it.
class SheetBar extends StatelessWidget {
  const SheetBar(
    this.title, {
    super.key,
    this.leading,
    this.done = 'Done',
    this.onDone,
  });
  final String title;
  final Widget? leading;
  final String done;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 54,
    child: NavigationToolbar(
      leading: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: leading ?? const SizedBox(width: 44),
      ),
      middle: Text(title, style: context.strong),
      trailing: Tap(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        minSize: 44,
        onTap: onDone ?? () => Navigator.pop(context),
        child: Text(done, style: context.label),
      ),
    ),
  );
}

/// A cover, or its title on plain cloth when there is none.
class CoverView extends StatelessWidget {
  const CoverView(
    this.source, {
    super.key,
    required this.title,
    this.author = '',
    this.radius = 4,
    this.shadow = true,
    this.square = false,
    this.fit = BoxFit.contain,
    this.before,
    this.alignment = Alignment.center,
    this.snug = false,
    this.line,
    this.over,
    this.glow,
  });

  /// The colour of its shadow, which is larger and softer then.
  final Color? glow;

  /// Where it lies when it does not have the shape of its place, unless it is
  /// [snug] and takes no more room than it needs.
  final Alignment alignment;
  final bool snug;

  /// Around it, where it lies on something of its own colour.
  final Color? line;

  /// Lies on the picture, and ends where that ends.
  final Widget? over;

  /// The width of a copy that is on the screen already, to show until this one
  /// is there.
  final double? before;
  final CoverSource? source;
  final String title;
  final String author;
  final double radius;
  final bool shadow;

  /// Audiobooks and podcasts; books are taller.
  final bool square;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final s = source;
    final app = App.of(context);
    final paper = app.settings.paper;
    Widget framed(Widget child) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: paper || !shadow
            ? null
            : [
                if (glow case final glow?) ...[
                  BoxShadow(
                    color: glow.withValues(alpha: .6),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                  BoxShadow(
                    color: glow.withValues(alpha: .45),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ] else ...const [
                  BoxShadow(
                    color: Color(0x3d000000),
                    blurRadius: 9,
                    offset: Offset(0, 4),
                  ),
                  BoxShadow(color: Color(0x24000000), blurRadius: 1.5),
                ],
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: over == null && line == null
            ? child
            : Stack(
                fit: StackFit.passthrough,
                children: [
                  child,
                  if (line != null)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(color: line!, width: .7),
                        ),
                      ),
                    ),
                  if (over != null) Positioned.fill(child: over!),
                ],
              ),
      ),
    );
    Widget placed(Widget child) => Align(
      alignment: alignment,
      widthFactor: snug ? 1 : null,
      heightFactor: snug ? 1 : null,
      child: child,
    );
    final plain = AspectRatio(
      aspectRatio: square ? 1 : 2 / 3,
      child: framed(_Cloth(title, author)),
    );
    if (s == null) return placed(plain);
    return _Patient(
      s,
      (round, misses, onMiss) => LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth.isFinite ? box.maxWidth : 300.0;
          final dense = MediaQuery.devicePixelRatioOf(context);
          final pixels = (width * dense).ceil();
          ImageProvider wideAs(int pixels) => ResizeImage.resizeIfNeeded(
            pixels,
            null,
            CoverImage(app.covers, s),
          );
          Widget frame(BuildContext _, Widget child, int? frame, bool sync) =>
              frame == null && !sync
              ? misses > 0
                    ? plain
                    : AspectRatio(
                        aspectRatio: square ? 1 : 2 / 3,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.colors.fill,
                            border: context.colors.edge,
                          ),
                          child: before == null
                              ? null
                              : framed(
                                  Image(
                                    image: wideAs((before! * dense).ceil()),
                                    fit: BoxFit.cover,
                                    filterQuality: FilterQuality.high,
                                    errorBuilder: (_, _, _) => const SizedBox(),
                                    excludeFromSemantics: true,
                                  ),
                                ),
                        ),
                      )
              : framed(child);
          Widget missing(BuildContext _, Object error, StackTrace? _) {
            onMiss(error);
            return plain;
          }

          // Browsers may show pictures of others, but not read them.
          if (!readsAnything &&
              s.headers == null &&
              !s.url.startsWith('file:')) {
            return placed(
              Image.network(
                s.url,
                key: round,
                fit: fit,
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                frameBuilder: frame,
                errorBuilder: missing,
                excludeFromSemantics: true,
              ),
            );
          }
          return placed(
            Image(
              key: round,
              image: wideAs(pixels),
              width: fit == BoxFit.cover ? double.infinity : null,
              height: fit == BoxFit.cover ? double.infinity : null,
              fit: fit,
              gaplessPlayback: true,
              frameBuilder: frame,
              errorBuilder: missing,
              excludeFromSemantics: true,
            ),
          );
        },
      ),
    );
  }
}

/// Builds a picture, and once more a while after it did not come: a server may
/// be busy, or the phone without a network for a moment.
class _Patient extends StatefulWidget {
  const _Patient(this.source, this.builder);
  final CoverSource source;

  /// With a key that is a new one for each try, and how often it did not come.
  final Widget Function(Key round, int misses, ValueChanged<Object> onMiss)
  builder;

  @override
  State<_Patient> createState() => _PatientState();
}

class _PatientState extends State<_Patient> {
  int _round = 0, _misses = 0;
  Timer? _timer;
  StreamSubscription<void>? _wake;

  void _stop() {
    _timer?.cancel();
    _timer = null;
    unawaited(_wake?.cancel());
    _wake = null;
  }

  @override
  void didUpdateWidget(_Patient oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source == oldWidget.source) return;
    _misses = 0;
    _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _missed(Object error) {
    // Where there is none now, there will hardly be one soon.
    if (_timer != null || error is NoCover && _misses > 2) return;
    final covers = App.of(context).covers;
    _timer = Timer(Covers.pause(_misses), () {
      if (!covers.rests) _again();
    });
    _wake = covers.woken.listen((_) => _again());
  }

  void _again() {
    _stop();
    setState(() {
      _misses++;
      _round++;
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(ValueKey(_round), _misses, _missed);
}

class _Cloth extends StatelessWidget {
  const _Cloth(this.title, this.author);
  final String title;
  final String author;

  static const _shades = [
    Color(0xff3d4a57), Color(0xff5a4a42), Color(0xff44543f), //
    Color(0xff5b3f49), Color(0xff4a4660), Color(0xff555555),
  ];

  @override
  Widget build(BuildContext context) {
    var n = 0;
    for (final c in title.codeUnits) {
      n = (n * 31 + c) & 0xffff;
    }
    return LayoutBuilder(
      builder: (context, box) => ColoredBox(
        color: _shades[n % _shades.length],
        child: Padding(
          padding: EdgeInsets.all(box.maxWidth * .1),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontFamily: uiFont,
                    fontWeight: FontWeight.w700,
                    fontSize: math.max(5, box.maxWidth * .12),
                    height: 1.15,
                    color: const Color(0xffffffff),
                  ),
                ),
              ),
              if (author.isNotEmpty && box.maxWidth > 70)
                Text(
                  author,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: uiFont,
                    fontSize: box.maxWidth * .07,
                    color: const Color(0xccffffff),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A screen with a large title that shrinks into its bar.
class LargePage extends StatelessWidget {
  const LargePage({
    super.key,
    required this.title,
    required this.slivers,
    this.trailing,
    this.onRefresh,
    this.back = true,
    this.controller,
    this.footer,
  });
  final String title;
  final List<Widget> slivers;

  /// Stays at the bottom, over the page.
  final Widget? footer;
  final Widget? trailing;
  final Future<void> Function()? onRefresh;
  final bool back;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, media = MediaQuery.of(context);
    final gutter = gutterOf(context);
    // On its side, a wide screen keeps the large title too, and a phone does
    // not.
    final upright = media.size.height >= media.size.width;
    final wide = !upright && context.isWide && media.size.height > 500;
    return CupertinoPageScaffold(
      child: WithFooter(
        footer: footer,
        child: _bar(
          context,
          CustomScrollView(
            controller: controller,
            // For the keys that scroll.
            primary: onDesk && controller == null ? true : null,
            // To see what was found.
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: context.isEink
                ? null
                : const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
            slivers: [
              MediaQuery(
                data: wide
                    ? media.copyWith(
                        size: Size(media.size.width, media.size.width + 1),
                      )
                    : media,
                child: CupertinoSliverNavigationBar(
                  largeTitle: Padding(
                    padding: EdgeInsets.only(
                      left: gutter + 4,
                      right: gutter + 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: back
                                ? null
                                : const TextStyle(fontFamily: serif),
                          ),
                        ),
                        // On the pages of the tabs the buttons stand beside
                        // the title, as in Books, and move with it.
                        if (!back && _trailing != null)
                          SizedBox(height: 40, child: Center(child: _trailing)),
                      ],
                    ),
                  ),
                  middle: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: back ? null : const TextStyle(fontFamily: serif),
                  ),
                  alwaysShowMiddle: false,
                  trailing: back || _trailing == null || !(upright || wide)
                      ? _trailing
                      : _Scrolled(_trailing!),
                  automaticallyImplyLeading: back,
                  previousPageTitle: back ? 'Back' : null,
                  border: Border(bottom: BorderSide(color: c.hair, width: .5)),
                  automaticBackgroundVisibility: true,
                  transitionBetweenRoutes: false,
                ),
              ),
              if (onRefresh != null && !onDesk && !context.isEink)
                CupertinoSliverRefreshControl(onRefresh: onRefresh),
              ...guttered(gutter, slivers),
              const SliverSafeArea(
                top: false,
                sliver: SliverPadding(padding: EdgeInsets.only(bottom: 24)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A mouse cannot pull a page down, so there is something to press.
  Widget? get _trailing => onRefresh == null || !onDesk
      ? trailing
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RefreshTap(onRefresh!),
            const SizedBox(width: 4),
            ?trailing,
          ],
        );

  Widget _bar(BuildContext context, Widget list) => context.isEink
      ? onRefresh == null
            ? list
            : Pulls(onPull: onRefresh!, child: list)
      : CupertinoScrollbar(controller: controller, child: list);
}

/// Only there once the large title is gone.
class _Scrolled extends StatelessWidget {
  const _Scrolled(this.child);
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final position = Scrollable.of(context).position;
    return ListenableBuilder(
      listenable: position,
      builder: (context, _) => position.hasPixels && position.pixels >= 42
          ? child
          : const SizedBox(),
    );
  }
}

/// What is left free at both sides of a page, so that a very wide window does
/// not pull its lines apart.
double gutterOf(BuildContext context, {double most = 1320}) =>
    math.max(0, (MediaQuery.sizeOf(context).width - most) / 2);

List<Widget> guttered(double gutter, List<Widget> slivers) => gutter == 0
    ? slivers
    : [
        for (final s in slivers)
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            sliver: s,
          ),
      ];

/// Looks for what is new, and turns while it does.
class RefreshTap extends StatefulWidget {
  const RefreshTap(this.onRefresh, {super.key});
  final Future<void> Function() onRefresh;
  @override
  State<RefreshTap> createState() => _RefreshTapState();
}

class _RefreshTapState extends State<RefreshTap> {
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _busy
      ? const SizedBox(width: 36, height: 36, child: Spinner())
      : IconTap(
          CupertinoIcons.arrow_clockwise,
          label: 'Look for what is new',
          size: 20,
          room: 36,
          onTap: _go,
        );
}

/// A page with something that stays at its bottom. The page is the same one
/// with and without it, or a list in it would lose its place.
class WithFooter extends StatelessWidget {
  const WithFooter({super.key, required this.child, this.footer});
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: MediaQuery(
            data: footer == null
                ? media
                : media.removePadding(removeBottom: true),
            child: child,
          ),
        ),
        Rising(footer),
      ],
    );
  }
}

/// Comes up from the bottom edge, and goes down again when it is null.
class Rising extends StatelessWidget {
  const Rising(this.child, {super.key});
  final Widget? child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Duration(milliseconds: context.isEink ? 0 : 280),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, t) => SizeTransition(
      sizeFactor: t,
      alignment: Alignment.topCenter,
      child: child,
    ),
    child: child ?? const SizedBox(width: double.infinity),
  );
}

/// A row that can be picked. While some are, a dot slides in from the left edge
/// and pushes the row aside.
class PickSlide extends StatelessWidget {
  const PickSlide({
    super.key,
    required this.on,
    required this.picked,
    required this.child,
    this.leaves,
    this.side = 20,
    this.size = 23,
    this.palette,
  });
  final bool on;
  final bool picked;
  final Widget child;

  /// What stands at the end of the row, and goes while picking. The room it
  /// had is then the row's: no line breaks anew, and the list keeps its place.
  final Widget? leaves;
  final double side;
  final double size;
  final Palette? palette;

  @override
  Widget build(BuildContext context) {
    final c = palette ?? context.colors, last = leaves;
    return TweenAnimationBuilder(
      tween: Tween<double>(end: on ? 1 : 0),
      duration: Duration(milliseconds: c.eink ? 0 : 320),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        final aside = (size + 12) * t;
        return Semantics(
          checked: on ? picked : null,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Padding(
                padding: EdgeInsets.only(
                  left: side + (last == null ? aside : 0),
                ),
                child: last == null
                    ? child
                    : Row(
                        children: [
                          Expanded(
                            child: Transform.translate(
                              offset: Offset(aside, 0),
                              child: child,
                            ),
                          ),
                          IgnorePointer(
                            ignoring: on,
                            child: ExcludeSemantics(
                              excluding: on,
                              child: Opacity(opacity: 1 - t, child: last),
                            ),
                          ),
                        ],
                      ),
              ),
              if (t > 0)
                Positioned(
                  left: side * t - size * (1 - t),
                  child: Icon(
                    picked
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.circle,
                    size: size,
                    color: picked ? c.ink : c.dim,
                  ),
                ),
            ],
          ),
        );
      },
      child: child,
    );
  }
}

/// While something is on its way.
class Waiting extends StatelessWidget {
  const Waiting({super.key});
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(60),
    child: Center(child: Spinner()),
  );
}

/// A heading within a screen, which may lead to more.
class SectionTitle extends StatelessWidget {
  const SectionTitle(
    this.title, {
    super.key,
    this.onTap,
    this.trailing,
    this.top = 28,
  });
  final String title;
  final VoidCallback? onTap;
  final Widget? trailing;
  final double top;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        Flexible(
          fit: trailing == null ? FlexFit.loose : FlexFit.tight,
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: context.section,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (onTap != null)
          Padding(
            padding: const EdgeInsets.only(left: 6, top: 2),
            child: Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: context.colors.dim,
            ),
          ),
        ?trailing,
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, top, 20, 10),
      child: onTap == null ? row : Tap(onTap: onTap, child: row),
    );
  }
}

/// Rebuilds with [listenable], but only while it can be seen: lists worked out
/// from a whole library need not follow every page turned above them.
class WhileSeen extends StatefulWidget {
  const WhileSeen({super.key, required this.listenable, required this.builder});
  final Listenable listenable;
  final WidgetBuilder builder;
  @override
  State<WhileSeen> createState() => _WhileSeenState();
}

class _WhileSeenState extends State<WhileSeen> {
  Widget? _last;
  bool _seen = true;

  void _changed() {
    if (_seen) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
  }

  @override
  void didUpdateWidget(WhileSeen old) {
    super.didUpdateWidget(old);
    if (identical(old.listenable, widget.listenable)) return;
    old.listenable.removeListener(_changed);
    widget.listenable.addListener(_changed);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _seen = TickerMode.valuesOf(context).enabled;
    if (_seen || _last == null) _last = widget.builder(context);
    return _last!;
  }
}

/// A few to choose from in a line that scrolls sideways, one of them on.
class Chips<T> extends StatelessWidget {
  const Chips(this.options, this.now, this.onPick, {super.key});
  final Map<T, String> options;
  final T now;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: 34,
      child: Sideways(
        (controller) => ListView(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            for (final e in options.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  selected: e.key == now,
                  child: Tap(
                    onTap: () => onPick(e.key),
                    child: Container(
                      height: 34,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: e.key == now ? c.ink : c.fill,
                        border: c.edge,
                        borderRadius: BorderRadius.circular(17),
                      ),
                      child: Text(
                        e.value,
                        style: context.small.copyWith(
                          fontWeight: FontWeight.w500,
                          color: e.key == now ? c.paper : c.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What an empty screen says, and what to do about it.
class Empty extends StatelessWidget {
  const Empty(
    this.title,
    this.text, {
    super.key,
    this.icon,
    this.action,
    this.onAction,
  });
  final String title;
  final String text;
  final IconData? icon;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(40, 48, 40, 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 44, color: context.colors.dim),
          const SizedBox(height: 16),
        ],
        Text(title, style: context.section, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          text,
          style: context.small.copyWith(
            color: context.colors.dim,
            height: 1.35,
          ),
          textAlign: TextAlign.center,
        ),
        if (action != null) ...[
          const SizedBox(height: 22),
          PillButton(action!, onTap: onAction),
        ],
      ],
    ),
  );
}

/// The one button that stands out: ink with paper on it.
class PillButton extends StatelessWidget {
  const PillButton(
    this.text, {
    super.key,
    required this.onTap,
    this.icon,
    this.quiet = false,
    this.sign,
    this.busy = false,
    this.wide = false,
  });
  final String text;
  final VoidCallback? onTap;
  final IconData? icon;

  /// In place of the icon.
  final Widget? sign;

  /// Beside a louder one.
  final bool quiet;
  final bool busy;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ink = quiet ? c.ink : c.paper;
    return Tap(
      onTap: busy ? null : onTap,
      child: Container(
        height: 46,
        width: wide ? double.infinity : null,
        padding: EdgeInsets.symmetric(horizontal: wide ? 8 : 22),
        decoration: BoxDecoration(
          color: onTap == null && !busy
              ? c.fill
              : quiet
              ? c.fill
              : c.ink,
          border: c.edge,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              Spinner(color: ink)
            else ...[
              if (sign != null || icon != null) ...[
                sign ?? Icon(icon, size: 18, color: ink),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.label.copyWith(
                    color: onTap == null ? c.dim : ink,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A thin ring that fills up.
class Ring extends StatelessWidget {
  const Ring(
    this.value, {
    super.key,
    this.size = 22,
    this.stroke = 2.5,
    this.color,
    this.child,
  });
  final double value;
  final double size;
  final double stroke;
  final Color? color;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _RingPainter(
        value.clamp(0, 1),
        color ?? context.colors.ink,
        stroke,
        context.isEink ? .45 : .18,
      ),
      child: Center(child: child),
    ),
  );
}

/// How far a download is, as a ring around the sign that stops it. While its
/// ads are looked for, the ring turns: nobody knows how long that takes.
class FetchRing extends StatefulWidget {
  const FetchRing(
    this.part, {
    super.key,
    required this.busy,
    this.size = 24,
    this.color,
  });
  final double part;
  final bool busy;
  final double size;
  final Color? color;

  @override
  State<FetchRing> createState() => _FetchRingState();
}

class _FetchRingState extends State<FetchRing>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _set();
  }

  @override
  void didUpdateWidget(FetchRing old) {
    super.didUpdateWidget(old);
    _set();
  }

  void _set() {
    if (!widget.busy || context.isEink) {
      _turn.reset();
    } else if (!_turn.isAnimating) {
      unawaited(_turn.repeat());
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget, color = w.color ?? context.colors.ink;
    if (w.busy && context.isEink) {
      return Spinner(color: color, radius: w.size / 2);
    }
    return Stack(
      alignment: Alignment.center,
      children: [
        RotationTransition(
          turns: _turn,
          child: Ring(w.busy ? .3 : w.part, size: w.size, color: color),
        ),
        Icon(CupertinoIcons.stop_fill, size: w.size * .4, color: color),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.value, this.color, this.stroke, this.rest);
  final double value;
  final Color color;
  final double stroke;

  /// How much of the colour the part has that is not filled yet.
  final double rest;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      p..color = color.withValues(alpha: color.a * rest),
    );
    if (value > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * value,
        false,
        p..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.color != color;
}

/// A group of rows on a card, as in Settings.
class Group extends StatelessWidget {
  const Group({super.key, this.title, this.footer, required this.children});
  final String? title;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
              child: Text(title!, style: context.note),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.fill.withValues(alpha: c.dark ? 1 : .75),
              border: c.edge,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                for (final (i, w) in children.indexed) ...[
                  if (i > 0)
                    Container(
                      margin: const EdgeInsets.only(left: 16),
                      height: .5,
                      color: c.hair,
                    ),
                  w,
                ],
              ],
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(footer!, style: context.note.copyWith(height: 1.3)),
            ),
        ],
      ),
    );
  }
}

class GroupRow extends StatelessWidget {
  const GroupRow(
    this.title, {
    super.key,
    this.value,
    this.about,
    this.onTap,
    this.trailing,
    this.leading,
    this.destructive = false,
    this.chevron,
  });
  final String title;
  final String? value;
  final String? about;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Widget? leading;
  final bool destructive;
  final bool? chevron;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.label.copyWith(
                      color: destructive ? red : c.ink,
                    ),
                  ),
                  if (about != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(about!, style: context.note),
                    ),
                ],
              ),
            ),
            if (value != null)
              Expanded(
                child: Text(
                  value!,
                  maxLines: 1,
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: context.label.copyWith(color: c.dim),
                ),
              ),
            ?trailing,
            if (chevron ?? (onTap != null && trailing == null && !destructive))
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                  CupertinoIcons.chevron_right,
                  size: 15,
                  color: c.dim.withValues(alpha: .6),
                ),
              ),
          ],
        ),
      ),
    );
    return onTap == null ? row : Tap(onTap: onTap, child: row);
  }
}

class SwitchRow extends StatelessWidget {
  const SwitchRow(
    this.title,
    this.value,
    this.onChanged, {
    super.key,
    this.about,
  });
  final String title;
  final String? about;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: GroupRow(
      title,
      about: about,
      onTap: context.isEink && onChanged != null
          ? () => onChanged!(!value)
          : null,
      trailing: context.isEink
          ? _Tick(value)
          : CupertinoSwitch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: context.colors.ink,
              thumbColor: value
                  ? context.colors.paper
                  : const Color(0xffffffff),
            ),
    ),
  );
}

/// A box with a tick, which needs no colour to be told from an empty one.
class _Tick extends StatelessWidget {
  const _Tick(this.on);
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      toggled: on,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: on ? c.ink : null,
          border: Border.all(color: c.ink, width: 2),
          borderRadius: BorderRadius.circular(6),
        ),
        child: on
            ? Icon(CupertinoIcons.checkmark, size: 17, color: c.paper)
            : null,
      ),
    );
  }
}

/// A line of text to fill in.
class Field extends StatelessWidget {
  const Field(
    this.controller,
    this.hint, {
    super.key,
    this.obscure = false,
    this.type,
    this.onSubmitted,
    this.autofocus = false,
    this.fills,
    this.last = false,
  });
  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final TextInputType? type;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final Iterable<String>? fills;
  final bool last;

  @override
  Widget build(BuildContext context) => CupertinoTextField(
    controller: controller,
    placeholder: hint,
    obscureText: obscure,
    keyboardType: type,
    autocorrect: false,
    autofocus: autofocus,
    enableSuggestions: !obscure,
    autofillHints: fills,
    textCapitalization: TextCapitalization.none,
    textInputAction: last ? TextInputAction.done : TextInputAction.next,
    onSubmitted: onSubmitted,
    cursorColor: context.colors.ink,
    style: context.body,
    placeholderStyle: context.body.copyWith(color: context.colors.dim),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: null,
  );
}

/// Where words to look for go.
class SearchField extends StatelessWidget {
  const SearchField(
    this.controller,
    this.hint, {
    super.key,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.ink,
    this.ground,
    this.focus,
    this.autofocus = false,
  });
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final Color? ink;
  final Color? ground;
  final FocusNode? focus;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return CupertinoSearchTextField(
      controller: controller,
      focusNode: focus,
      autofocus: autofocus,
      placeholder: hint,
      style: ink == null ? context.body : context.body.copyWith(color: ink),
      decoration: c.eink
          ? BoxDecoration(
              border: Border.all(color: ink ?? c.ink),
              borderRadius: BorderRadius.circular(9),
            )
          : null,
      backgroundColor: c.eink ? null : ground,
      autocorrect: false,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onSuffixTap: onClear,
    );
  }
}

/// Says something for a moment, above everything else.
void say(BuildContext context, String text) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final theme = CupertinoTheme.of(context);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) =>
        CupertinoTheme(data: theme, child: _Toast(text, () => entry.remove())),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast(this.text, this.onDone);
  final String text;
  final VoidCallback onDone;
  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final still = context.getInheritedWidgetOfExactType<Eink>()?.on ?? false;
    still ? _fade.value = 1 : unawaited(_fade.forward());
    _timer = Timer(
      Duration(milliseconds: 1800 + widget.text.length * 35),
      () async {
        if (!still) await _fade.reverse();
        widget.onDone();
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Positioned(
      left: 24,
      right: 24,
      bottom: MediaQuery.paddingOf(context).bottom + 130,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _fade,
          child: Center(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: c.dark
                    ? const Color(0xff3a3a3c)
                    : const Color(0xff1c1c1e),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  widget.text,
                  textAlign: TextAlign.center,
                  style: context.small.copyWith(color: const Color(0xffffffff)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> _dialog<T>(BuildContext context, WidgetBuilder builder) =>
    context.isEink
    ? Navigator.of(context, rootNavigator: true).push<T>(
        PageRouteBuilder<T>(
          opaque: false,
          barrierDismissible: true,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (context, _, _) => builder(context),
        ),
      )
    : showCupertinoDialog<T>(
        context: context,
        barrierDismissible: true,
        builder: builder,
      );

/// The system's alert, or a plain box with a line around it on e-ink.
class _Alert extends StatelessWidget {
  const _Alert({
    required this.title,
    required this.content,
    required this.actions,
  });
  final Widget title;
  final Widget content;
  final List<CupertinoDialogAction> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!c.eink) {
      return CupertinoAlertDialog(
        title: title,
        content: content,
        actions: actions,
      );
    }
    return SafeArea(
      minimum: MediaQuery.viewInsetsOf(context) + const EdgeInsets.all(24),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 340),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          decoration: BoxDecoration(
            color: c.paper,
            border: Border.all(color: c.ink, width: 2),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DefaultTextStyle(style: context.strong, child: title),
              const SizedBox(height: 4),
              DefaultTextStyle(
                style: context.small.copyWith(height: 1.35),
                textAlign: TextAlign.center,
                child: content,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final a in actions)
                    Expanded(
                      child: Tap(
                        minSize: 48,
                        onTap: a.onPressed,
                        child: DefaultTextStyle(
                          style: a == actions.first
                              ? context.label
                              : context.label.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                          child: a.child,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks before something that cannot be undone.
Future<bool> confirm(
  BuildContext context,
  String title,
  String text,
  String action,
) async =>
    await _dialog<bool>(
      context,
      (context) => _Alert(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(text),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            textStyle: context.label,
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            textStyle: context.label.copyWith(color: red),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Asks for a line of text; null when cancelled.
Future<String?> ask(
  BuildContext context,
  String title, {
  String text = '',
  String hint = '',
  String action = 'Save',
  int lines = 1,
  bool number = false,
}) {
  final controller = TextEditingController(text: text);
  return _dialog<String>(
    context,
    (context) => _Alert(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: controller,
          placeholder: hint,
          autofocus: true,
          maxLines: lines,
          minLines: 1,
          keyboardType: number ? TextInputType.number : null,
          cursorColor: context.colors.ink,
          onSubmitted: lines == 1
              ? (v) => Navigator.pop(context, v.trim())
              : null,
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context),
          textStyle: context.label,
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          textStyle: context.label,
          child: Text(action),
        ),
      ],
    ),
  );
}

/// Opens a screen on top of the one shown.
///
/// [name] is what the sidebar knows it by, to show where one is.
Future<T?> push<T>(BuildContext context, Widget page, {String? name}) {
  final paper = App.of(context).settings.paper;
  final settings = RouteSettings(name: name);
  if (!paper && context.room != Room.tabs && onDesk) {
    // Next to a sidebar nothing slides in from the edge.
    return Navigator.of(context).push<T>(
      PageRouteBuilder(
        settings: settings,
        pageBuilder: (_, _, _) => page,
        transitionDuration: const Duration(milliseconds: 140),
        reverseTransitionDuration: const Duration(milliseconds: 100),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }
  return Navigator.of(context).push<T>(
    paper
        ? PageRouteBuilder(
            settings: settings,
            pageBuilder: (_, _, _) => page,
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
          )
        : CupertinoPageRoute(settings: settings, builder: (_) => page),
  );
}

/// One of a few, side by side.
class Choice<T extends Object> extends StatelessWidget {
  const Choice({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => context.isEink
      ? _plain(context)
      : SizedBox(
          width: double.infinity,
          child: CupertinoSlidingSegmentedControl<T>(
            groupValue: value,
            backgroundColor: context.colors.ink.withValues(alpha: .07),
            thumbColor: context.colors.dark
                ? const Color(0xff636366)
                : const Color(0xffffffff),
            children: {
              for (final MapEntry(:key, value: text) in options.entries)
                key: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.small.copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            },
            onValueChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        );

  Widget _plain(BuildContext context) {
    final c = context.colors;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: c.edge,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          for (final (i, MapEntry(:key, value: text))
              in options.entries.indexed)
            Expanded(
              child: Semantics(
                selected: key == value,
                child: Tap(
                  onTap: () => onChanged(key),
                  child: Container(
                    height: 36,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: key == value ? c.ink : null,
                      border: i == 0
                          ? null
                          : Border(left: BorderSide(color: c.ink)),
                    ),
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.small.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: key == value ? c.paper : c.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A row that opens a menu of values.
class Pick<T> extends StatelessWidget {
  const Pick(
    this.title,
    this.options,
    this.now,
    this.onPick, {
    super.key,
    this.about,
  });
  final String title;
  final String? about;
  final Map<T, String> options;
  final T now;
  final ValueChanged<T>? onPick;

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => GroupRow(
      title,
      about: about,
      value: options[now] ?? '$now',
      trailing: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Icon(
          CupertinoIcons.chevron_up_chevron_down,
          size: 14,
          color: context.colors.dim,
        ),
      ),
      onTap: onPick == null
          ? null
          : () => showMenuAt(context, [
              for (final e in options.entries)
                MenuItem(e.value, () => onPick!(e.key), checked: e.key == now),
            ]),
    ),
  );
}

/// A row with a value between less and more.
class StepRow extends StatelessWidget {
  const StepRow(
    this.title,
    this.value, {
    super.key,
    this.about,
    required this.onLess,
    required this.onMore,
  });
  final String title;
  final String value;
  final String? about;
  final VoidCallback? onLess;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => GroupRow(
    title,
    about: about,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconTap(
          CupertinoIcons.minus_circle,
          label: 'Less',
          size: 25,
          room: 36,
          color: onLess == null ? context.colors.dim : null,
          onTap: onLess,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 58),
          child: Text(
            value,
            textAlign: TextAlign.center,
            style: context.label.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconTap(
          CupertinoIcons.plus_circle,
          label: 'More',
          size: 25,
          room: 36,
          color: onMore == null ? context.colors.dim : null,
          onTap: onMore,
        ),
      ],
    ),
  );
}

/// A page within a sheet.
class SheetPage extends StatelessWidget {
  const SheetPage(
    this.title,
    this.children, {
    super.key,
    this.root = false,
    this.done = 'Done',
    this.onDone,
    this.slivers,
    this.cancel = false,
  });
  final String title;
  final List<Widget> children;

  /// Whether the first page can be left without saving.
  final bool cancel;

  /// The first page has no way back.
  final bool root;
  final String done;
  final VoidCallback? onDone;

  /// Instead of [children], for long lists.
  final List<Widget>? slivers;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.card,
    child: Column(
      children: [
        SheetBar(
          title,
          leading: root && cancel
              ? Tap(
                  minSize: 44,
                  onTap: () => Navigator.of(context, rootNavigator: true).pop(),
                  child: Text('Cancel', style: context.label),
                )
              : root
              ? null
              : IconTap(
                  CupertinoIcons.chevron_back,
                  label: 'Back',
                  onTap: () => Navigator.pop(context),
                ),
          done: done,
          onDone:
              onDone ?? () => Navigator.of(context, rootNavigator: true).pop(),
        ),
        Expanded(
          child: slivers != null
              ? CustomScrollView(
                  slivers: [
                    ...slivers!,
                    SliverPadding(
                      padding: EdgeInsets.only(bottom: 40 + _under(context)),
                    ),
                  ],
                )
              : ListView(
                  padding: EdgeInsets.only(
                    top: 8,
                    bottom: 40 + _under(context),
                  ),
                  children: children,
                ),
        ),
      ],
    ),
  );

  static double _under(BuildContext context) => math.max(
    MediaQuery.paddingOf(context).bottom,
    MediaQuery.viewInsetsOf(context).bottom,
  );
}

/// A sheet with pages of its own.
Future<void> showPages(BuildContext context, Widget first) => showSheet<void>(
  context,
  (_) => Navigator(
    onGenerateRoute: (_) =>
        PageRouteBuilder<void>(pageBuilder: (_, _, _) => first),
  ),
);

/// What a swipe along a row does.
class SwipeAction {
  const SwipeAction(this.icon, this.label, this.act);
  final IconData icon;
  final String label;
  final VoidCallback act;
}

/// A row that can be pushed aside. The further it goes, the further along the
/// list is the action that letting go does.
class Swipe extends StatefulWidget {
  const Swipe({
    super.key,
    this.right = const [],
    this.left = const [],
    required this.child,
  });

  /// Nearest first.
  final List<SwipeAction> right;
  final List<SwipeAction> left;
  final Widget child;
  @override
  State<Swipe> createState() => _SwipeState();
}

class _SwipeState extends State<Swipe> with SingleTickerProviderStateMixin {
  static const _step = 76.0, _far = 220.0;
  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  double _dx = 0, _from = 0;
  int _armed = 0;

  List<SwipeAction> get _side => _dx > 0 ? widget.right : widget.left;

  /// The second one is far off, so that a long swipe is not taken for it.
  int _at(double dx) => math.min(
    dx.abs() < _step
        ? 0
        : dx.abs() < _far
        ? 1
        : 2,
    _side.length,
  );

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _move(DragUpdateDetails d) {
    var dx = _dx + d.delta.dx;
    if (dx > 0 && widget.right.isEmpty || dx < 0 && widget.left.isEmpty) {
      dx = 0;
    }
    setState(() => _dx = dx);
    final armed = _at(dx);
    if (armed != _armed) unawaited(HapticFeedback.selectionClick());
    _armed = armed;
  }

  void _end([DragEndDetails? _]) {
    if (_dx == 0) return;
    final n = _at(_dx), act = n == 0 ? null : _side[n - 1].act;
    _armed = 0;
    _from = _dx;
    unawaited(_back.forward(from: 0));
    act?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final n = _at(_dx);
    final shown = _dx == 0 || _side.isEmpty ? null : _side[n == 0 ? 0 : n - 1];
    return GestureDetector(
      onHorizontalDragUpdate: _move,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _end,
      child: Stack(
        children: [
          if (shown != null)
            Positioned.fill(
              child: ColoredBox(
                color: n == 0 ? c.fill : c.ink,
                child: Align(
                  alignment: _dx > 0
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      textDirection: _dx > 0
                          ? TextDirection.ltr
                          : TextDirection.rtl,
                      children: [
                        Icon(
                          shown.icon,
                          size: 24,
                          color: n == 0 ? c.ink : c.paper,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          shown.label,
                          style: context.label.copyWith(
                            fontSize: 15,
                            color: n == 0 ? c.ink : c.paper,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dx, 0),
            child: _dx == 0
                ? widget.child
                : ColoredBox(color: c.paper, child: widget.child),
          ),
        ],
      ),
    );
  }
}
