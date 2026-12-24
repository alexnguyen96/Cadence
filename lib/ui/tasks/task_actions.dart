import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart';
import '../../focus/focus_controller.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'quick_add.dart';
import 'task_detail.dart';

/// Every way to act on a task, shared by rows, boards, calendar and details.
abstract final class TaskActions {
  static void complete(BuildContext context, Task task) {
    final store = context.app.store;
    final token = store.completeTask(task.id);
    if (token == null) return;
    toast(
      context,
      token.message,
      name: plain(task.title),
      detail: token.next == null ? null : 'next ${token.next}',
      action: 'Undo',
      onAction: () => store.undo(token),
    );
  }

  static Future<bool> delete(BuildContext context, Task task) async {
    final store = context.app.store;
    final messenger = ScaffoldMessenger.of(context);
    final children = store.childrenOf(task.id).length;
    if (task.due?.isRecurring == true || children > 0) {
      final ok = await confirm(
        context,
        title: 'Delete this task?',
        body: [
          if (task.due?.isRecurring == true)
            'It repeats (${task.due!.string}). All future repeats go too.',
          if (children > 0)
            'Its ${plural(children, 'sub-task')} will be deleted as well.',
        ].join(' '),
        action: 'Delete',
      );
      if (!ok) return false;
    }
    final token = store.deleteTask(task.id);
    toastOn(
      messenger,
      'Deleted',
      name: plain(task.title),
      action: 'Undo',
      onAction: () => store.undo(token),
    );
    return true;
  }

  static Future<void> schedule(BuildContext context, Task task) async {
    final store = context.app.store;
    final choice = await pickDue(
      context,
      due: task.due,
      minutes: task.durationMinutes,
    );
    if (choice == null) return;
    setDue(store, task.id, choice);
  }

  static void setDue(AppStore store, String id, DateChoice choice) {
    final match = choice.match;
    store.updateTask(id, {
      'due': match,
      if (match != null) 'duration': match.durationMinutes,
    });
  }

  /// False when no place was chosen.
  static Future<bool> move(BuildContext context, List<String> ids) async {
    final store = context.app.store;
    final place = await pickPlace(
      context,
      projectId: ids.length == 1 ? store.task(ids.first)?.projectId : null,
    );
    if (place == null) return false;
    for (final id in store.topmost(ids)) {
      store.moveTask(
        id,
        projectId: place.projectId,
        sectionId: place.sectionId,
      );
    }
    return true;
  }

  static Future<void> focus(BuildContext context, Task task) async {
    final focus = context.app.focus;
    final messenger = ScaffoldMessenger.of(context);
    final active = focus.active;
    if (active != null &&
        !active.isWaiting &&
        active.phase == FocusPhase.work &&
        active.taskId != task.id) {
      final ok = await confirm(
        context,
        title: 'Switch focus?',
        body:
            'You are focusing on "${plain(focus.task?.title ?? 'something else')}". '
            'The time so far is saved.',
        action: 'Switch',
        danger: false,
      );
      if (!ok) return;
    }
    if (active?.taskId != task.id || active!.isWaiting) {
      focus.start(taskId: task.id);
    } else if (active.isPaused) {
      focus.resume();
    }
    toastOn(messenger, 'Focusing on', name: plain(task.title));
  }

  static Future<void> open(BuildContext context, String id) =>
      showSheet<void>(context, (_) => TaskDetail(id), tall: true);

  static Future<void> menu(
    BuildContext context,
    Task task, {
    VoidCallback? onSelect,
  }) {
    final store = context.app.store;
    return showActions(context, plain(task.title), [
      SheetAction(
        'Focus on this',
        LucideIcons.timer,
        () => focus(context, task),
      ),
      SheetAction(
        'Schedule',
        LucideIcons.calendarClock,
        () => schedule(context, task),
        detail: context.dueText(task),
      ),
      SheetAction(
        'Priority',
        LucideIcons.flag,
        () => pickPriority(
          context,
          task.priority,
          (p) => store.updateTask(task.id, {'priority': p}),
        ),
      ),
      SheetAction('Labels', LucideIcons.tag, () async {
        final chosen = await pickLabels(context, task.labels);
        if (chosen != null) store.updateTask(task.id, {'labels': chosen});
      }, detail: task.labels.join(', ')),
      SheetAction(
        'Move to project',
        LucideIcons.folder,
        () => move(context, [task.id]),
        detail: store.project(task.projectId)?.name,
      ),
      SheetAction(
        'Add sub-task',
        LucideIcons.listTree,
        () => showQuickAdd(context, parentId: task.id),
      ),
      SheetAction('Duplicate', LucideIcons.copy, () {
        store.duplicateTask(task.id);
      }),
      if (!isLocalId(task.id) && store.isSignedIn)
        SheetAction('Copy Todoist link', LucideIcons.link, () {
          Clipboard.setData(
            ClipboardData(text: 'https://app.todoist.com/app/task/${task.id}'),
          );
          toast(context, 'Link copied');
        }),
      if (onSelect != null)
        SheetAction('Select several', LucideIcons.listChecks, onSelect),
      SheetAction(
        'Delete',
        LucideIcons.trash2,
        () => delete(context, task),
        danger: true,
      ),
    ]);
  }
}
