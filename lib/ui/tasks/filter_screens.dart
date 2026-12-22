import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../data/store.dart' show GroupBy, TaskGroup;
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'quick_add.dart';
import 'task_list.dart';
import 'task_row.dart';
import '../common/theme.dart';
import 'view_options.dart';

class FiltersScreen extends StatelessWidget {
  const FiltersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    return Screen(
      title: const TwoTone('Filters and', 'labels'),
      children: [
        Heading(
          'Your',
          'filters',
          trailing: PlusAction(
            'Add filter',
            onPressed: () => editFilter(context),
          ),
        ),
        if (store.filters.isEmpty)
          Text(
            'A filter collects tasks from every project, like "p1 & 7 days".',
            style: context.type.bodySmall,
          ),
        for (final f in store.filters)
          Line(
            title: f.name,
            subtitle: f.query,
            icon: LucideIcons.funnel,
            iconColor: namedColor(f.color),
            onTap: () => push(context, FilterScreen(f.id)),
            trailing: QuietIcon(
              LucideIcons.ellipsis,
              label: '${f.name} actions',
              color: context.ink.body,
              onPressed: () => filterMenu(context, f),
            ),
          ),
        Heading(
          'Your',
          'labels',
          trailing: PlusAction(
            'Add label',
            onPressed: () async {
              final name = await askText(
                context,
                title: 'New',
                second: 'label',
                hint: 'Label name',
                action: 'Add label',
              );
              if (name != null) store.addLabel(name.replaceAll(' ', '_'));
            },
          ),
        ),
        for (final l in store.labels)
          Line(
            title: l.name,
            icon: LucideIcons.tag,
            iconColor: namedColor(l.color),
            onTap: () => push(context, LabelScreen(l.name)),
            trailing: QuietIcon(
              LucideIcons.ellipsis,
              label: '${l.name} actions',
              color: context.ink.body,
              onPressed: () => _labelMenu(context, l),
            ),
          ),
      ],
    );
  }

  Future<void> _labelMenu(BuildContext context, Label l) {
    final store = context.app.store;
    return showActions(context, l.name, [
      SheetAction('Rename', LucideIcons.pencil, () async {
        final name = await askText(
          context,
          title: 'Rename',
          second: 'label',
          value: l.name,
        );
        if (name != null) {
          store.updateLabel(l.id, {'name': name.replaceAll(' ', '_')});
        }
      }),
      SheetAction('Colour', LucideIcons.palette, () async {
        final c = await pickColor(context, l.color);
        if (c != null) store.updateLabel(l.id, {'color': c});
      }),
      SheetAction(
        l.isFavorite ? 'Remove from favourites' : 'Add to favourites',
        LucideIcons.star,
        () => store.updateLabel(l.id, {'is_favorite': !l.isFavorite}),
      ),
      SheetAction('Delete', LucideIcons.trash2, () async {
        if (await confirm(
          context,
          title: 'Delete ${l.name}?',
          body: 'It is removed from every task. The tasks stay.',
          action: 'Delete label',
        )) {
          store.deleteLabel(l.id);
        }
      }, danger: true),
    ]);
  }
}

Future<void> filterMenu(BuildContext context, SavedFilter f) {
  final store = context.app.store;
  return showActions(context, f.name, [
    SheetAction(
      'Edit filter',
      LucideIcons.pencil,
      () => editFilter(context, filter: f),
    ),
    SheetAction(
      f.isFavorite ? 'Remove from favourites' : 'Add to favourites',
      LucideIcons.star,
      () => store.updateFilter(f.id, {'is_favorite': !f.isFavorite}),
    ),
    SheetAction(
      'Delete',
      LucideIcons.trash2,
      () => store.deleteFilter(f.id),
      danger: true,
    ),
  ]);
}

class LabelScreen extends StatelessWidget {
  const LabelScreen(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final tasks = store.tasks.where((t) => t.labels.contains(name)).toList();
    return _ResultScreen(
      view: 'label:$name',
      title: TwoTone('@$name', 'tasks'),
      groups: [(title: '', id: null, tasks: tasks)],
      emptyText: 'No open task has this label.',
      onAdd: () => showQuickAdd(context, label: name),
    );
  }
}

class FilterScreen extends StatelessWidget {
  const FilterScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final filter = store.filters
        .where((f) => f.id == store.resolve(id))
        .firstOrNull;
    if (filter == null) {
      return const Screen(
        title: TwoTone('Filter', 'gone'),
        children: [Text('This filter was deleted.')],
      );
    }
    var groups = const <TaskGroup>[];
    String? error;
    try {
      groups = store.runFilter(filter.query);
    } on FormatException catch (e) {
      error = e.message;
    }
    return _ResultScreen(
      view: 'filter:${filter.id}',
      title: TwoTone.auto(filter.name),
      subtitle: filter.query,
      groups: groups,
      error: error,
      emptyText: 'No task matches right now.',
      action: QuietIcon(
        LucideIcons.ellipsis,
        label: 'Filter actions',
        onPressed: () => filterMenu(context, filter),
      ),
    );
  }
}

class _ResultScreen extends StatefulWidget {
  const _ResultScreen({
    required this.view,
    required this.title,
    required this.groups,
    required this.emptyText,
    this.subtitle,
    this.error,
    this.action,
    this.onAdd,
  });
  final String view;
  final Widget title;
  final String? subtitle;
  final List<TaskGroup> groups;
  final String? error;
  final String emptyText;
  final Widget? action;
  final VoidCallback? onAdd;

  @override
  State<_ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<_ResultScreen> {
  final _selection = Selection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final options = store.viewOptions(widget.view);
    final groups = <TaskGroup>[
      for (final g in widget.groups)
        (title: g.title, id: g.id, tasks: store.arrange(g.tasks, options)),
    ];
    final shown = options.group == GroupBy.none
        // One query needs no heading above its results.
        ? groups.length == 1
              ? [(title: '', id: null, tasks: groups.first.tasks)]
              : groups
        : store.group(
            {for (final g in groups) ...g.tasks}.toList(),
            options.group,
          );
    final empty = groups.every((g) => g.tasks.isEmpty);
    return ListenableBuilder(
      listenable: _selection,
      builder: (context, _) => Screen(
        title: widget.title,
        subtitle: widget.subtitle,
        actions: [OptionsButton(widget.view), ?widget.action],
        bottom: SelectionBar(
          _selection,
          all: () => [for (final g in shown) ...g.tasks.map((t) => t.id)],
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.only(left: 8, right: 12),
            sliver: TaskSliver(
              blocks: groupedBlocks(shown),
              selection: _selection,
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverList.list(
              children: [
                if (widget.error != null)
                  Text(
                    'This filter cannot be read: ${widget.error}',
                    style: context.type.bodySmall?.copyWith(
                      color: context.ink.danger,
                    ),
                  )
                else if (empty)
                  EmptyState(
                    first: 'All',
                    second: 'clear',
                    body: widget.emptyText,
                  ),
                if (widget.onAdd != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PlusAction('Add task', onPressed: widget.onAdd),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> editFilter(BuildContext context, {SavedFilter? filter}) =>
    showSheet<void>(context, (_) => _FilterEditor(filter), tall: true);

class _FilterEditor extends StatefulWidget {
  const _FilterEditor(this.filter);
  final SavedFilter? filter;
  @override
  State<_FilterEditor> createState() => _FilterEditorState();
}

class _FilterEditorState extends State<_FilterEditor> {
  late final _name = TextEditingController(text: widget.filter?.name);
  late final _query = TextEditingController(text: widget.filter?.query);
  late String _color = widget.filter?.color ?? 'charcoal';
  late bool _favorite = widget.filter?.isFavorite ?? false;

  static const _examples = {
    'today | overdue': 'Due today or late',
    '(p1 | p2) & 14 days': 'Important in the next two weeks',
    'no date & !subtask': 'Not planned yet',
    '@email & today': 'One label, today',
    '#Work & !assigned': 'In one project, for nobody',
    'search: invoice': 'Contains a word',
    'created before: -30 days': 'Older than a month',
    'deadline before: +7 days': 'Deadlines coming up',
    'has estimate & not focused': 'Planned but not started',
    'blocked': 'Waiting for another task',
    'overdue, today, tomorrow': 'Three lists in one view',
  };

  @override
  void dispose() {
    _name.dispose();
    _query.dispose();
    super.dispose();
  }

  void _save() {
    final store = context.app.store;
    final f = widget.filter;
    if (f == null) {
      store.addFilter(
        _name.text.trim(),
        _query.text.trim(),
        color: _color,
        favorite: _favorite,
      );
    } else {
      store.updateFilter(f.id, {
        'name': _name.text.trim(),
        'query': _query.text.trim(),
        'color': _color,
        'is_favorite': _favorite,
      });
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final query = _query.text.trim();
    String? error;
    int? count;
    if (query.isNotEmpty) {
      try {
        count = {for (final g in store.runFilter(query)) ...g.tasks}.length;
      } on FormatException catch (e) {
        error = e.message;
      }
    }
    return SheetBody(
      title: widget.filter == null ? 'New' : 'Edit',
      second: 'filter',
      footer: BlockButton(
        widget.filter == null ? 'Add filter' : 'Save',
        onPressed: _name.text.trim().isEmpty || count == null ? null : _save,
      ),
      children: [
        TextField(
          controller: _name,
          onChanged: (_) => setState(() {}),
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Name'),
        ),
        const Gap(10),
        TextField(
          controller: _query,
          onChanged: (_) => setState(() {}),
          autocorrect: false,
          minLines: 1,
          maxLines: 4,
          decoration: InputDecoration(
            hintText: 'Query, like "p1 & 7 days"',
            errorText: error,
            helperText: count == null
                ? null
                : 'Matches ${plural(count, 'task')}',
          ),
        ),
        if (widget.filter == null && store.filterLimitReached)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Your ${store.planName} plan is at its filter limit, so this one '
              'is kept on this $deviceName.',
              style: context.type.bodySmall,
            ),
          ),
        Line(
          title: 'Colour',
          icon: LucideIcons.palette,
          iconColor: namedColor(_color),
          onTap: () async {
            final c = await pickColor(context, _color);
            if (c != null) setState(() => _color = c);
          },
        ),
        SwitchLine(
          title: 'Favourite',
          value: _favorite,
          onChanged: (v) => setState(() => _favorite = v),
        ),
        const Heading('Try', 'these'),
        for (final e in _examples.entries)
          Line(
            title: e.key,
            subtitle: e.value,
            onTap: () => setState(() => _query.text = e.key),
          ),
      ],
    );
  }
}
