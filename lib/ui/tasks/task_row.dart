import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'task_actions.dart';
import '../common/theme.dart';
import '../common/paper.dart';

/// Tasks picked for a bulk change. It may be active with none picked yet.
class Selection extends ChangeNotifier {
  final ids = <String>{};
  bool _active = false;
  bool get isActive => _active;

  void begin([String? id]) {
    _active = true;
    if (id != null) ids.add(id);
    notifyListeners();
  }

  void toggle(String id) {
    ids.contains(id) ? ids.remove(id) : ids.add(id);
    notifyListeners();
  }

  void addAll(Iterable<String> more) {
    ids.addAll(more);
    notifyListeners();
  }

  void clear() {
    ids.clear();
    _active = false;
    notifyListeners();
  }
}

class TaskRow extends StatelessWidget {
  const TaskRow(
    this.task, {
    super.key,
    this.showProject = true,
    this.showDay = true,
    this.done = false,
    this.expanded,
    this.onExpand,
    this.onComplete,
    this.selection,
    this.indent = 0,
  });

  final Task task;
  final bool showProject;

  /// False where the list itself already says the day.
  final bool showDay;
  final bool done;

  /// Null when sub-tasks are not shown in place.
  final bool? expanded;
  final VoidCallback? onExpand;
  final VoidCallback? onComplete;
  final Selection? selection;
  final int indent;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final t = task;
    final selecting = selection?.isActive == true;
    final selected = selection?.ids.contains(t.id) == true;
    final title = plain(t.title);
    // Opaque, because swiping uncovers buttons behind the row.
    final ground = ModalRoute.of(context) is ModalBottomSheetRoute
        ? c.surface
        : c.canvas;

    void open() => selecting
        ? selection!.toggle(t.id)
        : go(TaskActions.open(context, t.id));

    final row = Semantics(
      selected: selecting ? selected : null,
      customSemanticsActions: done || selecting
          ? null
          : {
              const CustomSemanticsAction(label: 'Focus'): () =>
                  go(TaskActions.focus(context, t)),
              const CustomSemanticsAction(label: 'Schedule'): () =>
                  go(TaskActions.schedule(context, t)),
              const CustomSemanticsAction(label: 'More actions'): () =>
                  go(TaskActions.menu(context, t)),
              const CustomSemanticsAction(label: 'Delete'): () =>
                  go(TaskActions.delete(context, t)),
            },
      child: Material(
        color: selected ? c.tint : ground,
        child: InkWell(
          onTap: done ? null : open,
          onSecondaryTap: done || selecting
              ? null
              : () => go(TaskActions.menu(context, t)),
          child: Padding(
            padding: EdgeInsets.only(left: indent * 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (selecting)
                  SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      selected ? LucideIcons.squareCheck : LucideIcons.square,
                      size: 20,
                      color: selected ? c.ink : c.body,
                    ),
                  )
                else if (t.isUncompletable)
                  SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: c.body,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  )
                else
                  CheckRing(
                    done: done,
                    priority: t.priority,
                    label: 'Complete $title',
                    onTap: done
                        ? null
                        : onComplete ?? () => TaskActions.complete(context, t),
                  ),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: c.line)),
                    ),
                    padding: const EdgeInsets.only(top: 11, bottom: 11),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedDefaultTextStyle(
                          duration: Motion.of(context, Motion.state),
                          style: context.type.bodyMedium!.copyWith(
                            color: done ? c.body : c.ink,
                            decoration: done
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                          child: Text(title),
                        ),
                        if (t.description.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              plain(t.description).split('\n').first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.type.bodySmall,
                            ),
                          ),
                        TaskMeta(t, showProject: showProject, showDay: showDay),
                      ],
                    ),
                  ),
                ),
                if (expanded != null)
                  QuietIcon(
                    expanded! ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                    label: expanded! ? 'Hide sub-tasks' : 'Show sub-tasks',
                    color: c.body,
                    size: 18,
                    onPressed: onExpand,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (done || selecting) return row;
    return SwipeReveal(
      leading: [
        RevealAction(
          'Focus',
          LucideIcons.timer,
          c.ink,
          () => TaskActions.focus(context, t),
        ),
      ],
      trailing: [
        RevealAction(
          'Schedule',
          LucideIcons.calendarClock,
          c.body,
          () => TaskActions.schedule(context, t),
        ),
        RevealAction(
          'More',
          LucideIcons.ellipsis,
          c.ink,
          () => TaskActions.menu(
            context,
            t,
            onSelect: selection == null ? null : () => selection!.begin(t.id),
          ),
        ),
        RevealAction(
          'Delete',
          LucideIcons.trash2,
          c.danger,
          () => TaskActions.delete(context, t),
        ),
      ],
      child: row,
    );
  }
}

/// The line of small icons below a title.
class TaskMeta extends StatelessWidget {
  const TaskMeta(
    this.task, {
    super.key,
    this.showProject = true,
    this.showDay = true,
  });
  final Task task;
  final bool showProject;
  final bool showDay;

  @override
  Widget build(BuildContext context) {
    final c = context.ink;
    final store = context.store;
    final t = task;
    final due = t.due;
    final late = t.isOverdue(store.clock());
    final progress = store.progressOf(t.id);
    final comments = store.commentCounts[t.id] ?? 0;
    final project = store.project(t.projectId);
    final blocked = t.blockedBy.any((id) => store.task(id) != null);

    final parts = <Widget>[
      if (due != null && (showDay || due.hasTime || due.isRecurring || late))
        _Meta(
          late && Paper.isOn
              ? LucideIcons.triangleAlert
              : due.isRecurring
              ? LucideIcons.repeat
              : LucideIcons.calendar,
          showDay || late
              ? context.dueText(t)
              : due.hasTime
              ? context.timeText(t)
              : 'Repeats',
          color: late
              ? c.danger
              : due.day == store.today
              ? c.accent
              : c.body,
        ),
      if (t.deadline != null)
        _Meta(
          LucideIcons.target,
          'Due by ${friendlyDay(t.deadline!, store.today)}',
          color: t.deadline!.isBefore(addDays(store.today, 2))
              ? c.danger
              : c.body,
        ),
      if (progress.total > 0)
        _Meta(
          LucideIcons.check,
          '${progress.done}/${progress.total}',
          label: '${progress.done} of ${progress.total} sub-tasks done',
        ),
      if (comments > 0)
        _Meta(
          LucideIcons.messageSquare,
          '$comments',
          label: plural(comments, 'comment'),
        ),
      if (t.estimate != null || t.focusCount > 0)
        _Meta(
          LucideIcons.timer,
          t.estimate == null
              ? '${t.focusCount}'
              : '${t.focusCount}/${t.estimate}',
          label: t.estimate == null
              ? plural(t.focusCount, 'focus round')
              : '${t.focusCount} of ${t.estimate} focus rounds',
        ),
      if (blocked) const _Meta(LucideIcons.ban, 'Blocked'),
      if (t.responsibleUid != null)
        _Meta(LucideIcons.user, store.personName(t.responsibleUid)),
      for (final l in t.labels)
        _Meta(LucideIcons.tag, l, color: labelColor(store, l)),
      if (showProject && project != null)
        _Meta(
          project.isInbox ? LucideIcons.inbox : LucideIcons.hash,
          project.name,
          iconColor: projectColor(project),
        ),
    ];
    return parts.isEmpty
        ? const SizedBox()
        : Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(spacing: 12, runSpacing: 4, children: parts),
          );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.icon, this.text, {this.color, this.iconColor, this.label});
  final IconData icon;
  final String text;
  final Color? color;
  final Color? iconColor;
  final String? label;

  @override
  Widget build(BuildContext context) {
    // Label colours can be too pale for text, so only the icon carries them.
    final c = context.ink;
    final semantic = color == c.danger || color == c.accent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: iconColor ?? color ?? c.body),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            semanticsLabel: label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.type.labelMedium?.copyWith(
              fontSize: Paper.isOn ? 14 : 12.5,
              color: semantic ? color : c.body,
              // Where red and the accent cannot be seen, weight stands in.
              fontWeight: semantic && Paper.isOn ? FontWeight.w800 : null,
            ),
          ),
        ),
      ],
    );
  }
}

class RevealAction {
  const RevealAction(this.label, this.icon, this.color, this.run);
  final String label;
  final IconData icon;
  final Color color;
  final void Function() run;
}

/// Horizontal swipes uncover buttons. A swipe never performs an action itself.
class SwipeReveal extends StatefulWidget {
  const SwipeReveal({
    super.key,
    required this.child,
    this.leading = const [],
    this.trailing = const [],
  });
  final Widget child;
  final List<RevealAction> leading;
  final List<RevealAction> trailing;

  @override
  State<SwipeReveal> createState() => _SwipeRevealState();
}

class _SwipeRevealState extends State<SwipeReveal> {
  static const _threshold = 48.0;
  double _offset = 0;
  bool _dragging = false;

  static double _width(List<RevealAction> actions) =>
      actions.isEmpty ? 0 : (actions.length * 48.0).clamp(72, 144);

  void _set(double value) => setState(() {
    _dragging = false;
    _offset = value;
  });

  @override
  Widget build(BuildContext context) {
    final lead = _width(widget.leading);
    final trail = _width(widget.trailing);
    final actions = _offset > 0 ? widget.leading : widget.trailing;
    return TapRegion(
      onTapOutside: _offset == 0 ? null : (_) => _set(0),
      child: GestureDetector(
        onHorizontalDragUpdate: (d) => setState(() {
          _dragging = true;
          _offset = (_offset + d.delta.dx).clamp(-trail, lead);
        }),
        onHorizontalDragEnd: (_) {
          final open = _offset.abs() >= _threshold;
          if (open) HapticFeedback.selectionClick();
          _set(
            !open
                ? 0
                : _offset > 0
                ? lead
                : -trail,
          );
        },
        onHorizontalDragCancel: () => _set(0),
        child: ClipRect(
          child: Stack(
            children: [
              if (_offset != 0)
                Positioned.fill(
                  child: Align(
                    alignment: _offset > 0
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: SizedBox(
                      width: _offset > 0 ? lead : trail,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final a in actions)
                            Expanded(
                              child: Semantics(
                                button: true,
                                child: Material(
                                  color: a.color,
                                  child: InkWell(
                                    onTap: () {
                                      _set(0);
                                      a.run();
                                    },
                                    child: Tooltip(
                                      message: a.label,
                                      child: Icon(
                                        a.icon,
                                        size: 20,
                                        color: context.ink.onInk,
                                        semanticLabel: a.label,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              AnimatedContainer(
                // Keeps the row's state while its neighbours come and go.
                key: const ValueKey('row'),
                duration: _dragging
                    ? Duration.zero
                    : Motion.of(context, Motion.state),
                curve: Motion.curve,
                transform: Matrix4.translationValues(_offset, 0, 0),
                child: IgnorePointer(
                  ignoring: _offset != 0 && !_dragging,
                  child: widget.child,
                ),
              ),
              // While open, a tap on the row closes it instead of opening it.
              if (_offset != 0 && !_dragging)
                Positioned(
                  left: _offset > 0 ? lead : 0,
                  right: _offset > 0 ? 0 : trail,
                  top: 0,
                  bottom: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _set(0),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
