import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'art.dart';
import 'paper.dart';
import 'theme.dart';
import 'app_scope.dart';

/// Shared components. The rules behind them are in docs/design-system.md.

/// "Schedule Work": the first half in ink, the second in light grey.
class TwoTone extends StatelessWidget {
  const TwoTone(this.first, this.second, {super.key, this.style, this.align});
  final String first;
  final String second;
  final TextStyle? style;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text.rich(
      TextSpan(
        text: first,
        children: [
          if (second.isNotEmpty)
            TextSpan(
              text: ' $second',
              style: TextStyle(color: context.ink.faint),
            ),
        ],
      ),
      textAlign: align,
      style: style ?? context.type.headlineLarge,
    ),
  );

  /// Splits any name so its last word is the light half.
  factory TwoTone.auto(String text, {Key? key, TextStyle? style}) {
    final at = text.trim().lastIndexOf(' ');
    return at <= 0
        ? TwoTone(text, '', key: key, style: style)
        : TwoTone(
            text.substring(0, at),
            text.substring(at + 1),
            key: key,
            style: style,
          );
  }
}

/// A square outlined card. [rule] draws the heavy bottom line. Without it the
/// card is a single control, with a control's round corners.
class LineCard extends StatelessWidget {
  const LineCard({
    super.key,
    required this.child,
    this.onTap,
    this.rule = true,
    this.padding = const EdgeInsets.all(16),
    this.color,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool rule;
  final EdgeInsets padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? c.surface,
        border: Border.all(color: c.line),
        borderRadius: rule ? null : Corners.large,
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: rule
              ? Border(bottom: BorderSide(color: c.ink, width: 2.5))
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: rule ? null : Corners.large,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

class IconTile extends StatelessWidget {
  const IconTile(
    this.icon, {
    super.key,
    this.color,
    this.size = 36,
    this.brand,
  });
  final IconData icon;

  /// The mark of a service instead of [icon].
  final Brand? brand;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: context.ink.tint,
      borderRadius: Corners.small,
    ),
    alignment: Alignment.center,
    child:
        brand ?? Icon(icon, size: size * .5, color: color ?? context.ink.ink),
  );
}

/// Anything that is pressed as a box. Like Todoist's buttons, it shrinks a
/// little and changes its fill while it is held.
class PressBox extends StatefulWidget {
  const PressBox({
    super.key,
    required this.child,
    required this.onTap,
    required this.fill,
    this.pressed,
    this.shape = const RoundedRectangleBorder(borderRadius: Corners.small),
    this.elevation = 0,
  });
  final Widget child;
  final VoidCallback? onTap;
  final Color fill;

  /// Laid over [fill] while held.
  final Color? pressed;
  final OutlinedBorder shape;
  final double elevation;

  @override
  State<PressBox> createState() => _PressBoxState();
}

class _PressBoxState extends State<PressBox> {
  bool _down = false;
  Timer? _release;

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  void _highlight(bool down) {
    _release?.cancel();
    if (down) {
      setState(() => _down = true);
    } else {
      // A quick tap ends before it can be seen, so it is held a moment longer.
      _release = Timer(Motion.press, () => setState(() => _down = false));
    }
  }

  @override
  Widget build(BuildContext context) => PressScale(
    down: _down,
    child: Material(
      color: widget.fill,
      shape: widget.shape,
      elevation: Paper.isOn ? 0 : widget.elevation,
      shadowColor: Colors.black38,
      child: InkWell(
        customBorder: widget.shape,
        highlightColor: Paper.isOn
            ? null
            : widget.pressed ?? context.ink.ink.withValues(alpha: .08),
        onTap: widget.onTap,
        onHighlightChanged: _highlight,
        child: widget.child,
      ),
    ),
  );
}

/// The filled button for a screen's one main action. [quiet] is the grey
/// second choice beside it.
class BlockButton extends StatelessWidget {
  const BlockButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.busy = false,
    this.quiet = false,
    this.danger = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool busy;
  final bool quiet;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final enabled = onPressed != null && !busy;
    final strong = danger ? c.danger : c.ink;
    final text = quiet ? strong : c.onInk;
    return Semantics(
      button: true,
      enabled: enabled,
      child: AnimatedOpacity(
        duration: Motion.of(context, Motion.press),
        opacity: enabled || busy ? 1 : .4,
        child: PressBox(
          fill: quiet ? context.quietFill : strong,
          pressed: text.withValues(alpha: quiet ? .08 : .18),
          shape: RoundedRectangleBorder(
            borderRadius: Corners.large,
            // The grey alone is too faint when more contrast is asked for.
            side: quiet && MediaQuery.highContrastOf(context)
                ? BorderSide(color: strong)
                : BorderSide.none,
          ),
          onTap: enabled ? onPressed : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: busy
                    ? Busy(color: text)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, size: 18, color: text),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              style: context.type.labelLarge?.copyWith(
                                color: text,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Something is going on. It turns, except on e-ink.
class Busy extends StatelessWidget {
  const Busy({super.key, this.color, this.line = false});
  final Color? color;

  /// A bar across the page instead of a small ring.
  final bool line;

  @override
  Widget build(BuildContext context) => Paper.isOn
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.hourglass, size: 18, color: color),
            const SizedBox(width: 8),
            Text(
              'Working',
              style: context.type.labelLarge?.copyWith(color: color),
            ),
          ],
        )
      : line
      ? const LinearProgressIndicator(minHeight: 2)
      : SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: color),
        );
}

/// "+ Add project" in the accent colour.
class PlusAction extends StatelessWidget {
  const PlusAction(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon = LucideIcons.plus,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      foregroundColor: context.ink.accent,
      overlayColor: context.ink.ink,
      textStyle: context.type.titleSmall,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15),
        const SizedBox(width: 6),
        Flexible(child: Text(label)),
      ],
    ),
  );
}

class QuietIcon extends StatelessWidget {
  const QuietIcon(
    this.icon, {
    super.key,
    required this.label,
    required this.onPressed,
    this.color,
    this.selected = false,
    this.size = 20,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: label,
    isSelected: selected,
    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    style: IconButton.styleFrom(
      backgroundColor: selected ? context.ink.tint : null,
    ),
    icon: Icon(
      icon,
      size: size,
      color: onPressed == null ? context.ink.faint : color ?? context.ink.ink,
    ),
  );
}

/// The round task checkbox. It fills and draws its tick on completion.
class CheckRing extends StatelessWidget {
  const CheckRing({
    super.key,
    required this.done,
    required this.onTap,
    required this.label,
    this.priority = 4,
    this.size = 20,
  });
  final bool done;
  final VoidCallback? onTap;
  final String label;
  final int priority;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = context.priorityColor(priority);
    final size = Paper.isOn ? this.size + 4 : this.size;
    return Semantics(
      checked: done,
      label: label,
      button: true,
      child: InkResponse(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                onTap!();
              },
        radius: 22,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.state),
              curve: Motion.curve,
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done
                    ? color
                    : priority < 4 && !Paper.isOn
                    ? color.withValues(alpha: .1)
                    : null,
                border: Border.all(
                  color: color,
                  width: priority < 4 ? 1.8 : 1.4,
                ),
              ),
              alignment: Alignment.center,
              // Without colors the number tells the priority.
              child: Paper.isOn && !done && priority < 4
                  ? Text(
                      '$priority',
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: size * .6,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    )
                  : AnimatedOpacity(
                      duration: Motion.of(context, Motion.state),
                      opacity: done ? 1 : 0,
                      child: Icon(
                        LucideIcons.check,
                        size: size * .65,
                        color: context.ink.surface,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Text tabs with a heavy underline below the active one.
class Segments<T> extends StatelessWidget {
  const Segments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.line)),
      ),
      child: Row(
        children: [
          for (final e in options.entries)
            Expanded(
              child: Semantics(
                button: true,
                selected: e.key == value,
                child: InkWell(
                  onTap: () => onChanged(e.key),
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.state),
                    constraints: const BoxConstraints(minHeight: 44),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          width: 2.5,
                          color: e.key == value ? c.ink : Colors.transparent,
                        ),
                      ),
                    ),
                    child: Text(
                      e.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.titleSmall?.copyWith(
                        color: e.key == value ? c.ink : c.body,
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

/// Asks for the kind of screen, on systems that run on both.
class ScreenChoice extends StatelessWidget {
  const ScreenChoice({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Segments<bool>(
      value: Paper.isOn,
      options: const {true: 'E-ink screen', false: 'Glass screen'},
      onChanged: (v) =>
          context.app.store.setSetting('screen', v ? 'eink' : 'glass'),
    ),
  );
}

/// A chip. Among choices, [selected] fills it. As a property of a new task it
/// is [muted] while empty, then shows its value with a cross to clear it.
class Pick extends StatelessWidget {
  const Pick({
    super.key,
    required this.label,
    this.icon,
    this.iconColor,
    this.textColor,
    this.selected = false,
    this.muted = false,
    this.compact = false,
    this.iconOnly = false,
    required this.onTap,
    this.onClear,
  });
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final Color? textColor;
  final bool selected;
  final bool muted;

  /// 34 px high. The caller gives it a touch area of at least 44 px.
  final bool compact;

  /// [label] is then only spoken.
  final bool iconOnly;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final text = selected
        ? c.onInk
        : muted
        ? c.body
        : textColor ?? c.ink;
    final height = compact ? 34.0 : 40.0;
    final side = compact ? 10.0 : 12.0;
    return Semantics(
      button: true,
      selected: selected,
      label: iconOnly ? label : null,
      child: PressBox(
        fill: selected ? c.ink : c.surface,
        pressed: text.withValues(alpha: selected ? .18 : .08),
        shape: RoundedRectangleBorder(
          borderRadius: compact ? Corners.small : Corners.large,
          side: BorderSide(color: selected ? c.ink : c.line),
        ),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Padding(
            padding: EdgeInsets.only(
              left: side,
              right: onClear == null ? side : 0,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null)
                  Icon(
                    icon,
                    size: compact ? 15 : 16,
                    color: selected ? text : iconColor ?? c.body,
                  ),
                if (icon != null && !iconOnly) const SizedBox(width: 7),
                if (!iconOnly)
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.labelMedium?.copyWith(color: text),
                    ),
                  ),
                if (onClear != null)
                  Semantics(
                    label: 'Remove $label',
                    button: true,
                    child: InkWell(
                      borderRadius: compact ? Corners.small : Corners.large,
                      onTap: onClear,
                      child: SizedBox(
                        width: 34,
                        height: height,
                        child: Icon(LucideIcons.x, size: 14, color: text),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class Gap extends StatelessWidget {
  const Gap(this.size, {super.key});
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: size);
}

/// A row in settings-like lists.
class Line extends StatelessWidget {
  const Line({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.leading,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.quiet = false,
    this.indent = 0,
    this.merge = true,
  });
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  /// For what is only a preview, such as a future repeat.
  final bool quiet;
  final double indent;

  /// False when [trailing] holds several buttons.
  final bool merge;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final color = danger
        ? c.danger
        : quiet
        ? c.body
        : c.ink;
    final row = InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: EdgeInsets.fromLTRB(indent, 8, 0, 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.line)),
        ),
        child: Row(
          children: [
            if (leading != null || icon != null) ...[
              leading ?? Icon(icon, size: 19, color: iconColor ?? color),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: context.type.bodyMedium?.copyWith(
                      color: color,
                      fontStyle: quiet && Paper.isOn ? FontStyle.italic : null,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(subtitle!, style: context.type.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ?trailing,
          ],
        ),
      ),
    );
    // One spoken item, unless the row ends in a button of its own.
    return merge && trailing is! QuietIcon ? MergeSemantics(child: row) : row;
  }
}

class SwitchLine extends StatelessWidget {
  const SwitchLine({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Line(
    title: title,
    subtitle: subtitle,
    onTap: onChanged == null ? null : () => onChanged!(!value),
    trailing: Switch(value: value, onChanged: onChanged),
  );
}

class CountText extends StatelessWidget {
  const CountText(this.count, {super.key});
  final int count;
  @override
  Widget build(BuildContext context) => count == 0
      ? const SizedBox()
      : Text('$count', style: context.type.labelMedium);
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.first,
    required this.second,
    required this.body,
    this.art = 'garden',
    this.action,
    this.onAction,
  });
  final String first;
  final String second;
  final String body;
  final String art;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Column(
      children: [
        Art(art, height: 160),
        const Gap(16),
        TwoTone(
          first,
          second,
          style: context.type.headlineMedium,
          align: TextAlign.center,
        ),
        const Gap(8),
        Text(body, textAlign: TextAlign.center, style: context.type.bodySmall),
        if (action != null) ...[
          const Gap(8),
          PlusAction(action!, onPressed: onAction),
        ],
      ],
    ),
  );
}

/// A page with the back button, actions and a large two-tone heading.
class Screen extends StatelessWidget {
  const Screen({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.slivers,
    this.children,
    this.floating,
    this.bottom,
    this.onRefresh,
    this.controller,
  }) : assert(slivers != null || children != null);

  final Widget title;
  final String? subtitle;
  final List<Widget> actions;
  final List<Widget>? slivers;
  final List<Widget>? children;
  final Widget? floating;
  final Widget? bottom;
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  static const side = 20.0;

  /// Lines longer than this are hard to follow on a tablet or a computer.
  static const readable = 760.0;

  @override
  Widget build(BuildContext context) {
    // Asks this page's own route, so a page opened on top does not count.
    final canPop = ModalRoute.canPopOf(context) ?? false;
    final content = SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Rings(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(side, 4, side, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  if (subtitle != null) ...[
                    const Gap(6),
                    Text(subtitle!, style: context.type.bodySmall),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (children != null)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: side),
            sliver: SliverList.list(children: children!),
          ),
        ...?slivers,
        SliverToBoxAdapter(
          child: SizedBox(height: floating == null ? 32 : 104),
        ),
      ],
    );
    Widget scroll = LayoutBuilder(
      builder: (context, box) => CustomScrollView(
        controller: controller,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.symmetric(
              horizontal: max(0, (box.maxWidth - readable) / 2),
            ),
            sliver: content,
          ),
        ],
      ),
    );
    // Pulling cannot be seen on e-ink, so a button does it there.
    final button = Paper.isOn && onRefresh != null;
    if (onRefresh != null && !button) {
      scroll = RefreshIndicator(
        onRefresh: onRefresh!,
        color: context.ink.ink,
        backgroundColor: context.ink.surface,
        child: scroll,
      );
    }
    return Scaffold(
      floatingActionButton: floating,
      bottomNavigationBar: bottom,
      appBar: canPop || actions.isNotEmpty || button
          ? AppBar(
              toolbarHeight: 52,
              automaticallyImplyLeading: false,
              leading: canPop
                  ? Center(
                      child: QuietIcon(
                        LucideIcons.chevronLeft,
                        label: 'Back',
                        size: 24,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    )
                  : null,
              actions: [
                if (button)
                  QuietIcon(
                    LucideIcons.refreshCw,
                    label: 'Refresh',
                    onPressed: () => unawaited(onRefresh!()),
                  ),
                ...actions,
                const SizedBox(width: 10),
              ],
            )
          : null,
      body: SafeArea(bottom: false, child: scroll),
    );
  }
}

/// Two-tone section heading with an optional trailing action.
class Heading extends StatelessWidget {
  const Heading(
    this.first,
    this.second, {
    super.key,
    this.trailing,
    this.count,
  });
  final String first;
  final String second;
  final Widget? trailing;
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          Expanded(
            child: TwoTone(first, second, style: context.type.headlineMedium),
          ),
          if (count != null) CountText(count!),
          ?trailing,
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------ sheets, toasts

/// Opens a bottom sheet that grows with its content and avoids the keyboard.
Future<T?> showSheet<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool tall = false,
}) => showModalBottomSheet<T>(
  context: context,
  // Above the tab bar, wherever the sheet was opened from.
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  sheetAnimationStyle: AnimationStyle(
    duration: Motion.of(context, Motion.move),
    reverseDuration: Motion.of(context, Motion.state),
  ),
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * (tall ? .94 : .86),
      ),
      child: Builder(builder: builder),
    ),
  ),
);

/// Title, scrolling content and an optional pinned footer.
class SheetBody extends StatelessWidget {
  const SheetBody({
    super.key,
    required this.title,
    this.second = '',
    required this.children,
    this.footer,
    this.trailing,
  });
  final String title;
  final String second;
  final List<Widget> children;
  final Widget? footer;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Screen.side, 14, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TwoTone(
                  title,
                  second,
                  style: context.type.headlineMedium,
                ),
              ),
              ?trailing,
              QuietIcon(
                LucideIcons.x,
                label: 'Close',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(Screen.side, 0, Screen.side, 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: children,
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Screen.side, 8, Screen.side, 12),
            child: footer,
          ),
      ],
    ),
  );
}

class SheetAction {
  const SheetAction(
    this.label,
    this.icon,
    this.run, {
    this.danger = false,
    this.selected = false,
    this.detail,
    this.color,
    this.brand,
  });
  final String label;
  final IconData icon;

  /// The mark of a service instead of [icon].
  final Brand? brand;
  final VoidCallback? run;
  final bool danger;
  final bool selected;
  final String? detail;
  final Color? color;
}

/// The app's one kind of menu: a titled list of labelled actions.
Future<void> showActions(
  BuildContext context,
  String title,
  List<SheetAction> actions,
) => showSheet<void>(
  context,
  (sheet) => SheetBody(
    title: title,
    children: [
      for (final a in actions)
        Semantics(
          selected: a.selected,
          child: Line(
            title: a.label,
            subtitle: a.detail,
            icon: a.icon,
            leading: a.brand,
            iconColor: a.color,
            danger: a.danger,
            trailing: a.selected
                ? const Icon(LucideIcons.check, size: 18)
                : null,
            onTap: a.run == null
                ? null
                : () {
                    Navigator.of(sheet).pop();
                    a.run!();
                  },
          ),
        ),
    ],
  ),
);

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool danger = true,
}) async =>
    await showSheet<bool>(
      context,
      (sheet) => SheetBody(
        title: title,
        footer: BlockButton(
          action,
          danger: danger,
          onPressed: () => Navigator.of(sheet).pop(true),
        ),
        children: [Text(body, style: context.type.bodySmall)],
      ),
    ) ??
    false;

/// Asks for one line of text. Returns null when dismissed.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String second = '',
  String value = '',
  String hint = '',
  String? note,
  String action = 'Save',
  bool obscure = false,
  bool allowEmpty = false,
  int maxLines = 1,
}) {
  final controller = TextEditingController(text: value);
  return showSheet<String>(
    context,
    (sheet) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final ready = allowEmpty || controller.text.trim().isNotEmpty;
        void submit() => Navigator.of(sheet).pop(controller.text.trim());
        return SheetBody(
          title: title,
          second: second,
          footer: BlockButton(action, onPressed: ready ? submit : null),
          children: [
            if (note != null) ...[
              Text(note, style: context.type.bodySmall),
              const Gap(12),
            ],
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: obscure,
              autocorrect: !obscure,
              maxLines: maxLines,
              decoration: InputDecoration(hintText: hint),
              onSubmitted: (_) => ready ? submit() : null,
            ),
          ],
        );
      },
    ),
  );
}

void toast(
  BuildContext context,
  String message, {
  String? name,
  String? detail,
  String? action,
  VoidCallback? onAction,
}) => toastOn(
  ScaffoldMessenger.of(context),
  message,
  name: name,
  detail: detail,
  action: action,
  onAction: onAction,
);

/// For use after an await, when the context may be gone. [name] follows the
/// message in semibold, like the label of a [PlusAction], so it stands out from
/// what happened to it, and [detail] comes last. All of this stays on one line.
void toastOn(
  ScaffoldMessengerState messenger,
  String message, {
  String? name,
  String? detail,
  String? action,
  VoidCallback? onAction,
}) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(
    SnackBar(
      content: name == null
          ? Text(message)
          : _NamedMessage(message, name, detail),
      duration: const Duration(seconds: 5),
      persist: false,
      action: action == null
          ? null
          : SnackBarAction(label: action, onPressed: onAction ?? () {}),
    ),
    snackBarAnimationStyle: Paper.isOn ? AnimationStyle.noAnimation : null,
  );

/// "Completed Call the bank, next Fri 25 Dec" on one line. A long name ends in
/// an ellipsis, so the detail behind it stays readable.
class _NamedMessage extends StatelessWidget {
  const _NamedMessage(this.message, this.name, this.detail);
  final String message;
  final String name;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    // Light, so the name stands out also where all text is a step heavier.
    // E-ink needs that step.
    final style = Paper.isOn
        ? null
        : const TextStyle(fontWeight: FontWeight.w400);
    final what = Text.rich(
      TextSpan(
        text: '$message ',
        style: style,
        children: [
          TextSpan(
            text: name.replaceAll(RegExp(r'\s+'), ' '),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (detail == null) return what;
    return MergeSemantics(
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            Flexible(child: what),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * .6),
              child: Text(
                ', $detail',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<T?> push<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

/// Lists and rows of chips can also be pulled with a mouse.
class PointerScroll extends MaterialScrollBehavior {
  const PointerScroll();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

/// Removes focus when the user taps unused space.
class DismissKeyboard extends StatelessWidget {
  const DismissKeyboard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    excludeFromSemantics: true,
    behavior: HitTestBehavior.translucent,
    onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
    child: child,
  );
}

/// Five stars, as many filled as earned.
class Stars extends StatelessWidget {
  const Stars(this.value, {super.key});
  final int value;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${min(value, 5)} of 5 stars',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 5; i++)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: Icon(
              i < value ? Icons.star : Icons.star_border,
              size: 17,
              color: context.ink.ink,
            ),
          ),
      ],
    ),
  );
}
