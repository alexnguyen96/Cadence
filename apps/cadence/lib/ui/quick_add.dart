import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/models.dart';
import '../core/quick_add.dart';
import '../data/store.dart';
import 'ai_sheet.dart';
import 'app_scope.dart';
import 'format.dart';
import 'kit.dart';
import 'pickers.dart';
import 'theme.dart';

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
  bool listen = false,
}) => showSheet<void>(
  context,
  (_) => QuickAdd(
    projectId: projectId,
    sectionId: sectionId,
    parentId: parentId,
    day: day,
    timed: timed,
    minutes: minutes,
    text: [if (text.isNotEmpty) text, if (label != null) '@$label '].join(' '),
    listen: listen,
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
    this.listen = false,
  });
  final String? projectId;
  final String? sectionId;
  final String? parentId;
  final DateTime? day;
  final bool timed;
  final int? minutes;
  final String text;
  final bool listen;

  @override
  State<QuickAdd> createState() => _QuickAddState();
}

class _QuickAddState extends State<QuickAdd> {
  late final _text = _HighlightController(text: widget.text);
  final _note = TextEditingController();
  final _focus = FocusNode();
  final _speech = SpeechToText();
  final _ignored = <String>{};
  late DateTime? _day = widget.day;
  late bool _timed = widget.timed;
  late int? _minutes = widget.minutes;
  late String? _projectId = widget.projectId;
  late String? _sectionId = widget.sectionId;
  bool _showNote = false;
  bool _listening = false;
  String _beforeSpeech = '';
  String? _added;
  late QuickAddResult _result;

  @override
  void initState() {
    super.initState();
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    if (widget.listen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toggleSpeech());
    }
  }

  @override
  void dispose() {
    if (_listening) unawaited(_speech.cancel());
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
    _ignored.remove(text);
    setState(() {
      _text.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
    _focus.requestFocus();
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
    if (match == null) {
      setState(() {
        _day = null;
        if (token != null) {
          _text.text = _text.text.replaceRange(token.start, token.end, '');
        }
      });
      return;
    }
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
    final tokens =
        _result.tokens
            .where(
              (t) => t.kind == TokenKind.project || t.kind == TokenKind.section,
            )
            .toList()
          ..sort((a, b) => b.start.compareTo(a.start));
    setState(() {
      for (final t in tokens) {
        _text.text = _text.text.replaceRange(t.start, t.end, '');
      }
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

  // --------------------------------------------------------------- speech

  Future<void> _toggleSpeech() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ready = await _speech.initialize(
        onStatus: (s) {
          if (mounted && s != 'listening') setState(() => _listening = false);
        },
        onError: (_) {
          if (mounted) setState(() => _listening = false);
        },
      );
      if (!mounted) return;
      if (!ready) {
        toastOn(
          messenger,
          'Dictation is off. Allow Microphone and Speech Recognition in iOS Settings.',
        );
        return;
      }
      _beforeSpeech = _text.text.trimRight();
      setState(() => _listening = true);
      await _speech.listen(
        onResult: (r) {
          if (!mounted) return;
          final text = _beforeSpeech.isEmpty
              ? r.recognizedWords
              : '$_beforeSpeech ${r.recognizedWords}';
          setState(() {
            _text.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
          });
        },
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          pauseFor: const Duration(seconds: 4),
          listenFor: const Duration(minutes: 2),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _listening = false);
      toastOn(messenger, 'Dictation is not available on this device');
    }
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
      final r = parser.parse(line, ignored: _ignored, projectId: _projectId);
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
      _ignored.clear();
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
            (text: '@$l', icon: LucideIcons.tag, color: labelColor(store, l)),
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
    setState(() {
      _text.value = TextEditingValue(
        text: next + _text.text.substring(cursor),
        selection: TextSelection.collapsed(offset: next.length),
      );
    });
  }

  // --------------------------------------------------------------- build

  static const _icons = {
    TokenKind.date: LucideIcons.calendar,
    TokenKind.project: LucideIcons.hash,
    TokenKind.section: LucideIcons.cornerDownRight,
    TokenKind.label: LucideIcons.tag,
    TokenKind.priority: LucideIcons.flag,
    TokenKind.deadline: LucideIcons.target,
    TokenKind.reminder: LucideIcons.bell,
    TokenKind.assignee: LucideIcons.user,
    TokenKind.estimate: LucideIcons.timer,
    TokenKind.duration: LucideIcons.hourglass,
    TokenKind.description: LucideIcons.list,
  };

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final c = context.ink;
    final lines = _lines;
    _result = _parser(store)
        .parse(_text.text, ignored: _ignored, projectId: _projectId);
    _text
      ..tokens = lines.length > 1 ? const [] : _result.tokens
      ..highlight = c.accent;
    final suggestions = _suggestions(store);
    final project = store.project(_projectId ?? store.inboxId);
    final section = store.sectionsById[_sectionId];
    final parent = widget.parentId == null
        ? null
        : store.task(widget.parentId!);
    final preview = _result.date;
    final ready = lines.isNotEmpty;

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(Screen.side, 12, 8, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (parent != null)
                    Text(
                      'Sub-task of ${plain(parent.title)}',
                      style: context.type.labelMedium,
                    ),
                  if (_added != null && !ready)
                    Semantics(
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
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _text,
                          focusNode: _focus,
                          autofocus: !widget.listen,
                          maxLines: 6,
                          minLines: 1,
                          keyboardType: TextInputType.text,
                          textInputAction: TextInputAction.send,
                          textCapitalization: TextCapitalization.sentences,
                          style: context.type.titleLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: InputDecoration(
                            hintText: _listening
                                ? 'Listening…'
                                : 'Call Mum tomorrow 5pm p1 #Home',
                            hintStyle: context.type.titleLarge?.copyWith(
                              fontWeight: FontWeight.w400,
                              color: c.faint,
                            ),
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                          onEditingComplete: () {},
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      QuietIcon(
                        _listening ? LucideIcons.square : LucideIcons.mic,
                        label: _listening ? 'Stop dictation' : 'Dictate',
                        color: _listening ? c.accent : c.body,
                        onPressed: _toggleSpeech,
                      ),
                    ],
                  ),
                  if (_showNote)
                    TextField(
                      controller: _note,
                      maxLines: 4,
                      minLines: 1,
                      style: context.type.bodySmall,
                      decoration: const InputDecoration(
                        hintText: 'Description',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 6),
                      ),
                    ),
                  if (lines.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        'Each line becomes its own task.',
                        style: context.type.bodySmall,
                      ),
                    ),
                  if (preview != null && lines.length < 2)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        [
                          friendlyDay(dateOnly(preview.date!), store.today),
                          if (preview.hasTime) context.time(preview.date!),
                          if (preview.recurrence != null)
                            'repeats ${preview.dueString}',
                        ].join(', '),
                        style: context.type.bodySmall,
                      ),
                    ),
                  if (_result.tokens.isNotEmpty && lines.length < 2)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8, right: 12),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final t in _result.tokens)
                            Pick(
                              label: t.text.trim(),
                              icon: _icons[t.kind],
                              iconColor: c.accent,
                              onTap: () => setState(() => _ignored.add(t.text)),
                              // Keeps the words but drops their meaning.
                              onClear: () =>
                                  setState(() => _ignored.add(t.text)),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (suggestions.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: Screen.side,
                  vertical: 4,
                ),
                itemCount: suggestions.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, i) => Pick(
                  label: suggestions[i].text,
                  icon: suggestions[i].icon,
                  iconColor: suggestions[i].color,
                  onTap: () => _accept(suggestions[i].text),
                ),
              ),
            )
          else
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: Screen.side,
                  vertical: 4,
                ),
                children: [
                  for (final (label, icon, run, onClear) in [
                    (
                      _day == null || _result.date != null
                          ? 'Date'
                          : [
                              friendlyDay(dateOnly(_day!), store.today),
                              if (_timed) context.time(_day!),
                            ].join(' '),
                      LucideIcons.calendar,
                      _pickDate,
                      _day == null || _result.date != null
                          ? null
                          : () => setState(() => _day = null),
                    ),
                    (
                      'Priority',
                      LucideIcons.flag,
                      () => pickPriority(
                        context,
                        _result.priority ?? 4,
                        (p) => _insert(TokenKind.priority, 'p$p'),
                      ),
                      null,
                    ),
                    (
                      'Labels',
                      LucideIcons.tag,
                      () async {
                        final l = await pickLabels(context, _result.labels);
                        for (final name in l ?? const <String>[]) {
                          if (!_result.labels.contains(name) && mounted) {
                            _insert(TokenKind.label, '@$name');
                          }
                        }
                      },
                      null,
                    ),
                    ('Reminder', LucideIcons.bell, _pickReminder, null),
                    (
                      'Deadline',
                      LucideIcons.target,
                      () async {
                        final d = await pickDay(
                          context,
                          title: 'Hard',
                          second: 'deadline',
                          value: _result.deadline,
                        );
                        if (d != null && mounted) {
                          _insert(TokenKind.deadline, '{${isoDate(d)}}');
                        }
                      },
                      null,
                    ),
                    (
                      'Estimate',
                      LucideIcons.timer,
                      () async {
                        final n = await pickEstimate(context, _result.estimate);
                        if (n != null && n > 0 && mounted) {
                          _insert(TokenKind.estimate, '${n}p');
                        }
                      },
                      null,
                    ),
                    (
                      'Description',
                      LucideIcons.list,
                      () async => setState(() => _showNote = !_showNote),
                      null,
                    ),
                    (
                      'Split with AI',
                      LucideIcons.sparkles,
                      () => showAiPlan(
                        context,
                        text: _text.text,
                        projectId: _projectId,
                      ),
                      null,
                    ),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Pick(
                        label: label,
                        icon: icon,
                        onTap: run,
                        onClear: onClear,
                      ),
                    ),
                ],
              ),
            ),
          Divider(color: c.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(Screen.side - 8, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: widget.parentId == null ? _pickProject : null,
                      style: TextButton.styleFrom(
                        foregroundColor: c.ink,
                        disabledForegroundColor: c.body,
                        textStyle: context.type.titleSmall,
                      ),
                      icon: Icon(
                        project?.isInbox == true
                            ? LucideIcons.inbox
                            : LucideIcons.hash,
                        size: 16,
                        color: projectColor(project),
                      ),
                      label: Text(
                        [
                          _result.newProject ??
                              store.project(_result.projectId)?.name ??
                              project?.name ??
                              'Inbox',
                          _result.newSection ??
                              store.sectionsById[_result.sectionId]?.name ??
                              (_result.projectId == null
                                  ? section?.name
                                  : null),
                        ].nonNulls.join(' / '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
                  excludeSemantics: true,
                  child: Material(
                    color: ready ? c.ink : c.faint,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: ready ? _save : null,
                      child: SizedBox.square(
                        dimension: 46,
                        child: Icon(
                          LucideIcons.arrowUp,
                          color: c.onInk,
                          size: 22,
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
}

/// Colours the words the parser understood while the user types.
class _HighlightController extends TextEditingController {
  _HighlightController({super.text});
  List<QuickToken> tokens = const [];
  Color highlight = const Color(0xFF000000);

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
      spans
        ..add(TextSpan(text: text.substring(at, t.start)))
        ..add(
          TextSpan(
            text: text.substring(t.start, t.end),
            style: TextStyle(
              color: highlight,
              backgroundColor: highlight.withValues(alpha: .1),
            ),
          ),
        );
      at = t.end;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }
}
