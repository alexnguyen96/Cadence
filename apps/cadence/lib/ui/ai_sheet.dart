import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/quick_add.dart';
import '../services/ai.dart';
import 'app_scope.dart';
import 'format.dart';
import 'integrations_screen.dart';
import 'kit.dart';
import 'theme.dart';

/// Turns a note into tasks. Nothing is saved until the user confirms.
Future<void> showAiPlan(
  BuildContext context, {
  String text = '',
  String? projectId,
}) => showSheet<void>(
  context,
  (_) => _AiSheet(note: text, projectId: projectId),
  tall: true,
);

/// Suggests steps for one task.
Future<void> showAiSteps(BuildContext context, String taskId) =>
    showSheet<void>(context, (_) => _AiSheet(taskId: taskId), tall: true);

class _AiSheet extends StatefulWidget {
  const _AiSheet({this.note = '', this.taskId, this.projectId});
  final String note;
  final String? taskId;
  final String? projectId;
  @override
  State<_AiSheet> createState() => _AiSheetState();
}

class _AiSheetState extends State<_AiSheet> {
  late final _note = TextEditingController(text: widget.note);
  List<AiSuggestion>? _found;
  final _skipped = <int>{};
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.taskId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final app = context.app;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final planner = await app.planner();
      if (planner == null) {
        throw const FormatException('Set up an AI service first');
      }
      final task = widget.taskId == null
          ? null
          : app.store.task(widget.taskId!);
      final found = task != null
          ? await planner.stepsFor(task.title, task.description)
          : await planner.planFromNote(_note.text, app.store.clock());
      if (mounted) setState(() => _found = found);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The AI service could not be reached');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final store = context.app.store;
    QuickAddResult parse(String text) => QuickAddParser(
      dates: store.dates,
      projects: store.projects,
      sections: store.allSections,
      people: store.people,
    ).parse(text);
    var count = 0;
    for (final (i, s) in _found!.indexed) {
      if (_skipped.contains(i)) continue;
      final id = store.addFromQuickAdd(
        parse(s.quickAdd),
        projectId: widget.projectId,
        parentId: widget.taskId,
      );
      if (s.description.isNotEmpty) {
        store.updateTask(id, {'description': s.description});
      }
      for (final step in s.subtasks) {
        store.addFromQuickAdd(parse(step), parentId: id);
      }
      count++;
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    toastOn(messenger, 'Added ${plural(count, 'task')}');
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    // Through the store, so returning from the setup page updates the sheet.
    final ready = context.store.setting<String>('ai_model')?.isNotEmpty == true;
    return SheetBody(
      title: widget.taskId == null ? 'Plan with' : 'Break it',
      second: widget.taskId == null ? 'AI' : 'down',
      footer: found == null
          ? BlockButton(
              ready ? 'Suggest tasks' : 'Set up AI',
              icon: LucideIcons.sparkles,
              busy: _busy,
              onPressed: !ready
                  ? () => push(context, const AiSetupScreen())
                  : widget.taskId == null && _note.text.trim().isEmpty
                  ? null
                  : _ask,
            )
          : BlockButton(
              'Add ${plural(found.length - _skipped.length, 'task')}',
              onPressed: found.length == _skipped.length ? null : _save,
            ),
      children: [
        if (widget.taskId == null && found == null) ...[
          Text(
            'Write or paste anything: meeting notes, a brain dump, a plan. '
            'The text is sent to the AI service you set up.',
            style: context.type.bodySmall,
          ),
          const Gap(12),
          TextField(
            controller: _note,
            minLines: 5,
            maxLines: 10,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'What is on your mind?',
            ),
          ),
        ],
        if (_busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'Thinking…',
              textAlign: TextAlign.center,
              style: context.type.bodySmall,
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: context.type.bodySmall?.copyWith(
                color: context.ink.danger,
              ),
            ),
          ),
        if (found != null)
          for (final (i, s) in found.indexed)
            Semantics(
              checked: !_skipped.contains(i),
              child: Line(
                title: s.quickAdd,
                subtitle: [
                  if (s.description.isNotEmpty) s.description,
                  for (final step in s.subtasks) '• $step',
                ].join('\n'),
                icon: _skipped.contains(i)
                    ? LucideIcons.square
                    : LucideIcons.squareCheck,
                onTap: () => setState(
                  () => _skipped.contains(i)
                      ? _skipped.remove(i)
                      : _skipped.add(i),
                ),
              ),
            ),
      ],
    );
  }
}
