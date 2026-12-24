import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models.dart';
import '../../data/store.dart' show GroupBy, SortBy;
import '../../services/csv.dart';
import '../common/app_scope.dart';
import 'board.dart';
import '../calendar/calendar_view.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'quick_add.dart';
import 'task_detail.dart' show CommentTile;
import 'task_list.dart';
import 'task_row.dart';
import '../common/theme.dart';
import 'today_screen.dart' show DoneHeading, DoneRow;
import 'view_options.dart';

class ProjectScreen extends StatefulWidget {
  const ProjectScreen(this.id, {super.key});
  final String id;
  @override
  State<ProjectScreen> createState() => _ProjectScreenState();
}

class _ProjectScreenState extends State<ProjectScreen> {
  final _selection = Selection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final project = store.project(widget.id);
    if (project == null) {
      return const Screen(
        title: TwoTone('Project', 'gone'),
        children: [Text('This project was archived or deleted.')],
      );
    }
    final options = store.viewOptions(project.id);
    final title = project.isInbox
        ? const TwoTone('Inbox', 'details')
        : TwoTone.auto(project.name);
    final actions = [
      if (project.isShared || project.isLocalOnly)
        Tooltip(
          message: project.isLocalOnly
              ? 'Kept on this $deviceName: your plan’s project limit is reached. '
                    'Its tasks are in your Todoist Inbox.'
              : 'Shared project',
          child: Icon(
            project.isLocalOnly ? LucideIcons.smartphone : LucideIcons.users,
            size: 18,
            color: context.ink.body,
          ),
        ),
      if (options.layout == 'list')
        SelectButton(
          _selection,
          enabled: store.projectTasks(project.id).isNotEmpty,
        ),
      OptionsButton(project.id, layouts: true),
      QuietIcon(
        LucideIcons.ellipsis,
        label: 'Project actions',
        onPressed: () => projectMenu(context, project),
      ),
    ];

    if (options.layout != 'list') {
      return Scaffold(
        appBar: AppBar(
          toolbarHeight: 52,
          titleSpacing: 0,
          leading: QuietIcon(
            LucideIcons.chevronLeft,
            label: 'Back',
            size: 24,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: DefaultTextStyle.merge(
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: project.isInbox
                ? Text('Inbox', style: context.type.titleLarge)
                : TwoTone.auto(project.name, style: context.type.titleLarge),
          ),
          actions: [...actions, const SizedBox(width: 10)],
        ),
        body: options.layout == 'calendar'
            ? CalendarView(projectId: project.id)
            : _board(project),
      );
    }

    final sections = store.sectionsOf(project.id);
    final tasks = store.arrange(store.projectTasks(project.id), options);
    final plainList =
        options.group == GroupBy.none && options.sort == SortBy.manual;
    final done = options.showCompleted
        ? store.recentlyCompleted
              .where((t) => t.projectId == project.id)
              .take(50)
              .toList()
        : const <Task>[];

    return ListenableBuilder(
      listenable: _selection,
      builder: (context, _) => Screen(
        title: title,
        subtitle: project.description.isEmpty ? null : project.description,
        actions: actions,
        onRefresh: store.isSignedIn ? store.sync : null,
        bottom: SelectionBar(
          _selection,
          all: () => _listed([
            for (final t in tasks)
              if (options.group != GroupBy.none ||
                  store.sectionsById[t.sectionId]?.isCollapsed != true)
                t,
          ]),
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.only(left: 8, right: 12),
            sliver: TaskSliver(
              selection: _selection,
              nested: true,
              showProject: false,
              onDrop: plainList
                  ? (id, block, order, index) => dropInSection(
                      store,
                      project.id,
                      id,
                      block,
                      order,
                      index,
                    )
                  : null,
              blocks: options.group == GroupBy.none
                  ? [
                      TaskBlock(
                        id: '',
                        tasks: tasks
                            .where(
                              (t) =>
                                  t.sectionId == null ||
                                  !sections.any((s) => s.id == t.sectionId),
                            )
                            .toList(),
                        footer: _addTask(project.id, null),
                      ),
                      for (final s in sections)
                        TaskBlock(
                          id: s.id,
                          tasks: s.isCollapsed
                              ? const []
                              : tasks
                                    .where((t) => t.sectionId == s.id)
                                    .toList(),
                          header: _sectionHeader(s, tasks),
                          footer: s.isCollapsed
                              ? null
                              : _addTask(project.id, s.id),
                        ),
                    ]
                  : groupedBlocks(store.group(tasks, options.group)),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverList.list(
              children: [
                if (tasks.isEmpty && sections.isEmpty)
                  EmptyState(
                    art: 'sitting',
                    first: project.isInbox ? 'Inbox' : 'A fresh',
                    second: project.isInbox ? 'zero' : 'start',
                    body: project.isInbox
                        ? 'New tasks land here until you sort them.'
                        : 'Add the first task, or import a template.',
                  ),
                if (options.group == GroupBy.none)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: PlusAction(
                      'Add section',
                      icon: LucideIcons.circlePlus,
                      onPressed: () => addSection(context, project.id),
                    ),
                  ),
                if (done.isNotEmpty)
                  DoneHeading(
                    'work',
                    count: done.length,
                    open: !options.foldCompleted,
                    onTap: () => store.setViewOptions(
                      project.id,
                      options.copyWith(foldCompleted: !options.foldCompleted),
                    ),
                  ),
                if (!options.foldCompleted)
                  for (final t in done) DoneRow(t, key: ValueKey(t.id)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// [tasks] and the sub-tasks shown below them.
  Iterable<String> _listed(List<Task> tasks) sync* {
    final store = context.app.store;
    for (final t in tasks) {
      yield t.id;
      if (!t.isCollapsed) yield* _listed(store.childrenOf(t.id));
    }
  }

  Widget _addTask(String projectId, String? sectionId) => Padding(
    padding: const EdgeInsets.only(left: 12),
    child: Align(
      alignment: Alignment.centerLeft,
      child: PlusAction(
        'Add task',
        onPressed: () =>
            showQuickAdd(context, projectId: projectId, sectionId: sectionId),
      ),
    ),
  );

  Widget _sectionHeader(Section s, List<Task> tasks) {
    final store = context.app.store;
    return Padding(
      padding: const EdgeInsets.only(left: 12, top: 20),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () =>
                  store.updateSection(s.id, {'is_collapsed': !s.isCollapsed}),
              child: Semantics(
                button: true,
                expanded: !s.isCollapsed,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TwoTone.auto(
                          s.name,
                          style: context.type.headlineMedium,
                        ),
                      ),
                      Icon(
                        s.isCollapsed
                            ? LucideIcons.chevronDown
                            : LucideIcons.chevronUp,
                        size: 18,
                        color: context.ink.body,
                      ),
                      const SizedBox(width: 13),
                    ],
                  ),
                ),
              ),
            ),
          ),
          CountText(tasks.where((t) => t.sectionId == s.id).length),
          QuietIcon(
            LucideIcons.ellipsis,
            label: 'Section actions',
            color: context.ink.body,
            onPressed: () => sectionMenu(context, s),
          ),
        ],
      ),
    );
  }

  Widget _board(Project project) {
    final store = context.store;
    final options = store.viewOptions(project.id);
    final tasks = store.arrange(store.projectTasks(project.id), options);
    final sections = store.sectionsOf(project.id);
    if (options.group != GroupBy.none) {
      return Board(
        columns: [
          for (final g in store.group(tasks, options.group))
            BoardColumn(id: g.id ?? '', title: g.title, tasks: g.tasks),
        ],
      );
    }
    return Board(
      columns: [
        for (final s in <Section?>[
          if (sections.isEmpty || tasks.any((t) => t.sectionId == null)) null,
          ...sections,
        ])
          BoardColumn(
            id: s?.id ?? '',
            title: s?.name ?? 'No section',
            tasks: tasks.where((t) => t.sectionId == s?.id).toList(),
            onMenu: s == null ? null : () => sectionMenu(context, s),
            onAdd: () =>
                showQuickAdd(context, projectId: project.id, sectionId: s?.id),
            onDrop: (id) =>
                store.moveTask(id, projectId: project.id, sectionId: s?.id),
          ),
      ],
      trailing: PlusAction(
        'Add section',
        onPressed: () => addSection(context, project.id),
      ),
    );
  }
}

Future<void> addSection(BuildContext context, String projectId) async {
  final store = context.app.store;
  final name = await askText(
    context,
    title: 'New',
    second: 'section',
    hint: 'Section name',
    action: 'Add section',
  );
  if (name != null) store.addSection(projectId, name);
}

Future<void> sectionMenu(BuildContext context, Section s) {
  final store = context.app.store;
  return showActions(context, s.name, [
    SheetAction('Rename', LucideIcons.pencil, () async {
      final name = await askText(
        context,
        title: 'Rename',
        second: 'section',
        value: s.name,
      );
      if (name != null) store.updateSection(s.id, {'name': name});
    }),
    SheetAction(
      'Archive',
      LucideIcons.archive,
      () => store.archiveSection(s.id),
    ),
    SheetAction('Delete', LucideIcons.trash2, () async {
      final count = store
          .projectTasks(s.projectId)
          .where((t) => t.sectionId == s.id)
          .length;
      if (count == 0 ||
          await confirm(
            context,
            title: 'Delete ${s.name}?',
            body: 'Its ${plural(count, 'task')} will be deleted too.',
            action: 'Delete section',
          )) {
        store.deleteSection(s.id);
      }
    }, danger: true),
  ]);
}

Future<void> projectMenu(BuildContext context, Project p) {
  final store = context.app.store;
  final messenger = ScaffoldMessenger.of(context);
  return showActions(context, p.name, [
    SheetAction(
      'Add section',
      LucideIcons.circlePlus,
      () => addSection(context, p.id),
    ),
    SheetAction(
      'Comments',
      LucideIcons.messageSquare,
      () => showSheet<void>(context, (_) => _ProjectComments(p.id), tall: true),
    ),
    if (!p.isInbox) ...[
      SheetAction(
        'Edit project',
        LucideIcons.pencil,
        () => editProject(context, project: p),
      ),
      SheetAction(
        p.isFavorite ? 'Remove from favourites' : 'Add to favourites',
        LucideIcons.star,
        () => store.updateProject(p.id, {'is_favorite': !p.isFavorite}),
      ),
      if (store.isSignedIn && !p.isLocalOnly)
        SheetAction('Invite someone', LucideIcons.userPlus, () async {
          final email = await askText(
            context,
            title: 'Invite to',
            second: 'project',
            hint: 'Email address',
            note: store.isVaultOn
                ? 'The people you invite do not have your key, so Todoist will '
                      'hold this project in readable form.'
                : null,
            action: 'Send invitation',
          );
          if (email == null) return;
          store.shareProject(p.id, email);
          toastOn(messenger, 'Invitation sent through Todoist');
        }),
    ],
    SheetAction(
      'Export as CSV template',
      LucideIcons.share2,
      () => go(shareText('${p.name}.csv', TaskCsv.export(store, p.id))),
      detail: 'Opens in Todoist too',
    ),
    SheetAction('Import from CSV', LucideIcons.download, () async {
      final text = await pickTextFile(messenger, const ['csv']);
      if (text == null) return;
      try {
        final count = TaskCsv.import(store, p.id, text);
        toastOn(messenger, 'Imported ${plural(count, 'task')}');
      } on FormatException catch (e) {
        toastOn(messenger, e.message);
      }
    }),
    if (!p.isInbox) ...[
      SheetAction('Archive', LucideIcons.archive, () {
        Navigator.of(context).maybePop();
        store.archiveProject(p.id);
      }),
      SheetAction('Delete', LucideIcons.trash2, () async {
        final navigator = Navigator.of(context);
        final ok = await confirm(
          context,
          title: 'Delete ${p.name}?',
          body:
              'Its ${plural(store.openCount(p.id), 'open task')} and any '
              'sub-projects will be deleted. This cannot be undone.',
          action: 'Delete project',
        );
        if (!ok) return;
        await navigator.maybePop();
        store.deleteProject(p.id);
      }, danger: true),
    ],
  ]);
}

Future<void> shareText(String name, String text) => SharePlus.instance.share(
  ShareParams(
    files: [
      XFile.fromData(
        utf8.encode(text),
        mimeType: name.endsWith('.csv') ? 'text/csv' : 'application/json',
        name: name.replaceAll(RegExp(r'[/\\:]'), '-'),
      ),
    ],
    fileNameOverrides: [name.replaceAll(RegExp(r'[/\\:]'), '-')],
  ),
);

Future<String?> pickTextFile(
  ScaffoldMessengerState messenger,
  List<String> extensions,
) async {
  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    return file == null
        ? null
        : utf8.decode(await file.readAsBytes(), allowMalformed: true);
  } catch (_) {
    toastOn(messenger, 'The file could not be read');
    return null;
  }
}

/// Creates a project, or edits [project].
Future<void> editProject(BuildContext context, {Project? project}) =>
    showSheet<void>(context, (_) => _ProjectEditor(project));

class _ProjectEditor extends StatefulWidget {
  const _ProjectEditor(this.project);
  final Project? project;
  @override
  State<_ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<_ProjectEditor> {
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  late String _color = widget.project?.color ?? 'charcoal';
  late bool _favorite = widget.project?.isFavorite ?? false;
  late String _layout = widget.project?.viewStyle ?? 'list';
  late String? _parent = widget.project?.parentId;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final store = context.app.store;
    final name = _name.text.trim();
    final p = widget.project;
    if (p == null) {
      store.addProject(
        name: name,
        color: _color,
        parentId: _parent,
        favorite: _favorite,
        viewStyle: _layout,
      );
    } else {
      store.updateProject(p.id, {
        if (name != p.name) 'name': name,
        if (_color != p.color) 'color': _color,
        if (_favorite != p.isFavorite) 'is_favorite': _favorite,
      });
      if (_layout != p.viewStyle) {
        store.setViewOptions(
          p.id,
          store.viewOptions(p.id).copyWith(layout: _layout),
        );
      }
      if (_parent != p.parentId) store.moveProject(p.id, _parent);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final parent = store.project(_parent);
    final local = widget.project == null && store.projectLimitReached;
    return SheetBody(
      title: widget.project == null ? 'New' : 'Edit',
      second: 'project',
      footer: ListenableBuilder(
        listenable: _name,
        builder: (context, _) => BlockButton(
          widget.project == null ? 'Add project' : 'Save',
          onPressed: _name.text.trim().isEmpty ? null : _save,
        ),
      ),
      children: [
        TextField(
          controller: _name,
          autofocus: widget.project == null,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Project name'),
        ),
        if (local)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Your ${store.planName} plan is at its project limit. This '
              'project will live on this $deviceName, and its tasks will be stored '
              'in your Todoist Inbox.',
              style: context.type.bodySmall,
            ),
          ),
        Line(
          title: 'Colour',
          icon: LucideIcons.palette,
          iconColor: namedColor(_color),
          subtitle: _color.replaceAll('_', ' '),
          onTap: () async {
            final c = await pickColor(context, _color);
            if (c != null) setState(() => _color = c);
          },
        ),
        Line(
          title: 'Inside',
          icon: LucideIcons.listTree,
          subtitle: parent?.name ?? 'No parent project',
          onTap: () => showActions(context, 'Inside', [
            SheetAction(
              'No parent project',
              LucideIcons.x,
              () => setState(() => _parent = null),
              selected: _parent == null,
            ),
            for (final (:project, depth: _) in store.projectTree)
              if (project.id != widget.project?.id)
                SheetAction(
                  project.name,
                  LucideIcons.hash,
                  () => setState(() => _parent = project.id),
                  selected: project.id == _parent,
                  color: projectColor(project),
                ),
          ]),
        ),
        SwitchLine(
          title: 'Favourite',
          value: _favorite,
          onChanged: (v) => setState(() => _favorite = v),
        ),
        const Gap(12),
        Wrap(
          spacing: 8,
          children: [
            for (final (id, label, icon) in const [
              ('list', 'List', LucideIcons.list),
              ('board', 'Board', LucideIcons.columns3),
              ('calendar', 'Calendar', LucideIcons.calendarDays),
            ])
              Pick(
                label: label,
                icon: icon,
                selected: _layout == id,
                onTap: () => setState(() => _layout = id),
              ),
          ],
        ),
      ],
    );
  }
}

class _ProjectComments extends StatefulWidget {
  const _ProjectComments(this.id);
  final String id;
  @override
  State<_ProjectComments> createState() => _ProjectCommentsState();
}

class _ProjectCommentsState extends State<_ProjectComments> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final comments = store.commentsOf(projectId: widget.id);
    return SheetBody(
      title: 'Project',
      second: 'comments',
      footer: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _text,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(hintText: 'Write a comment'),
            ),
          ),
          QuietIcon(
            LucideIcons.send,
            label: 'Send comment',
            color: context.ink.accent,
            onPressed: () {
              if (_text.text.trim().isEmpty) return;
              store.addComment(
                projectId: widget.id,
                content: _text.text.trim(),
              );
              _text.clear();
            },
          ),
        ],
      ),
      children: [
        if (comments.isEmpty)
          Text('No comments yet.', style: context.type.bodySmall),
        for (final c in comments) CommentTile(c),
      ],
    );
  }
}
