import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/store.dart';
import '../../focus/focus_controller.dart';

/// The mode for e-ink screens, on Android only. Black on white, nothing that
/// moves, and pages that turn instead of lists that scroll. The rules are in
/// the "Cadence" section of docs/design-system.md.
abstract final class Paper {
  /// The same for the whole app, so colours can be asked for anywhere.
  static bool isOn = false;

  static bool get isPossible =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool volumeKeys = false;

  /// Reads the setting. Called whenever the app is built.
  static void read(AppStore store, FocusController focus) {
    isOn = isPossible && store.setting<String>('screen') != 'glass';
    volumeKeys = store.setting<bool>('volume_keys') == true;
    focus.everyMinute = isOn;
    // A blinking cursor would refresh the screen twice a second. The name says
    // debug, but the switch works in every build.
    EditableText.debugDeterministicCursor = isOn;
  }

  static Widget wrap(BuildContext context, Widget child) => !isOn
      ? child
      : MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: true, highContrast: true),
          child: _PageKeys(child: child),
        );
}

/// Finishes the framework's own animations at once on e-ink.
class CadenceBinding extends WidgetsFlutterBinding {
  static CadenceBinding? _instance;
  static void ensureInitialized() => _instance ??= CadenceBinding();

  @override
  bool get disableAnimations => Paper.isOn || super.disableAnimations;
}

class PaperScroll extends MaterialScrollBehavior {
  const PaperScroll();

  /// Dragging a list would smear. [PageTurns] reads the finger instead.
  @override
  Set<PointerDeviceKind> get dragDevices => const {PointerDeviceKind.trackpad};

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, _) => child;

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => details.controller == null
      ? child
      : PageTurns(
          controller: details.controller!,
          axis: axisDirectionToAxis(details.direction),
          child: child,
        );
}

/// One swipe turns one page, without anything in between.
class PageTurns extends StatefulWidget {
  const PageTurns({
    super.key,
    required this.controller,
    required this.axis,
    required this.child,
  });
  final ScrollController controller;
  final Axis axis;
  final Widget child;

  /// The part of a page that stays visible, so the eye finds its place.
  static const overlap = .12;

  /// Where turning [by] pages ends. A calendar moves by as many whole pages as
  /// fit, such as the seven days of a strip. A list keeps a little overlap.
  static double target(ScrollMetrics m, int by) {
    final step =
        m.viewportDimension *
        switch (m) {
          PageMetrics(viewportFraction: final part) when part < 1 =>
            (1 / part + .01).floor() * part,
          PageMetrics(viewportFraction: final part) => part,
          _ => 1 - overlap,
        };
    return (m.pixels + by * step).clamp(m.minScrollExtent, m.maxScrollExtent);
  }

  @override
  State<PageTurns> createState() => _PageTurnsState();
}

class _PageTurnsState extends State<PageTurns> {
  static final _open = <_PageTurnsState>[];
  static const _threshold = 32.0;

  bool _longer = false;
  double? _moved;

  @override
  void initState() {
    super.initState();
    _open.add(this);
  }

  @override
  void dispose() {
    _open.remove(this);
    super.dispose();
  }

  /// Turns the list in front of the user. False when there is none.
  static bool turnFront(int by) {
    for (final list in _open.reversed) {
      if (list._longer &&
          list.widget.axis == Axis.vertical &&
          (ModalRoute.of(list.context)?.isCurrent ?? true) &&
          TickerMode.getValuesNotifier(list.context).value.enabled) {
        list._turn(by);
        return true;
      }
    }
    return false;
  }

  void _turn(int by) {
    final controller = widget.controller;
    if (controller.positions.length != 1) return;
    controller.jumpTo(PageTurns.target(controller.position, by));
  }

  void _drag(DragUpdateDetails d) {
    final moved = _moved;
    if (moved == null) return;
    final now = moved + d.primaryDelta!;
    _moved = now;
    if (now.abs() < _threshold) return;
    _moved = null;
    _turn(now < 0 ? 1 : -1);
  }

  bool _measured(ScrollMetricsNotification n) {
    if (n.depth == 0 && _longer != n.metrics.maxScrollExtent > 0) {
      setState(() => _longer = n.metrics.maxScrollExtent > 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final vertical = widget.axis == Axis.vertical;
    void start(DragStartDetails _) => _moved = 0;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _measured,
      child: GestureDetector(
        excludeFromSemantics: true,
        // A list that fits leaves the swipe to whatever is around it.
        onVerticalDragStart: _longer && vertical ? start : null,
        onVerticalDragUpdate: _longer && vertical ? _drag : null,
        onHorizontalDragStart: _longer && !vertical ? start : null,
        onHorizontalDragUpdate: _longer && !vertical ? _drag : null,
        child: CustomPaint(
          foregroundPainter: vertical
              ? _PlacePainter(
                  widget.controller,
                  Theme.of(context).colorScheme.primary,
                )
              : null,
          child: widget.child,
        ),
      ),
    );
  }
}

/// A plain bar at the edge that shows which part of the list is visible.
class _PlacePainter extends CustomPainter {
  _PlacePainter(this.controller, this.color) : super(repaint: controller);
  final ScrollController controller;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (controller.positions.length != 1) return;
    final p = controller.position;
    if (!p.hasContentDimensions || p.maxScrollExtent <= 0) return;
    final all = p.maxScrollExtent + p.viewportDimension;
    final height = size.height * p.viewportDimension / all;
    // The list of all days is too long to show a place in.
    if (height < 2) return;
    final top = size.height * p.pixels / all;
    canvas.drawRect(
      Rect.fromLTWH(size.width - 5, top, 3, height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_PlacePainter old) =>
      old.controller != controller || old.color != color;
}

/// The page buttons many e-ink devices have, and the volume keys if wanted.
class _PageKeys extends StatefulWidget {
  const _PageKeys({required this.child});
  final Widget child;
  @override
  State<_PageKeys> createState() => _PageKeysState();
}

class _PageKeysState extends State<_PageKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  bool _key(KeyEvent event) {
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.pageDown => 1,
      LogicalKeyboardKey.pageUp => -1,
      LogicalKeyboardKey.audioVolumeDown when Paper.volumeKeys => 1,
      LogicalKeyboardKey.audioVolumeUp when Paper.volumeKeys => -1,
      _ => 0,
    };
    if (by == 0) return false;
    if (event is KeyDownEvent) _PageTurnsState.turnFront(by);
    // Also the release, or the system would still change the volume.
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
