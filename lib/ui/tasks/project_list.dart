import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../core/tree_drop.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../common/theme.dart';
import 'project_screen.dart';

/// Every project below its parent. A long press picks one up: up and down
/// changes its place, to the side puts it in or takes it out of the one above.
class ProjectSliver extends StatefulWidget {
  const ProjectSliver({super.key});

  @override
  State<ProjectSliver> createState() => _ProjectSliverState();
}

class _ProjectSliverState extends State<ProjectSliver> {
  /// Sideways movement for one level.
  static const _step = 24.0;

  /// The project being dragged. What is inside it is hidden meanwhile.
  String? _held;
  int? _to;
  bool _tracking = false;
  int? _pointer;
  double _dx = 0;
  final _steps = ValueNotifier(0);
  Timer? _landing;

  /// How much the hidden rows take. It is added below the list, or a page at its
  /// end would scroll away under the finger.
  double _hidden = 0;
  final _rows = <String, BuildContext>{};

  @override
  void dispose() {
    _stopTracking();
    _landing?.cancel();
    _steps.dispose();
    super.dispose();
  }

  double _heightOf(String id) {
    final row = _rows[id];
    // Rows far outside the screen are not laid out.
    return row != null && row.mounted ? row.size!.height : 52;
  }

  void _start(String id) {
    HapticFeedback.mediumImpact();
    _landing?.cancel();
    _to = _pointer = null;
    _dx = 0;
    _steps.value = 0;
    // The list only tells about up and down.
    if (!_tracking) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_track);
      _tracking = true;
    }
    final tree = context.app.store.openProjectTree;
    final at = tree.indexWhere((r) => r.project.id == id);
    final depth = tree[at].depth;
    setState(() {
      _held = id;
      _hidden = tree
          .skip(at + 1)
          .takeWhile((r) => r.depth > depth)
          .fold(0, (sum, r) => sum + _heightOf(r.project.id));
    });
  }

  void _stopTracking() {
    if (!_tracking) return;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_track);
    _tracking = false;
  }

  void _track(PointerEvent e) {
    if (e is PointerMoveEvent && (_pointer ??= e.pointer) == e.pointer) {
      _dx += e.delta.dx;
      final steps = (_dx / _step).truncate();
      if (steps != _steps.value) HapticFeedback.selectionClick();
      _steps.value = steps;
    } else if ((e is PointerUpEvent || e is PointerCancelEvent) &&
        (_pointer ?? e.pointer) == e.pointer) {
      _stopTracking();
      // The list says nothing about a row that came back to its old place, so
      // this is as long as it takes to get there.
      _landing = Timer(const Duration(milliseconds: 260), _land);
    }
  }

  void _land() {
    _landing?.cancel();
    final id = _held;
    final to = _to;
    if (id == null || !mounted) return;
    setState(() {
      _held = null;
      _hidden = 0;
    });
    if (to != null) _drop(id, to);
  }

  void _drop(String id, int to) {
    final store = context.app.store;
    final tree = store.openProjectTree;
    final from = tree.indexWhere((r) => r.project.id == id);
    if (from < 0) return;
    final moved = tree[from].project;
    final (:parent, :after) = dropInTree(
      [
        for (final r in tree)
          TreeRow(
            r.project.id,
            r.depth,
            // Todoist cannot put a project into one it does not know.
            canHold:
                r.project.workspaceId == null &&
                (moved.isLocalOnly || !r.project.isLocalOnly),
          ),
      ],
      from,
      to,
      steps: _steps.value,
    );
    if (parent == store.project(moved.parentId)?.id &&
        after == _before(moved)) {
      return;
    }
    store.placeProject(id, parent: parent, after: after);
    if (parent != null && store.project(parent)!.isCollapsed) {
      store.updateProject(parent, {'is_collapsed': false});
    }
  }

  List<Project> _siblings(Project p) {
    final store = context.app.store;
    final parent = store.project(p.parentId)?.id;
    return [
      for (final (:project, depth: _) in store.projectTree)
        if (store.project(project.parentId)?.id == parent &&
            project.workspaceId == null)
          project,
    ];
  }

  String? _before(Project p) {
    final all = _siblings(p);
    final at = all.indexWhere((s) => s.id == p.id);
    return at < 1 ? null : all[at - 1].id;
  }

  /// The same without dragging, for screen readers.
  void _move(Project p, int by) {
    final all = _siblings(p);
    final at = all.indexWhere((s) => s.id == p.id);
    if (at + by < 0 || at + by >= all.length) return;
    all.removeAt(at);
    final before = at + by - 1;
    context.app.store.placeProject(
      p.id,
      parent: context.app.store.project(p.parentId)?.id,
      after: before < 0 ? null : all[before].id,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tree = context.store.openProjectTree;
    final held = tree.indexWhere((r) => r.project.id == _held);
    bool isInside(int i) =>
        held >= 0 &&
        i > held &&
        tree
            .skip(held + 1)
            .take(i - held)
            .every((r) => r.depth > tree[held].depth);
    final list = SliverReorderableList(
      itemCount: tree.length,
      onReorderStart: (i) => _start(tree[i].project.id),
      onReorderEnd: (to) => _to = to > held ? to - 1 : to,
      onReorderItem: (_, _) => _land(),
      proxyDecorator: (_, i, _) => Material(
        color: context.ink.surface,
        elevation: 6,
        shadowColor: Colors.black38,
        child: ValueListenableBuilder(
          valueListenable: _steps,
          builder: (context, steps, _) => TweenAnimationBuilder<double>(
            tween: Tween(end: (tree[i].depth + steps).clamp(0, 3).toDouble()),
            duration: Motion.of(context, Motion.press),
            curve: Motion.curve,
            builder: (_, depth, _) => _ProjectLine(tree[i], depth: depth),
          ),
        ),
      ),
      itemBuilder: (_, i) {
        final row = tree[i];
        final p = row.project;
        final key = ValueKey(p.id);
        if (isInside(i)) return SizedBox.shrink(key: key);
        final line = Builder(
          builder: (context) {
            _rows[p.id] = context;
            return _ProjectLine(row, depth: row.depth.toDouble());
          },
        );
        // Teams order their projects in folders, for everyone.
        if (p.workspaceId != null) return KeyedSubtree(key: key, child: line);
        return ReorderableDelayedDragStartListener(
          key: key,
          index: i,
          child: Semantics(
            customSemanticsActions: {
              const CustomSemanticsAction(label: 'Move up'): () => _move(p, -1),
              const CustomSemanticsAction(label: 'Move down'): () =>
                  _move(p, 1),
            },
            child: line,
          ),
        );
      },
    );
    return SliverMainAxisGroup(
      slivers: [
        list,
        SliverToBoxAdapter(child: SizedBox(height: _hidden)),
      ],
    );
  }
}

class _ProjectLine extends StatelessWidget {
  const _ProjectLine(this.row, {required this.depth});
  final ({Project project, int depth, bool isParent}) row;
  final double depth;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final p = row.project;
    final count = CountText(store.openCount(p.id));
    return Line(
      title: p.name,
      subtitle: p.isLocalOnly ? 'On this $deviceName' : null,
      icon: p.isShared ? LucideIcons.users : LucideIcons.hash,
      iconColor: projectColor(p),
      indent: depth * 20,
      merge: !row.isParent,
      trailing: !row.isParent
          ? count
          : Row(
              children: [
                QuietIcon(
                  p.isCollapsed
                      ? LucideIcons.chevronDown
                      : LucideIcons.chevronUp,
                  label: p.isCollapsed
                      ? 'Show sub-projects'
                      : 'Hide sub-projects',
                  color: context.ink.body,
                  size: 18,
                  onPressed: () => store.updateProject(p.id, {
                    'is_collapsed': !p.isCollapsed,
                  }),
                ),
                count,
              ],
            ),
      onTap: () => push(context, ProjectScreen(p.id)),
    );
  }
}
