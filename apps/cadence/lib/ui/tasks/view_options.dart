import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart' show GroupBy, SortBy, TaskGroup, ViewOptions;
import '../common/app_scope.dart';
import '../common/kit.dart';
import 'task_list.dart';
import '../common/theme.dart';

const _groups = {
  GroupBy.none: 'None',
  GroupBy.date: 'Date',
  GroupBy.priority: 'Priority',
  GroupBy.label: 'Label',
  GroupBy.project: 'Project',
  GroupBy.section: 'Section',
  GroupBy.assignee: 'Person',
};
const _sorts = {
  SortBy.manual: 'My order',
  SortBy.date: 'Date',
  SortBy.deadline: 'Deadline',
  SortBy.priority: 'Priority',
  SortBy.name: 'Name',
  SortBy.added: 'Date added',
};

/// Layout, grouping, sorting and filters of one view.
Future<void> editViewOptions(
  BuildContext context,
  String view, {
  bool layouts = false,
}) => showSheet<void>(context, (context) {
  final store = context.store;
  final o = store.viewOptions(view);
  void set(ViewOptions next) => store.setViewOptions(view, next);
  Widget picks<T>(
    String title,
    Map<T, String> options,
    T value,
    ValueChanged<T> onPicked,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Gap(14),
      Text(title, style: context.type.labelMedium),
      const Gap(8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final e in options.entries)
            Pick(
              label: e.value,
              selected: e.key == value,
              onTap: () => onPicked(e.key),
            ),
        ],
      ),
    ],
  );
  return SheetBody(
    title: 'View',
    second: 'options',
    trailing: o.isDefault
        ? null
        : TextButton(
            onPressed: () => set(ViewOptions(layout: o.layout)),
            child: const Text('Reset'),
          ),
    children: [
      if (layouts)
        picks(
          'Layout',
          const {'list': 'List', 'board': 'Board', 'calendar': 'Calendar'},
          o.layout,
          (v) => set(o.copyWith(layout: v)),
        ),
      picks('Group by', _groups, o.group, (v) => set(o.copyWith(group: v))),
      picks('Sort by', _sorts, o.sort, (v) => set(o.copyWith(sort: v))),
      if (o.sort != SortBy.manual)
        SwitchLine(
          title: 'Reverse order',
          value: o.descending,
          onChanged: (v) => set(o.copyWith(descending: v)),
        ),
      picks(
        'Priority',
        const {null: 'All', 1: 'P1', 2: 'P2', 3: 'P3', 4: 'P4'},
        o.priority,
        (v) => set(o.copyWith(priority: () => v)),
      ),
      if (store.labelNames.isNotEmpty)
        picks(
          'Label',
          {null: 'All', for (final l in store.labelNames) l: l},
          o.label,
          (v) => set(o.copyWith(label: () => v)),
        ),
      const Gap(8),
      if (layouts)
        SwitchLine(
          title: 'Show completed tasks',
          value: o.showCompleted,
          onChanged: (v) => set(o.copyWith(showCompleted: v)),
        ),
    ],
  );
}, tall: true);

class OptionsButton extends StatelessWidget {
  const OptionsButton(this.view, {super.key, this.layouts = false});
  final String view;
  final bool layouts;

  @override
  Widget build(BuildContext context) => QuietIcon(
    LucideIcons.slidersHorizontal,
    label: 'View options',
    selected: !context.store.viewOptions(view).isDefault,
    onPressed: () => editViewOptions(context, view, layouts: layouts),
  );
}

/// Blocks for tasks grouped the way the user asked for.
List<TaskBlock> groupedBlocks(List<TaskGroup> groups) => [
  for (final g in groups)
    TaskBlock(
      id: g.id ?? g.title,
      tasks: g.tasks,
      header: g.title.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Heading(g.title, '', count: g.tasks.length),
            ),
    ),
];

List<Task> withoutNested(List<Task> tasks) {
  final ids = {for (final t in tasks) t.id};
  return tasks.where((t) => !ids.contains(t.parentId)).toList();
}
