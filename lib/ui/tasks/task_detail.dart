import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models.dart';
import '../../core/quick_add.dart';
import '../../data/store.dart';
import '../../services/notifier.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'quick_add.dart';
import 'task_actions.dart';
import 'task_list.dart';
import 'words.dart';
import '../common/theme.dart';
import '../../core/device.dart';

const taskStatuses = {'todo': 'To do', 'doing': 'Doing', 'waiting': 'Waiting'};

class TaskDetail extends StatefulWidget {
  const TaskDetail(this.id, {super.key});
  final String id;

  @override
  State<TaskDetail> createState() => _TaskDetailState();
}

class _TaskDetailState extends State<TaskDetail> {
  late AppStore _store;
  final _title = WordController();

  /// Words of the title that mean nothing, first of all those it was saved with.
  final _plain = PlainWords();

  /// Names picked from the suggestions, so clearing them takes them out again.
  final _inserted = <String>{};

  /// What was typed and is applied already, or about to be.
  String? _handled;
  final _note = TextEditingController();
  final _comment = TextEditingController();
  final _titleFocus = FocusNode();
  final _noteFocus = FocusNode();
  bool _uploading = false;
  bool _filled = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => _plain.follow(_title.text));
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus) return _saveText();
      final t = _store.task(widget.id);
      // A project may have got the name of a word since.
      if (t != null && _title.text == t.content) _settle(t);
    });
    _noteFocus.addListener(() {
      if (!_noteFocus.hasFocus) _saveText();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = context.store;
    final t = _store.task(widget.id);
    if (t == null) return;
    // Follow edits made elsewhere, but never while the user is typing.
    if (!_filled || !_titleFocus.hasFocus && _title.text != t.content) {
      _title.text = t.content;
      _settle(t);
    }
    if (!_filled || !_noteFocus.hasFocus && _note.text != t.description) {
      _note.text = t.description;
    }
    _filled = true;
  }

  @override
  void dispose() {
    _saveText();
    _title.dispose();
    _note.dispose();
    _comment.dispose();
    _titleFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  /// Only words typed after this count.
  void _settle(Task t) {
    _handled = null;
    _inserted.clear();
    _plain.settle(wordParser(_store), t.content, projectId: t.projectId);
  }

  QuickAddResult _read(Task t) =>
      t.isShut || _title.text.trim() == t.content.trim()
      ? QuickAddResult(content: t.content)
      : wordParser(_store).parse(
          _title.text,
          ignored: _plain.counts,
          onlyDates: _plain.keepsDatesPlain ? _inserted : null,
          projectId: t.projectId,
        );

  void _saveText() {
    final t = _store.task(widget.id);
    if (t == null) return;
    final title = _title.text.trim();
    final note = _note.text.trimRight();
    final read = _read(t);
    final result = title.isEmpty || title == t.content || title == _handled
        ? null
        : read.tokens.isEmpty
        ? QuickAddResult(content: title)
        : read;
    _handled = title;
    if (result == null && note == t.description) return;
    // Focus can be lost while the tree is being torn down.
    scheduleMicrotask(() {
      if (note != t.description) {
        _store.updateTask(widget.id, {'description': note});
      }
      if (result != null) _store.editFromQuickAdd(widget.id, result);
    });
  }

  void _update(Json changes) => _store.updateTask(widget.id, changes);

  // ------------------------------------------------------------ comments

  void _send() {
    final text = _comment.text.trim();
    if (text.isEmpty) return;
    _store.addComment(taskId: widget.id, content: text);
    setState(_comment.clear);
  }

  Future<void> _attach() async {
    final messenger = ScaffoldMessenger.of(context);
    final api = _store.api;
    if (api == null) {
      toastOn(messenger, 'Files need a Todoist account');
      return;
    }
    if (_store.isVaultOn &&
        !await confirm(
          context,
          title: 'Files are not locked',
          body:
              'Your key locks text. A file you attach is stored in Todoist as '
              'it is, with its name.',
          action: 'Choose a file',
          danger: false,
        )) {
      return;
    }
    final file = await FilePicker.pickFile();
    if (file == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final attachment = await api.upload(
        'uploads',
        await file.readAsBytes(),
        file.name,
      );
      _store.addComment(
        taskId: widget.id,
        content: _comment.text.trim(),
        attachment: attachment,
      );
      _comment.clear();
    } catch (e) {
      toastOn(messenger, 'The file could not be uploaded: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final t = store.task(widget.id);
    if (t == null) {
      return SheetBody(
        title: 'All',
        second: 'done',
        children: [
          Text(
            'This task was completed or deleted.',
            style: context.type.bodySmall,
          ),
        ],
      );
    }
    final c = context.ink;
    final project = store.project(t.projectId);
    final section = store.sectionsById[t.sectionId];
    final parent = t.parentId == null ? null : store.task(t.parentId!);
    final children = store.childrenOf(t.id);
    final reminders = store.remindersOf(t.id);
    final comments = store.commentsOf(taskId: t.id);
    final blockers = [for (final id in t.blockedBy) ?store.task(id)];
    final links = linksIn('${t.content} ${t.description}');

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Screen.side - 8, 8, 10, 0),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => TaskActions.move(context, [t.id]),
                      style: TextButton.styleFrom(
                        foregroundColor: c.body,
                        textStyle: context.type.labelMedium,
                      ),
                      icon: Icon(
                        project?.isInbox == true
                            ? LucideIcons.inbox
                            : LucideIcons.hash,
                        size: 15,
                        color: projectColor(project),
                      ),
                      label: Text(
                        [project?.name ?? 'Inbox', ?section?.name].join(' / '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                QuietIcon(
                  LucideIcons.ellipsis,
                  label: 'More actions',
                  onPressed: () => TaskActions.menu(context, t),
                ),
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
              padding: const EdgeInsets.fromLTRB(8, 0, Screen.side, 16),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (parent != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: PlusAction(
                        plain(parent.title),
                        icon: LucideIcons.arrowUp,
                        onPressed: () {
                          Navigator.of(context).pop();
                          go(TaskActions.open(context, parent.id));
                        },
                      ),
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (t.isUncompletable)
                      const SizedBox(width: 12)
                    else
                      CheckRing(
                        done: false,
                        priority: t.priority,
                        size: 24,
                        label: 'Complete task',
                        onTap: () {
                          TaskActions.complete(context, t);
                          if (store.task(t.id) == null) {
                            Navigator.of(context).pop();
                          }
                        },
                      ),
                    Expanded(
                      child: TextField(
                        controller: _title,
                        focusNode: _titleFocus,
                        onChanged: (_) => setState(() {}),
                        maxLines: null,
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.sentences,
                        style: context.type.headlineMedium,
                        decoration: _bare('Task name', vertical: 7),
                      ),
                    ),
                  ],
                ),
                ..._words(t),
                Padding(
                  padding: const EdgeInsets.only(left: 44),
                  child: TextField(
                    controller: _note,
                    focusNode: _noteFocus,
                    maxLines: null,
                    style: context.type.bodyMedium?.copyWith(color: c.body),
                    decoration: _bare('Description'),
                  ),
                ),
                for (final link in links)
                  Padding(
                    padding: const EdgeInsets.only(left: 40),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: PlusAction(
                        Uri.tryParse(link)?.host ?? link,
                        icon: LucideIcons.externalLink,
                        onPressed: () => openLink(context, link),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Gap(12),
                      _FocusCard(t),
                      const Gap(12),
                      Line(
                        title: t.due == null
                            ? 'Add a date'
                            : context.dueText(t),
                        subtitle: t.due?.isRecurring == true
                            ? 'Repeats ${t.due!.string}'
                            : null,
                        icon: LucideIcons.calendarClock,
                        iconColor: t.isOverdue(store.clock()) ? c.danger : null,
                        onTap: () => TaskActions.schedule(context, t),
                        trailing: _clear(
                          'date',
                          t.due == null ? null : () => _update({'due': null}),
                        ),
                      ),
                      Line(
                        title: t.deadline == null
                            ? 'Add a deadline'
                            : 'Due by ${friendlyDay(t.deadline!, store.today)}',
                        icon: LucideIcons.target,
                        onTap: () async {
                          final d = await pickDay(
                            context,
                            title: 'Hard',
                            second: 'deadline',
                            value: t.deadline,
                          );
                          if (d != null) _update({'deadline': d});
                        },
                        trailing: _clear(
                          'deadline',
                          t.deadline == null
                              ? null
                              : () => _update({'deadline': null}),
                        ),
                      ),
                      Line(
                        title: t.priority == 4
                            ? 'No priority'
                            : 'Priority ${t.priority}',
                        icon: LucideIcons.flag,
                        iconColor: context.priorityColor(t.priority),
                        onTap: () => pickPriority(
                          context,
                          t.priority,
                          (p) => _update({'priority': p}),
                        ),
                      ),
                      Line(
                        title: t.labels.isEmpty
                            ? 'Add labels'
                            : t.labels.join(', '),
                        icon: LucideIcons.tag,
                        onTap: () async {
                          final l = await pickLabels(context, t.labels);
                          if (l != null) _update({'labels': l});
                        },
                      ),
                      for (final r in reminders)
                        Line(
                          title: _reminderText(context, r),
                          subtitle: r.isLocalOnly
                              ? 'On this $deviceName'
                              : null,
                          icon: r.type == 'location'
                              ? LucideIcons.mapPin
                              : LucideIcons.bell,
                          trailing: _clear(
                            'reminder',
                            () => store.deleteReminder(r.id),
                          ),
                        ),
                      Line(
                        title: 'Add a reminder',
                        icon: LucideIcons.bell,
                        onTap: () => addReminderFlow(context, t),
                      ),
                      if (project?.isShared == true)
                        Line(
                          title: t.responsibleUid == null
                              ? 'Unassigned'
                              : store.personName(t.responsibleUid),
                          icon: LucideIcons.user,
                          onTap: () => showActions(context, 'Assign to', [
                            SheetAction(
                              'Nobody',
                              LucideIcons.x,
                              () => _update({'responsible_uid': null}),
                            ),
                            for (final p in store.people.entries)
                              SheetAction(
                                p.key,
                                LucideIcons.user,
                                () => _update({'responsible_uid': p.value}),
                                selected: p.value == t.responsibleUid,
                              ),
                          ]),
                        ),
                      Line(
                        title: t.estimate == null
                            ? 'Add a focus estimate'
                            : plural(t.estimate!, 'focus round'),
                        icon: LucideIcons.timer,
                        onTap: () async {
                          final n = await pickEstimate(context, t.estimate);
                          if (n != null) {
                            store.setLocal(t.id, {
                              'estimate': n == 0 ? null : n,
                            });
                          }
                        },
                      ),
                      Line(
                        title: taskStatuses[t.status] ?? t.status,
                        subtitle: 'Status',
                        icon: LucideIcons.columns3,
                        onTap: () => showActions(context, 'Status', [
                          for (final s in taskStatuses.entries)
                            SheetAction(
                              s.value,
                              LucideIcons.circle,
                              () => store.setLocal(t.id, {'status': s.key}),
                              selected: s.key == t.status,
                            ),
                        ]),
                      ),
                      for (final b in blockers)
                        Line(
                          title: plain(b.title),
                          subtitle: 'Blocks this task',
                          icon: LucideIcons.ban,
                          trailing: _clear(
                            'blocker',
                            () => store.setLocal(t.id, {
                              'blocked_by': [...t.blockedBy]..remove(b.id),
                            }),
                          ),
                          onTap: () => TaskActions.open(context, b.id),
                        ),
                      Line(
                        title: 'Blocked by another task',
                        icon: LucideIcons.lock,
                        onTap: () async {
                          final id = await pickTask(context, except: t.id);
                          if (id != null && !t.blockedBy.contains(id)) {
                            store.setLocal(t.id, {
                              'blocked_by': [...t.blockedBy, id],
                            });
                          }
                        },
                      ),
                      if (store.isSignedIn && t.deviceOnlyFields.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            'Kept on this $deviceName because the ${store.planName} '
                            'plan does not store it: '
                            '${t.deviceOnlyFields.join(', ')}.',
                            style: context.type.bodySmall,
                          ),
                        ),
                      Heading('Sub', 'tasks', count: children.length),
                    ],
                  ),
                ),
                for (final child in children)
                  TaskBranch(child, key: ValueKey(child.id)),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PlusAction(
                        'Add sub-task',
                        onPressed: () => showQuickAdd(context, parentId: t.id),
                      ),
                      Heading('Your', 'comments', count: comments.length),
                      for (final comment in comments) CommentTile(comment),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(color: c.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Row(
              children: [
                QuietIcon(
                  LucideIcons.paperclip,
                  label: 'Attach a file',
                  color: c.body,
                  onPressed: _uploading ? null : _attach,
                ),
                Expanded(
                  child: TextField(
                    controller: _comment,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (_) => setState(() {}),
                    decoration: _bare(
                      _uploading ? 'Uploading…' : 'Write a comment',
                    ),
                  ),
                ),
                QuietIcon(
                  LucideIcons.send,
                  label: 'Send comment',
                  color: _comment.text.trim().isEmpty ? c.faint : c.accent,
                  onPressed: _comment.text.trim().isEmpty ? null : _send,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _drop(Iterable<QuickToken> tokens) {
    final next = _plain.drop(_title.text, tokens, inserted: _inserted);
    setState(() {
      if (next == _title.text) return;
      _title.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
  }

  /// What was understood in the title, below it until it is applied, or names
  /// that fit the word being typed.
  List<Widget> _words(Task t) {
    final r = _read(t);
    Color colorOf(QuickToken w) =>
        wordColor(context, w, r, projectId: t.projectId);
    _title
      ..tokens = r.tokens
      ..colorOf = colorOf;
    if (_title.text == t.content) return const [];
    final suggestions = _title.suggestions(_store, r, t.projectId);
    if (r.tokens.isEmpty && suggestions.isEmpty) return const [];

    final dates = [
      for (final w in r.tokens)
        if (w.kind == TokenKind.date ||
            r.date != null && w.kind == TokenKind.duration)
          w,
    ];
    final date = r.date;
    final day = date == null
        ? null
        : date.hasDate
        ? dateOnly(date.date!)
        : _store.dayOfTime(t.due) ?? dateOnly(date.date!);
    return [
      // Pressing a chip must not count as leaving the title.
      TextFieldTapRegion(
        child: SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 40),
            children: suggestions.isNotEmpty
                ? [
                    for (final s in suggestions)
                      SuggestionChip(
                        s,
                        onTap: () => setState(() {
                          _inserted.add(s.text);
                          _title.accept(s.text);
                        }),
                      ),
                  ]
                : [
                    if (dates.isNotEmpty)
                      WordChip(
                        dates.first,
                        label: date!.recurrence != null
                            ? date.dueString
                            : [
                                friendlyDay(day!, _store.today),
                                if (date.hasTime) context.time(date.date!),
                                if (r.durationMinutes != null)
                                  'for ${duration(r.durationMinutes!)}',
                              ].join(' '),
                        color: colorOf(dates.first),
                        onClear: () => _drop(dates),
                      ),
                    for (final w in r.tokens)
                      if (!dates.contains(w))
                        WordChip(
                          w,
                          color: colorOf(w),
                          onClear: () => _drop([w]),
                        ),
                  ],
          ),
        ),
      ),
    ];
  }

  InputDecoration _bare(String hint, {double vertical = 6}) => InputDecoration(
    hintText: hint,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    contentPadding: EdgeInsets.symmetric(vertical: vertical),
  );

  Widget? _clear(String what, VoidCallback? run) => run == null
      ? null
      : QuietIcon(
          LucideIcons.x,
          label: 'Remove $what',
          size: 16,
          color: context.ink.body,
          onPressed: run,
        );
}

String _reminderText(BuildContext context, Reminder r) => switch (r.type) {
  'location' =>
    '${r.raw['loc_trigger'] == 'on_leave' ? 'Leaving' : 'Arriving at'} ${r.raw['name'] ?? 'a place'}',
  'absolute' when r.due != null =>
    '${friendlyDay(r.due!.day, context.store.today)} ${context.time(r.due!.date)}',
  _ => reminderText(r.minuteOffset),
};

Future<void> addReminderFlow(BuildContext context, Task t) {
  final app = context.app;
  void add(ReminderSpec spec) {
    app.store.addReminder(t.id, spec);
    unawaited(app.notifier.requestPermission());
  }

  final timed = t.due?.hasTime == true;
  return showActions(context, 'Remind me', [
    if (timed)
      for (final m in reminderChoices)
        SheetAction(
          reminderText(m),
          LucideIcons.bell,
          () => add(ReminderSpec.before(m)),
        ),
    SheetAction('At a date and time', LucideIcons.calendarClock, () async {
      final at = await pickReminderTime(context);
      if (at != null) add(ReminderSpec.at(at));
    }),
    SheetAction(
      'At a place',
      LucideIcons.mapPin,
      Device.hasPlaceReminders
          ? () => showSheet<void>(context, (_) => _PlaceReminder(t.id))
          : null,
      detail: Device.hasPlaceReminders ? null : 'Only on iPhone',
    ),
  ]);
}

class _PlaceReminder extends StatefulWidget {
  const _PlaceReminder(this.taskId);
  final String taskId;
  @override
  State<_PlaceReminder> createState() => _PlaceReminderState();
}

class _PlaceReminderState extends State<_PlaceReminder> {
  bool _enter = true;
  bool _busy = false;
  String? _error;
  List<({String name, double lat, double lon})> _places = const [];

  Future<void> _load(
    Future<List<({String name, double lat, double lon})>> Function() find,
  ) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final found = await find();
      if (!mounted) return;
      setState(() {
        _places = found;
        if (found.isEmpty) _error = 'Nothing found';
      });
    } on PlatformException catch (e) {
      if (mounted) setState(() => _error = e.message ?? 'Not available');
    } on MissingPluginException {
      if (mounted) setState(() => _error = 'Available on iPhone');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: 'Remind me at a',
    second: 'place',
    children: [
      Segments<bool>(
        value: _enter,
        options: const {true: 'When I arrive', false: 'When I leave'},
        onChanged: (v) => setState(() => _enter = v),
      ),
      const Gap(12),
      TextField(
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          hintText: 'Address or place',
          prefixIcon: Icon(LucideIcons.search, size: 18),
        ),
        onSubmitted: (q) => _load(() => Notifier.findPlace(q)),
      ),
      Line(
        title: 'Where I am now',
        icon: LucideIcons.crosshair,
        onTap: () => _load(() async => [?await Notifier.currentPlace()]),
      ),
      if (_busy) const Busy(line: true),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_error!, style: context.type.bodySmall),
        ),
      for (final p in _places)
        Line(
          title: p.name,
          icon: LucideIcons.mapPin,
          onTap: () {
            final app = context.app;
            app.store.addLocationReminder(
              widget.taskId,
              name: p.name,
              latitude: p.lat,
              longitude: p.lon,
              onEnter: _enter,
            );
            unawaited(app.notifier.requestPermission());
            Navigator.of(context).pop();
          },
        ),
    ],
  );
}

/// The task's focus progress and its start, pause and resume button.
class _FocusCard extends StatelessWidget {
  const _FocusCard(this.task);
  final Task task;

  @override
  Widget build(BuildContext context) {
    final focus = context.app.focus;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) {
        final active = focus.active;
        final mine = active?.taskId == task.id && !active!.isWaiting;
        final running = mine && active.isRunning;
        return LineCard(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          child: Row(
            children: [
              const IconTile(LucideIcons.timer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mine
                          ? countdown(active.remaining(focus.now))
                          : focus.preset.name,
                      style: context.type.titleSmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      task.focusSeconds == 0
                          ? 'No focus time yet'
                          : '${duration(task.focusSeconds ~/ 60)} so far',
                      style: context.type.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!(running && focus.preset.strict))
                PlusAction(
                  !mine
                      ? 'Start'
                      : running
                      ? 'Pause'
                      : 'Resume',
                  icon: running ? LucideIcons.pause : LucideIcons.play,
                  onPressed: () => running
                      ? focus.pause()
                      : TaskActions.focus(context, task),
                ),
            ],
          ),
        );
      },
    );
  }
}

class CommentTile extends StatelessWidget {
  const CommentTile(this.comment, {super.key});
  final Comment comment;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final file = comment.attachment;
    final url = file?['file_url'] as String?;
    final at = comment.postedAt;
    return InkWell(
      onLongPress: () => showActions(context, 'Comment', [
        SheetAction('Copy', LucideIcons.copy, () {
          Clipboard.setData(ClipboardData(text: comment.content));
        }),
        SheetAction('Edit', LucideIcons.pencil, () async {
          final text = await askText(
            context,
            title: 'Edit',
            second: 'comment',
            value: comment.content,
            maxLines: 5,
          );
          if (text != null) store.updateComment(comment, text);
        }),
        SheetAction(
          'Delete',
          LucideIcons.trash2,
          () => store.deleteComment(comment),
          danger: true,
        ),
      ]),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${store.personName(comment.authorId)}, '
              '${friendlyDay(dateOnly(at), store.today)} ${context.time(at)}',
              style: context.type.labelMedium,
            ),
            if (comment.content.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: SelectableText(
                  plain(comment.content),
                  style: context.type.bodyMedium,
                ),
              ),
            if (file != null)
              PlusAction(
                file['file_name'] as String? ?? 'Attachment',
                icon: LucideIcons.paperclip,
                onPressed: url == null ? null : () => openLink(context, url),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> openLink(BuildContext context, String link) async {
  final messenger = ScaffoldMessenger.of(context);
  final uri = Uri.tryParse(link);
  // Links come from task text, so only web addresses are opened.
  if (uri == null || !const {'https', 'http'}.contains(uri.scheme)) return;
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    toastOn(messenger, 'The link could not be opened');
  }
}

/// Finds one open task by name.
Future<String?> pickTask(BuildContext context, {String? except}) =>
    showSheet<String>(context, (_) => _TaskPicker(except), tall: true);

class _TaskPicker extends StatefulWidget {
  const _TaskPicker(this.except);
  final String? except;
  @override
  State<_TaskPicker> createState() => _TaskPickerState();
}

class _TaskPickerState extends State<_TaskPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final found =
        (_query.trim().isEmpty
                ? [
                    ...store.overdueTasks,
                    ...store.tasksOn(store.today),
                    ...store.tasks,
                  ]
                : store.search(_query))
            .toSet()
            .where((t) => t.id != widget.except && !t.isUncompletable)
            .take(40);
    return SheetBody(
      title: 'Choose a',
      second: 'task',
      children: [
        TextField(
          onChanged: (v) => setState(() => _query = v),
          decoration: const InputDecoration(
            hintText: 'Search tasks',
            prefixIcon: Icon(LucideIcons.search, size: 18),
          ),
        ),
        const Gap(8),
        for (final t in found)
          Line(
            title: plain(t.title),
            subtitle: [
              store.project(t.projectId)?.name ?? 'Inbox',
              if (t.due != null) context.dueText(t),
            ].join(' · '),
            icon: LucideIcons.circle,
            iconColor: context.priorityColor(t.priority),
            onTap: () => Navigator.pop(context, t.id),
          ),
      ],
    );
  }
}
