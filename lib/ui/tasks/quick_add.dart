import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../core/quick_add.dart';
import '../../data/store.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../common/theme.dart';
import '../common/paper.dart';

/// The capture sheet. Everything is typed or inserted as text, so what the
/// user sees highlighted is exactly what will be saved.
Future<void> showQuickAdd(
  BuildContext context, {
  String? projectId,
  String? sectionId,
  String? parentId,
  DateTime? day,
  bool timed = false,
  int? minutes,
  String? label,
  String text = '',
}) => showSheet<void>(
  context,
  (_) => QuickAdd(
    projectId: projectId,
    sectionId: sectionId,
    parentId: parentId,
    day: day,
    timed: timed,
    minutes: minutes,
    text: [
      if (text.isNotEmpty) text,
      if (label != null) '${labelToken(label)} ',
    ].join(' '),
  ),
);

class QuickAdd extends StatefulWidget {
  const QuickAdd({
    super.key,
    this.projectId,
    this.sectionId,
    this.parentId,
    this.day,
    this.timed = false,
    this.minutes,
    this.text = '',
  });
  final String? projectId;
  final String? sectionId;
  final String? parentId;
  final DateTime? day;
  final bool timed;
  final int? minutes;
  final String text;

  @override
  State<QuickAdd> createState() => _QuickAddState();
}

class _QuickAddState extends State<QuickAdd> {
  late final _text = _HighlightController(text: widget.text);
  final _note = TextEditingController();
  final _focus = FocusNode();

  final _plain = PlainWords();

  /// Texts that came from a button, so clearing them takes them out again.
  final _inserted = <String>{};
  late DateTime? _day = widget.day;
  late bool _timed = widget.timed;
  late int? _minutes = widget.minutes;
  late String? _projectId = widget.projectId;
  late String? _sectionId = widget.sectionId;
  String? _added;
  late QuickAddResult _result;

  @override
  void initState() {
    super.initState();
    _text
      ..selection = TextSelection.collapsed(offset: _text.text.length)
      ..addListener(() => _plain.follow(_text.text));
  }

  @override
  void dispose() {
    _text.dispose();
    _note.dispose();
    _focus.dispose();
    super.dispose();
  }

  QuickAddParser _parser(AppStore store) => QuickAddParser(
    dates: store.dates,
    projects: store.projects,
    sections: store.allSections,
    people: store.people,
  );

  List<String> get _lines => _text.text
      .split('\n')
      .map(
        (l) => l.replaceFirst(RegExp(r'^\s*(?:[-*•]|\d+[.)])\s+'), '').trim(),
      )
      .where((l) => l.isNotEmpty)
      .toList();

  // ------------------------------------------------------------- editing

  /// Replaces the token of [kind], or appends [text] when there is none.
  void _insert(TokenKind kind, String text) {
    final existing = _result.tokens.where((t) => t.kind == kind).firstOrNull;
    final now = _text.text;
    final String next;
    if (existing != null &&
        kind != TokenKind.label &&
        kind != TokenKind.reminder) {
      next = now.replaceRange(existing.start, existing.end, text);
    } else {
      next = '${now.trimRight()}${now.trim().isEmpty ? '' : ' '}$text ';
    }
    _inserted.add(text);
    setState(() {
      _text.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
    _focus.requestFocus();
  }

  QuickAddResult _parse(QuickAddParser parser, String text) => parser.parse(
    text,
    ignored: _plain.counts,
    onlyDates: _plain.keepsDatesPlain ? _inserted : null,
    projectId: _projectId,
  );

  /// Takes tokens back. Dates and names typed by hand stay as plain words,
  /// because they may belong to the title.
  void _drop(Iterable<QuickToken> tokens) {
    const words = {
      TokenKind.date,
      TokenKind.duration,
      TokenKind.project,
      TokenKind.section,
      TokenKind.assignee,
    };
    final cut = <QuickToken>[];
    var isDate = false;
    for (final t in tokens) {
      if (t.kind == TokenKind.description) {
        _plain.add('//');
      } else if (words.contains(t.kind) && !_inserted.contains(t.text)) {
        _plain.add(t.text);
        isDate |= t.kind == TokenKind.date;
      } else {
        cut.add(t);
      }
    }
    if (isDate) _plain.dateRemoved();
    setState(() {
      if (cut.isEmpty) return;
      final next = cutTokens(_text.text, cut);
      _text.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
  }

  Iterable<QuickToken> _tokens(Set<TokenKind> kinds) =>
      _result.tokens.where((t) => kinds.contains(t.kind)).toList();

  void _clearDate() {
    _day = null;
    _timed = false;
    _minutes = null;
    _drop(_tokens(const {TokenKind.date, TokenKind.duration}));
  }

  Future<void> _pickDate() async {
    final store = context.app.store;
    final choice = await pickDue(
      context,
      value:
          _result.date ??
          (_day == null
              ? null
              : matchOf(Due(date: _day!, hasTime: _timed), _minutes)),
    );
    if (choice == null || !mounted) return;
    final match = choice.match;
    final token = _result.tokens
        .where((t) => t.kind == TokenKind.date)
        .firstOrNull;
    if (match == null) return _clearDate();
    if (match.recurrence == null && token == null) {
      setState(() {
        _day = match.date;
        _timed = match.hasTime;
        _minutes = match.durationMinutes;
      });
      return;
    }
    // Repeats and replacements go through the text, where they stay visible.
    final phrase = match.recurrence != null
        ? match.dueString
        : '${isoDate(match.date!)}${match.hasTime ? ' ${clockTime(match.date!, h24: true)}' : ''}';
    final length = match.durationMinutes;
    _insert(
      TokenKind.date,
      store.dates.parseExact(phrase) == null
          ? match.dueString
          : '$phrase${length == null ? '' : ' for ${length}min'}',
    );
  }

  Future<void> _pickProject() async {
    final place = await pickPlace(
      context,
      projectId: _result.projectId ?? _projectId,
    );
    if (place == null || !mounted) return;
    final next = cutTokens(
      _text.text,
      _tokens(const {TokenKind.project, TokenKind.section}),
    );
    setState(() {
      _text.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _projectId = place.projectId;
      _sectionId = place.sectionId;
    });
    _focus.requestFocus();
  }

  Future<void> _pickReminder() => showActions(context, 'Reminder', [
    for (final (label, text) in const [
      ('At the time of the task', '!0 min before'),
      ('10 minutes before', '!10 min before'),
      ('30 minutes before', '!30 min before'),
      ('1 hour before', '!1 hour before'),
      ('1 day before', '!1 day before'),
    ])
      SheetAction(
        label,
        LucideIcons.bell,
        () => _insert(TokenKind.reminder, text),
      ),
  ]);

  Future<void> _pickPriority() =>
      pickPriority(context, _result.priority ?? 4, (p) {
        p == 4
            ? _drop(_tokens(const {TokenKind.priority}))
            : _insert(TokenKind.priority, 'p$p');
      });

  Future<void> _pickLabels() async {
    final before = _result.labels;
    final after = await pickLabels(context, before);
    if (after == null || !mounted) return;
    _drop(
      _tokens(const {
        TokenKind.label,
      }).where((t) => !after.contains(t.text.substring(1).replaceAll('"', ''))),
    );
    for (final name in after) {
      if (!before.contains(name)) _insert(TokenKind.label, labelToken(name));
    }
  }

  Future<void> _pickDeadline() async {
    final day = await pickDay(
      context,
      title: 'Hard',
      second: 'deadline',
      value: _result.deadline,
    );
    if (day != null && mounted) {
      _insert(TokenKind.deadline, '{${isoDate(day)}}');
    }
  }

  Future<void> _pickEstimate() async {
    final rounds = await pickEstimate(context, _result.estimate);
    if (rounds == null || !mounted) return;
    rounds == 0
        ? _drop(_tokens(const {TokenKind.estimate}))
        : _insert(TokenKind.estimate, '${rounds}p');
  }

  // --------------------------------------------------------------- saving

  void _save({bool close = false}) {
    final store = context.app.store;
    final parser = _parser(store);
    final lines = _lines;
    if (lines.isEmpty) return;
    final fallback = _day == null
        ? null
        : matchOf(Due(date: _day!, hasTime: _timed), _minutes);
    String? id;
    var title = '';
    for (final line in lines) {
      final r = _parse(parser, line);
      if (r.content.trim().isEmpty) continue;
      // "at 5pm" on its own means 5pm on the day this sheet was opened for.
      final date = r.date;
      final moved =
          date != null && !date.hasDate && date.hasTime && _day != null;
      id = store.addFromQuickAdd(
        r,
        projectId: _projectId,
        sectionId: _sectionId,
        parentId: widget.parentId,
        fallbackDate: fallback,
      );
      if (moved) {
        store.reschedule(
          id,
          DateTime(
            _day!.year,
            _day!.month,
            _day!.day,
            date.date!.hour,
            date.date!.minute,
          ),
          withTime: true,
          minutes: date.durationMinutes ?? r.durationMinutes,
        );
      }
      if (_note.text.trim().isNotEmpty && r.description == null) {
        store.updateTask(id, {'description': _note.text.trim()});
      }
      title = r.content;
    }
    if (id == null) return;
    HapticFeedback.mediumImpact();
    if (close) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _added = lines.length == 1
          ? 'Added ${plain(title)}'
          : 'Added ${lines.length} tasks';
      _text.clear();
      _note.clear();
      _plain.clear();
      _inserted.clear();
    });
    _focus.requestFocus();
  }

  // --------------------------------------------------------- suggestions

  static final _trigger = RegExp(r'(?:^|\s)([#@/+])([^\s#@/+]*)$');

  List<({String text, IconData icon, Color? color})> _suggestions(
    AppStore store,
  ) {
    final cursor = _text.selection.baseOffset;
    if (cursor < 0 || cursor > _text.text.length) return const [];
    final match = _trigger.firstMatch(_text.text.substring(0, cursor));
    if (match == null) return const [];
    final kind = match[1]!;
    final typed = match[2]!.toLowerCase();
    // A finished token is highlighted already and needs no suggestions.
    if (typed.isNotEmpty &&
        _result.tokens.any(
          (t) => t.end == cursor && _isExact(store, kind, typed),
        )) {
      return const [];
    }
    bool fits(String name) => name.toLowerCase().contains(typed);
    return switch (kind) {
      '#' => [
        for (final p in store.projects)
          if (fits(p.name))
            (
              text: '#${p.name}',
              icon: LucideIcons.hash,
              color: projectColor(p),
            ),
      ],
      '@' => [
        for (final l in store.labelNames)
          if (fits(l))
            (
              text: labelToken(l),
              icon: LucideIcons.tag,
              color: labelColor(store, l),
            ),
      ],
      '/' => [
        for (final s in store.sectionsOf(
          _result.projectId ?? _projectId ?? store.inboxId,
        ))
          if (fits(s.name))
            (
              text: '/${s.name}',
              icon: LucideIcons.cornerDownRight,
              color: null,
            ),
      ],
      _ => [
        for (final p in store.people.keys)
          if (fits(p)) (text: '+$p', icon: LucideIcons.user, color: null),
      ],
    }.take(8).toList();
  }

  bool _isExact(AppStore store, String kind, String typed) => switch (kind) {
    '#' => store.projects.any((p) => p.name.toLowerCase() == typed),
    '@' => store.labelNames.any((l) => l.toLowerCase() == typed),
    '/' => store.allSections.any((s) => s.name.toLowerCase() == typed),
    _ => store.people.keys.any((p) => p.toLowerCase() == typed),
  };

  void _accept(String text) {
    final cursor = _text.selection.baseOffset;
    final head = _text.text.substring(0, cursor);
    final start = head.lastIndexOf(RegExp('[#@/+]'));
    final next = '${head.substring(0, start)}$text ';
    _inserted.add(text);
    setState(() {
      _text.value = TextEditingValue(
        text: next + _text.text.substring(cursor),
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
  }

  // --------------------------------------------------------------- build

  Color _dateColor(DateTime? day) =>
      day != null && day.isBefore(context.app.store.today)
      ? context.ink.danger
      : context.mark(Marks.date);

  /// The color of a word that was understood, and of its chip.
  Color _colorOf(QuickToken t) {
    final store = context.app.store;
    return switch (t.kind) {
      TokenKind.date || TokenKind.duration => _dateColor(_result.date?.date),
      TokenKind.priority => context.priorityColor(
        int.parse(t.text[t.text.length - 1]),
      ),
      TokenKind.project ||
      TokenKind.section when _result.newProject != null => namedColor(''),
      TokenKind.project || TokenKind.section => projectColor(
        store.project(_result.projectId ?? _projectId ?? store.inboxId),
      ),
      // A name with spaces stands in quotes.
      TokenKind.label => labelColor(
        store,
        t.text.substring(1).replaceAll('"', ''),
      ),
      TokenKind.deadline => context.mark(Marks.deadline),
      TokenKind.reminder => context.mark(Marks.reminder),
      TokenKind.assignee => context.mark(Marks.person),
      TokenKind.estimate || TokenKind.description => context.mark(Marks.other),
    };
  }

  /// Tokens without a chip of their own.
  static const _extras = {
    TokenKind.project: LucideIcons.hash,
    TokenKind.section: LucideIcons.cornerDownRight,
    TokenKind.assignee: LucideIcons.user,
    TokenKind.duration: LucideIcons.hourglass,
    TokenKind.description: LucideIcons.list,
  };

  /// The properties of the new task. Like in Todoist, each chip shows its
  /// value once it has one, typed or picked.
  List<Widget> _chips(AppStore store, {required bool several}) {
    final c = context.ink;
    // With several lines each has its own words; only the day is shared.
    final r = several ? const QuickAddResult(content: '') : _result;
    final due = r.date;
    // "at 5pm" on its own means 5pm on the day this sheet was opened for.
    final day = due != null && (due.hasDate || _day == null)
        ? dateOnly(due.date!)
        : _day;
    final time = due?.hasTime == true
        ? due!.date
        : due == null && _timed
        ? _day
        : null;
    final minutes = r.durationMinutes ?? (due == null ? _minutes : null);

    Widget chip(
      String name,
      IconData icon,
      VoidCallback onTap, {
      String? value,
      Color? color,
      bool tintText = false,
      VoidCallback? onClear,
    }) => _Reach(
      onTap: onTap,
      child: Pick(
        compact: true,
        label: value ?? name,
        icon: icon,
        iconColor: value == null ? null : color ?? c.ink,
        textColor: tintText ? color : null,
        muted: value == null,
        onTap: onTap,
        onClear: value == null ? null : onClear,
      ),
    );
    VoidCallback clear(TokenKind kind) =>
        () => _drop(_tokens({kind}));

    return [
      chip(
        'Date',
        due?.recurrence == null ? LucideIcons.calendar : LucideIcons.repeat,
        _pickDate,
        value: day == null
            ? null
            : [
                friendlyDay(day, store.today),
                if (time != null) context.time(time),
                if (minutes != null) 'for ${duration(minutes)}',
              ].join(' '),
        color: _dateColor(day),
        tintText: true,
        onClear: _clearDate,
      ),
      chip(
        'Priority',
        LucideIcons.flag,
        _pickPriority,
        value: switch (r.priority) {
          null || 4 => null,
          final p => 'P$p',
        },
        color: context.priorityColor(r.priority ?? 4),
        onClear: clear(TokenKind.priority),
      ),
      chip(
        'Reminder',
        LucideIcons.alarmClock,
        _pickReminder,
        value: switch (r.reminders) {
          [] => null,
          [ReminderSpec(minutes: 0)] => 'At the time',
          [ReminderSpec(:final int minutes)] => '${duration(minutes)} before',
          [ReminderSpec(:final DateTime at)] =>
            '${friendlyDay(dateOnly(at), store.today)} ${context.time(at)}',
          _ => plural(r.reminders.length, 'reminder'),
        },
        color: context.mark(Marks.reminder),
        onClear: clear(TokenKind.reminder),
      ),
      // The rest stays behind the dots until it has a value.
      if (r.labels.isNotEmpty)
        chip(
          'Labels',
          LucideIcons.tag,
          _pickLabels,
          value: r.labels.length == 1
              ? r.labels.single
              : plural(r.labels.length, 'label'),
          color: r.labels.length == 1
              ? labelColor(store, r.labels.single)
              : null,
          onClear: clear(TokenKind.label),
        ),
      if (r.deadline != null)
        chip(
          'Deadline',
          LucideIcons.target,
          _pickDeadline,
          value: 'Due by ${friendlyDay(r.deadline!, store.today)}',
          color: context.mark(Marks.deadline),
          onClear: clear(TokenKind.deadline),
        ),
      if (r.estimate != null)
        chip(
          'Estimate',
          LucideIcons.timer,
          _pickEstimate,
          value: plural(r.estimate!, 'round'),
          onClear: clear(TokenKind.estimate),
        ),
      for (final t in r.tokens)
        if (_extras[t.kind] case final icon?
            when t.kind != TokenKind.duration || day == null)
          chip(
            t.text,
            icon,
            () => _drop([t]),
            value: t.kind == TokenKind.description
                ? 'Description'
                : t.text.trim(),
            color: _colorOf(t),
            onClear: () => _drop([t]),
          ),
      _Reach(
        onTap: _more,
        child: Pick(
          compact: true,
          iconOnly: true,
          label: 'More',
          icon: LucideIcons.ellipsis,
          onTap: _more,
        ),
      ),
    ];
  }

  void _more() => showActions(context, 'Add to task', [
    SheetAction('Labels', LucideIcons.tag, _pickLabels),
    SheetAction('Deadline', LucideIcons.target, _pickDeadline),
    SheetAction('Focus estimate', LucideIcons.timer, _pickEstimate),
  ]);

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.ink;
    final lines = _lines;
    _result = _parse(_parser(store), _text.text);
    _text
      ..tokens = lines.length > 1 ? const [] : _result.tokens
      ..colorOf = _colorOf;
    final suggestions = _suggestions(store);
    final project = store.project(_projectId ?? store.inboxId);
    final section = store.sectionsById[_sectionId];
    final parent = widget.parentId == null
        ? null
        : store.task(widget.parentId!);
    final ready = lines.isNotEmpty;
    final title = context.type.titleMedium?.copyWith(fontSize: 17);
    const bare = InputDecoration(
      isCollapsed: true,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
    );

    // Sizes and gaps follow Todoist's own sheet on the iPhone.
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(_side, 20, _side, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (parent != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        'Sub-task of ${plain(parent.title)}',
                        style: context.type.labelMedium,
                      ),
                    ),
                  if (_added != null && !ready)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _added!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.type.labelMedium?.copyWith(
                            color: c.accent,
                          ),
                        ),
                      ),
                    ),
                  TextField(
                    controller: _text,
                    focusNode: _focus,
                    autofocus: true,
                    maxLines: 6,
                    minLines: 1,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.send,
                    textCapitalization: TextCapitalization.sentences,
                    style: title,
                    decoration: bare.copyWith(
                      hintText: 'Call Mum tomorrow 5pm p1 #Home',
                      hintStyle: title?.copyWith(color: c.faint),
                    ),
                    onChanged: (_) => setState(() {}),
                    onEditingComplete: () {},
                    onSubmitted: (_) => _save(),
                  ),
                  const SizedBox(height: 9),
                  TextField(
                    controller: _note,
                    maxLines: 4,
                    minLines: 1,
                    textCapitalization: TextCapitalization.sentences,
                    style: context.type.bodySmall?.copyWith(
                      fontSize: 14,
                      color: c.ink,
                    ),
                    decoration: bare.copyWith(
                      hintText: 'Description',
                      hintStyle: context.type.bodySmall?.copyWith(fontSize: 14),
                    ),
                  ),
                  if (lines.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 9),
                      child: Text(
                        'Each line becomes its own task.',
                        style: context.type.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: _side - 4),
              children: suggestions.isEmpty
                  ? _chips(store, several: lines.length > 1)
                  : [
                      for (final s in suggestions)
                        _Reach(
                          onTap: () => _accept(s.text),
                          child: Pick(
                            compact: true,
                            label: s.text,
                            icon: s.icon,
                            iconColor: s.color,
                            onTap: () => _accept(s.text),
                          ),
                        ),
                    ],
            ),
          ),
          const SizedBox(height: 7),
          Divider(color: c.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(_side - 8, 4, _side - 6, 2),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: widget.parentId == null ? _pickProject : null,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        foregroundColor: c.body,
                        disabledForegroundColor: c.body,
                        textStyle: context.type.labelMedium,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            project?.isInbox == true
                                ? LucideIcons.inbox
                                : LucideIcons.hash,
                            size: 15,
                            color: projectColor(project),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              [
                                _result.newProject ??
                                    store.project(_result.projectId)?.name ??
                                    project?.name ??
                                    'Inbox',
                                _result.newSection ??
                                    store
                                        .sectionsById[_result.sectionId]
                                        ?.name ??
                                    (_result.projectId == null
                                        ? section?.name
                                        : null),
                              ].nonNulls.join(' / '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (widget.parentId == null) ...[
                            const SizedBox(width: 4),
                            const Icon(LucideIcons.chevronDown, size: 13),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  enabled: ready,
                  label: lines.length > 1
                      ? 'Add ${lines.length} tasks'
                      : 'Add task',
                  onTap: ready ? _save : null,
                  excludeSemantics: true,
                  child: _Reach(
                    onTap: ready ? _save : null,
                    child: PressBox(
                      fill: ready ? c.ink : c.ink.withValues(alpha: .35),
                      pressed: c.onInk.withValues(alpha: .18),
                      shape: const CircleBorder(),
                      onTap: ready ? _save : null,
                      child: SizedBox.square(
                        dimension: 36,
                        child: Icon(
                          LucideIcons.arrowUp,
                          color: c.onInk,
                          size: 19,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _side = 16.0;
}

/// Gives a small button a comfortable touch area without moving anything.
class _Reach extends StatelessWidget {
  const _Reach({required this.onTap, required this.child});
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      ),
    ),
  );
}

/// Colors the words the parser understood while the user types.
class _HighlightController extends TextEditingController {
  _HighlightController({super.text});
  List<QuickToken> tokens = const [];
  Color Function(QuickToken token)? colorOf;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <TextSpan>[];
    var at = 0;
    for (final t in [...tokens]..sort((a, b) => a.start.compareTo(b.start))) {
      // The text can be one edit ahead of the last parse.
      if (t.start < at || t.end > text.length) continue;
      final color = colorOf?.call(t) ?? context.ink.ink;
      spans
        ..add(TextSpan(text: text.substring(at, t.start)))
        ..add(
          TextSpan(
            text: text.substring(t.start, t.end),
            style: TextStyle(
              color: readable(color, context.ink),
              backgroundColor: color.withValues(alpha: Marks.tint),
              decoration: Paper.isOn ? TextDecoration.underline : null,
            ),
          ),
        );
      at = t.end;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}
