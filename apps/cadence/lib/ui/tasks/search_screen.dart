import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import 'filter_screens.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import 'project_screen.dart';
import 'quick_add.dart';
import 'task_row.dart';
import '../common/theme.dart';
import 'today_screen.dart' show DoneRow;

enum _Scope { open, done, all }

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();
  _Scope _scope = _Scope.open;
  String? _project;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final q = _text.text.trim();
    final words = q.toLowerCase();
    bool inProject(Task t) => _project == null || t.projectId == _project;
    final open = _scope == _Scope.done
        ? const <Task>[]
        : store.search(q).where(inProject).take(100).toList();
    final done = _scope == _Scope.open || q.isEmpty
        ? const <Task>[]
        : store.recentlyCompleted
              .where(
                (t) => inProject(t) && t.content.toLowerCase().contains(words),
              )
              .take(60)
              .toList();
    final projects = q.isEmpty || _project != null
        ? const <Project>[]
        : store.projects
              .where((p) => p.name.toLowerCase().contains(words))
              .take(5);
    final labels = q.isEmpty || _project != null
        ? const <String>[]
        : store.labelNames
              .where((l) => l.toLowerCase().contains(words))
              .take(5);
    final nothing =
        q.isNotEmpty &&
        open.isEmpty &&
        done.isEmpty &&
        projects.isEmpty &&
        labels.isEmpty;

    return Screen(
      title: const TwoTone('Find', 'anything'),
      children: [
        TextField(
          controller: _text,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Tasks, projects and labels',
            prefixIcon: const Icon(LucideIcons.search, size: 18),
            suffixIcon: q.isEmpty
                ? null
                : QuietIcon(
                    LucideIcons.x,
                    label: 'Clear',
                    size: 16,
                    onPressed: () => setState(_text.clear),
                  ),
          ),
        ),
        const Gap(10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (scope, label) in const [
              (_Scope.open, 'Open'),
              (_Scope.done, 'Completed'),
              (_Scope.all, 'All'),
            ])
              Pick(
                label: label,
                selected: _scope == scope,
                onTap: () => setState(() => _scope = scope),
              ),
            Pick(
              label: store.project(_project)?.name ?? 'All projects',
              icon: LucideIcons.folder,
              onTap: () async {
                final place = await pickPlace(context);
                if (place != null) setState(() => _project = place.projectId);
              },
              onClear: _project == null
                  ? null
                  : () => setState(() => _project = null),
            ),
          ],
        ),
        const Gap(8),
        for (final p in projects)
          Line(
            title: p.name,
            icon: LucideIcons.hash,
            iconColor: projectColor(p),
            onTap: () => push(context, ProjectScreen(p.id)),
          ),
        for (final l in labels)
          Line(
            title: l,
            icon: LucideIcons.tag,
            iconColor: labelColor(store, l),
            onTap: () => push(context, LabelScreen(l)),
          ),
        for (final t in open) TaskRow(t, key: ValueKey(t.id)),
        for (final t in done) DoneRow(t, key: ValueKey('done-${t.id}')),
        if (nothing)
          EmptyState(
            first: 'Nothing',
            second: 'found',
            body: 'No match for "$q".',
            action: 'Add it as a task',
            onAction: () => showQuickAdd(context, text: q),
          ),
        if (q.isNotEmpty && _scope != _Scope.open)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Searches completed tasks loaded on this $deviceName. Load older ones in History.',
              style: context.type.bodySmall,
            ),
          ),
      ],
    );
  }
}
