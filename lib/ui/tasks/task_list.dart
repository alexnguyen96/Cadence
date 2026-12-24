import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'task_actions.dart';
import 'task_row.dart';
import '../common/theme.dart';

/// One run of tasks below an optional header.
class TaskBlock {
  const TaskBlock({
    required this.id,
    required this.tasks,
    this.header,
    this.footer,
  });
  final String id;
  final Widget? header;
  final List<Task> tasks;
  final Widget? footer;
}

typedef TaskDrop = void Function(
  String taskId,
  String blockId,
  List<String> order,
  int index,
);

class _Entry {
  const _Entry(
    this.key,
    this.block, {
    this.task,
    this.widget,
    this.ghost = false,
  });
  final String key;
  final String block;
  final Task? task;
  final Widget? widget;
  final bool ghost;
}

/// Blocks of task rows as a sliver. With [onDrop], a long press picks a row up.
class TaskSliver extends StatefulWidget {
  const TaskSliver({
    super.key,
    required this.blocks,
    this.onDrop,
    this.showProject = true,
    this.showDay = true,
    this.nested = false,
    this.selection,
  });
  final List<TaskBlock> blocks;
  final TaskDrop? onDrop;
  final bool showProject;
  final bool showDay;

  /// Shows sub-tasks below their parent.
  final bool nested;
  final Selection? selection;

  @override
  State<TaskSliver> createState() => _TaskSliverState();
}

class _TaskSliverState extends State<TaskSliver> {
  /// Completed rows that stay a moment so their tick can be seen. The task
  /// itself is already completed in the store.
  final _ghosts = <String, ({Task task, String? after, String block})>{};
  final _timers = <Timer>[];

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  void _complete(Task t, String block, String? after) {
    if (!MediaQuery.disableAnimationsOf(context)) {
      _ghosts[t.id] = (task: t, after: after, block: block);
      _timers.add(
        Timer(const Duration(milliseconds: 420), () {
          if (mounted) setState(() => _ghosts.remove(t.id));
        }),
      );
    }
    TaskActions.complete(context, t);
  }

  List<_Entry> _entries() {
    final out = <_Entry>[];
    for (final b in widget.blocks) {
      if (b.header != null) {
        out.add(_Entry('header-${b.id}', b.id, widget: b.header));
      }
      final ghosts = _ghosts.values.where(
        (g) =>
            g.block == b.id &&
            // A repeating task may already be back at its next date.
            !b.tasks.any((t) => t.id == g.task.id),
      );
      void ghostsAfter(String? id) {
        for (final g in ghosts.where((g) => g.after == id)) {
          out.add(
            _Entry('ghost-${g.task.id}', b.id, task: g.task, ghost: true),
          );
        }
      }

      ghostsAfter(null);
      for (final t in b.tasks) {
        out.add(_Entry('${b.id}-${t.id}', b.id, task: t));
        ghostsAfter(t.id);
      }
      if (b.footer != null) {
        out.add(_Entry('footer-${b.id}', b.id, widget: b.footer));
      }
    }
    return out;
  }

  Widget _build(List<_Entry> entries, int i) {
    final e = entries[i];
    if (e.widget != null) return e.widget!;
    var before = i - 1;
    while (before >= 0 && entries[before].ghost) {
      before--;
    }
    final previous = before < 0 ? null : entries[before].task;
    return TaskBranch(
      e.task!,
      done: e.ghost,
      nested: widget.nested && !e.ghost,
      showProject: widget.showProject,
      showDay: widget.showDay,
      selection: widget.selection,
      onComplete: e.ghost
          ? null
          : () => _complete(e.task!, e.block, previous?.id),
    );
  }

  void _reorder(List<_Entry> entries, int from, int to) {
    final moved = entries[from];
    final list = [...entries]..removeAt(from);
    final at = to.clamp(0, list.length);
    list.insert(at, moved);
    // The block is the one whose rows now surround the task.
    final index = list.indexOf(moved);
    final block = index == 0 ? widget.blocks.first.id : list[index - 1].block;
    final order = <String>[];
    var position = 0;
    for (final e in list) {
      if (identical(e, moved)) {
        position = order.length;
        order.add(e.task!.id);
      } else if (e.block == block && e.task != null && !e.ghost) {
        order.add(e.task!.id);
      }
    }
    widget.onDrop!(moved.task!.id, block, order, position);
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries();
    final selecting = widget.selection?.isActive == true;
    if (widget.onDrop == null || selecting) {
      return SliverList.builder(
        itemCount: entries.length,
        itemBuilder: (_, i) => KeyedSubtree(
          key: ValueKey(entries[i].key),
          child: _build(entries, i),
        ),
      );
    }
    return SliverReorderableList(
      itemCount: entries.length,
      onReorderItem: (from, to) => _reorder(entries, from, to),
      onReorderStart: (_) => HapticFeedback.mediumImpact(),
      proxyDecorator: (child, _, _) => Material(
        color: context.ink.surface,
        elevation: 6,
        shadowColor: Colors.black38,
        child: child,
      ),
      itemBuilder: (_, i) {
        final e = entries[i];
        final child = _build(entries, i);
        return e.task == null || e.ghost
            ? KeyedSubtree(key: ValueKey(e.key), child: child)
            : ReorderableDelayedDragStartListener(
                key: ValueKey(e.key),
                index: i,
                child: child,
              );
      },
    );
  }
}

/// A row with its sub-tasks below it.
class TaskBranch extends StatelessWidget {
  const TaskBranch(
    this.task, {
    super.key,
    this.depth = 0,
    this.done = false,
    this.nested = true,
    this.showProject = false,
    this.showDay = true,
    this.selection,
    this.onComplete,
  });
  final Task task;
  final int depth;
  final bool done;
  final bool nested;
  final bool showProject;
  final bool showDay;
  final Selection? selection;
  final VoidCallback? onComplete;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final children = nested ? store.childrenOf(task.id) : const <Task>[];
    final open = !task.isCollapsed;
    Widget row() => TaskRow(
      task,
      done: done,
      indent: depth,
      showProject: showProject,
      showDay: showDay,
      selection: selection,
      onComplete: onComplete,
      expanded: children.isEmpty ? null : open,
      onExpand: () => store.updateTask(task.id, {'is_collapsed': open}),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selection == null)
          row()
        else
          ListenableBuilder(listenable: selection!, builder: (_, _) => row()),
        if (open && depth < 5)
          for (final child in children)
            TaskBranch(
              child,
              key: ValueKey(child.id),
              depth: depth + 1,
              showProject: showProject,
              showDay: showDay,
              selection: selection,
            ),
      ],
    );
  }
}

/// Bulk actions, shown at the bottom while tasks are selected.
class SelectionBar extends StatelessWidget {
  const SelectionBar(this.selection, {super.key, this.all});
  final Selection selection;

  /// Every task currently listed, for "Select all".
  final Iterable<String> Function()? all;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) {
      if (!selection.isActive) return const SizedBox();
      final c = context.ink;
      final store = context.store;
      final ids = selection.ids.where((id) => store.task(id) != null).toList();

      // [action] says whether it did something. If not, because the user closed
      // the sheet, the tasks stay selected.
      VoidCallback? run(FutureOr<bool> Function() action) => ids.isEmpty
          ? null
          : () async {
              if (await action()) selection.clear();
            };

      return DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.ink, width: 2.5)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    QuietIcon(
                      LucideIcons.x,
                      label: 'Cancel selection',
                      onPressed: selection.clear,
                    ),
                    Expanded(
                      child: Text(
                        ids.isEmpty
                            ? 'Tap tasks to select them'
                            : '${ids.length} selected',
                        style: context.type.titleSmall,
                      ),
                    ),
                    if (all != null)
                      PlusAction(
                        'Select all',
                        icon: LucideIcons.listChecks,
                        onPressed: () => selection.addAll(all!()),
                      ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    QuietIcon(
                      LucideIcons.check,
                      label: 'Complete',
                      onPressed: run(() {
                        // Sub-tasks first, or they are gone with their parent.
                        ids.sort(
                          (a, b) =>
                              store.depthOf(b).compareTo(store.depthOf(a)),
                        );
                        final tokens = [
                          for (final id in ids) ?store.completeTask(id),
                        ];
                        toast(
                          context,
                          'Completed ${plural(tokens.length, 'task')}',
                          action: 'Undo',
                          onAction: () => tokens.reversed.forEach(store.undo),
                        );
                        return true;
                      }),
                    ),
                    QuietIcon(
                      LucideIcons.calendarClock,
                      label: 'Schedule',
                      onPressed: run(() async {
                        final choice = await pickDue(context);
                        if (choice == null) return false;
                        for (final id in ids) {
                          TaskActions.setDue(store, id, choice);
                        }
                        return true;
                      }),
                    ),
                    QuietIcon(
                      LucideIcons.folder,
                      label: 'Move',
                      onPressed: run(() => TaskActions.move(context, ids)),
                    ),
                    QuietIcon(
                      LucideIcons.flag,
                      label: 'Priority',
                      onPressed: run(() async {
                        var picked = false;
                        await pickPriority(context, 0, (p) {
                          picked = true;
                          for (final id in ids) {
                            store.updateTask(id, {'priority': p});
                          }
                        });
                        return picked;
                      }),
                    ),
                    QuietIcon(
                      LucideIcons.tag,
                      label: 'Labels',
                      onPressed: run(() async {
                        final chosen = await pickLabels(context, const []);
                        if (chosen == null) return false;
                        for (final id in ids) {
                          store.updateTask(id, {
                            'labels': {
                              ...?store.task(id)?.labels,
                              ...chosen,
                            }.toList(),
                          });
                        }
                        return true;
                      }),
                    ),
                    QuietIcon(
                      LucideIcons.trash2,
                      label: 'Delete',
                      color: ids.isEmpty ? null : c.danger,
                      onPressed: run(() async {
                        final messenger = ScaffoldMessenger.of(context);
                        final count = plural(ids.length, 'task');
                        final ok = await confirm(
                          context,
                          title: 'Delete $count?',
                          body: 'Sub-tasks and future repeats are deleted too.',
                          action: 'Delete',
                        );
                        if (!ok) return false;
                        final tokens = [
                          for (final id in store.topmost(ids))
                            store.deleteTask(id),
                        ];
                        toastOn(
                          messenger,
                          'Deleted $count',
                          action: 'Undo',
                          onAction: () => tokens.reversed.forEach(store.undo),
                        );
                        return true;
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Starts and ends picking tasks for a bulk change.
class SelectButton extends StatelessWidget {
  const SelectButton(this.selection, {super.key, required this.enabled});
  final Selection selection;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) => QuietIcon(
      LucideIcons.listChecks,
      label: selection.isActive ? 'Cancel selection' : 'Select tasks',
      selected: selection.isActive,
      onPressed: selection.isActive
          ? selection.clear
          : enabled
          ? selection.begin
          : null,
    ),
  );
}

/// Reorders within a list and moves between sections in one drop.
void dropInSection(
  AppStore store,
  String projectId,
  String taskId,
  String blockId,
  List<String> order,
  int index,
) {
  final section = blockId.isEmpty ? null : blockId;
  if (store.task(taskId)?.sectionId != section) {
    store.moveTask(taskId, projectId: projectId, sectionId: section);
  }
  store.reorderTasks(order, index);
}
