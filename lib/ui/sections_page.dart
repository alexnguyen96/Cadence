import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/settings.dart';
import 'episodes.dart' show Handle;
import 'home.dart';
import 'theme.dart';
import 'widgets.dart';

/// Puts the rows of a page in order, and hides some.
class SectionsPage extends StatelessWidget {
  const SectionsPage(this.title, this.page, this.all, {super.key});
  final String title;
  final String page;
  final List<Section> all;

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => SheetPage(
        title,
        const [],
        slivers: [
          _Lines(s, page, all, (x) => (x.label, null)),
          const _Note(
            'Drag to put them in order. A section without books does not show.',
          ),
        ],
      ),
    );
  }
}

/// Puts the tabs in order, hides some, and has their names written or not.
class TabsPage extends StatelessWidget {
  const TabsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final others = HomeTab.shown(s).where((p) => p != HomeTab.search);
        return SheetPage(
          'Tabs',
          const [],
          slivers: [
            _Lines(
              s,
              HomeTab.key,
              HomeTab.values,
              (p) => (p.label, p.icon),
              stays: (p) => others.length == 1 && p == others.single,
            ),
            const _Note(
              'Drag to put them in order. Cadence opens with the first. One '
              'besides Search always stays, as it leads to the settings.',
            ),
            SliverPadding(
              padding: const EdgeInsets.only(top: 22),
              sliver: SliverToBoxAdapter(
                child: Group(
                  children: [
                    SwitchRow(
                      'Names Below the Icons',
                      s.tabNames,
                      (v) => s.tabNames = v,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(32, 7, 32, 0),
    sliver: SliverToBoxAdapter(
      child: Text(text, style: context.note.copyWith(height: 1.3)),
    ),
  );
}

/// What a page has, one below the other, to be dragged and hidden.
class _Lines<T extends Enum> extends StatelessWidget {
  const _Lines(this.s, this.page, this.all, this.face, {this.stays});
  final Settings s;
  final String page;
  final List<T> all;
  final (String, IconData?) Function(T) face;

  /// Whether one cannot be hidden now.
  final bool Function(T)? stays;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final rows = s.arranged(page, all), hidden = s.hiddenRows;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: c.fill.withValues(alpha: c.dark ? 1 : .75),
          border: c.edge,
          borderRadius: BorderRadius.circular(10),
        ),
        sliver: SliverReorderableList(
          itemCount: rows.length,
          onReorderItem: (a, b) => s.arrange(
            page,
            [...rows]
              ..removeAt(a)
              ..insert(b, rows[a]),
          ),
          proxyDecorator: (child, _, _) => DecoratedBox(
            decoration: BoxDecoration(
              color: c.fill,
              border: c.edge,
              borderRadius: BorderRadius.circular(10),
            ),
            child: child,
          ),
          itemBuilder: (context, i) {
            final key = '$page:${rows[i].name}';
            final (name, icon) = face(rows[i]);
            return _Line(
              key: ValueKey(key),
              index: i,
              name: name,
              icon: icon,
              shown: !hidden.contains(key),
              onShown: stays?.call(rows[i]) ?? false
                  ? null
                  : (on) => s.hideRow(key, !on),
            );
          },
        ),
      ),
    );
  }
}

/// One of them, with an eye that is closed while the page goes without it.
class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.index,
    required this.name,
    required this.icon,
    required this.shown,
    required this.onShown,
  });
  final int index;
  final String name;
  final IconData? icon;
  final bool shown;

  /// Null for one that has to stay, which has no eye.
  final ValueChanged<bool>? onShown;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, color = shown ? c.ink : c.dim;
    return Container(
      height: 52,
      margin: const EdgeInsets.only(left: 16),
      padding: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(
        border: index == 0
            ? null
            : Border(top: BorderSide(color: c.hair, width: .5)),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            SizedBox(width: 26, child: Icon(icon, size: 22, color: color)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.label.copyWith(color: color),
            ),
          ),
          if (onShown case final onShown?)
            IconTap(
              shown ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
              label: '${shown ? 'Hide' : 'Show'} $name',
              size: 22,
              color: color,
              onTap: () => onShown(!shown),
            ),
          Handle(index),
        ],
      ),
    );
  }
}
