import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import 'app_scope.dart';
import 'format.dart';
import 'kit.dart';
import 'theme.dart';
import 'today_screen.dart' show DoneRow;

/// Completed tasks by day, and Todoist's activity log.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  bool _activity = false;
  bool _busy = false;
  String? _error;
  int _weeks = 0;
  List<Json>? _events;

  Future<void> _run(Future<void> Function() load) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await load();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _older() => _run(() async {
    final store = context.app.store;
    final until = addDays(store.today, 1 - _weeks * 28);
    final found = await store.api!.pages('tasks/completed/by_completion_date', {
      'since': addDays(until, -28).toUtc().toIso8601String(),
      'until': until.toUtc().toIso8601String(),
      'limit': '200',
    }, max: 600);
    store.rememberCompleted(found);
    _weeks++;
  });

  Future<void> _loadActivity() => _run(() async {
    _events = await context.app.store.api!.pages('activities', {
      'limit': '100',
    }, max: 200);
  });

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final byDay = <DateTime, List<Task>>{};
    for (final t in store.recentlyCompleted) {
      if (t.completedAt != null) {
        (byDay[dateOnly(t.completedAt!)] ??= []).add(t);
      }
    }
    return Screen(
      title: const TwoTone('Your', 'history'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: Screen.side),
          sliver: SliverToBoxAdapter(
            child: Segments<bool>(
              value: _activity,
              options: const {false: 'Completed', true: 'Activity'},
              onChanged: (v) {
                setState(() => _activity = v);
                if (v && _events == null && store.api != null) _loadActivity();
              },
            ),
          ),
        ),
        if (_error != null)
          SliverPadding(
            padding: const EdgeInsets.all(Screen.side),
            sliver: SliverToBoxAdapter(
              child: Text(
                _error!,
                style: context.type.bodySmall?.copyWith(
                  color: context.ink.danger,
                ),
              ),
            ),
          ),
        if (_activity)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverList.list(
              children: [
                if (store.api == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text('Activity needs a Todoist account.'),
                  ),
                for (final e in _events ?? const <Json>[]) _event(context, e),
                if (_events?.isEmpty == true)
                  const EmptyState(
                    first: 'Quiet',
                    second: 'so far',
                    body: 'Todoist has no activity to show for your plan.',
                  ),
              ],
            ),
          )
        else ...[
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Screen.side),
            sliver: SliverList.list(
              children: [
                for (final e in byDay.entries) ...[
                  Heading(
                    friendlyDay(e.key, store.today),
                    '',
                    count: e.value.length,
                  ),
                  for (final t in e.value) DoneRow(t, key: ValueKey(t.id)),
                ],
                if (byDay.isEmpty)
                  const EmptyState(
                    first: 'Nothing',
                    second: 'finished yet',
                    body: 'Completed tasks are listed here by day.',
                  ),
                if (store.api != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: BlockButton(
                      _weeks == 0
                          ? 'Load the last 4 weeks'
                          : 'Load 4 more weeks',
                      quiet: true,
                      busy: _busy,
                      onPressed: _older,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (_activity && _busy)
          const SliverToBoxAdapter(
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
  }

  Widget _event(BuildContext context, Json e) {
    final extra = (e['extra_data'] as Map?) ?? const {};
    final at = DateTime.tryParse('${e['event_date']}')?.toLocal();
    final kind = '${e['object_type']}'
        .replaceAll('item', 'task')
        .replaceAll('note', 'comment');
    final action = '${e['event_type']}';
    return Line(
      title: plain(
        context.store.openText(
          '${extra['content'] ?? extra['name'] ?? extra['last_content'] ?? kind}',
        ),
      ),
      subtitle: [
        '${kind[0].toUpperCase()}${kind.substring(1)} $action',
        if (at != null)
          '${friendlyDay(dateOnly(at), context.store.today)} ${context.time(at)}',
      ].join(', '),
      icon: switch (action) {
        'completed' => LucideIcons.circleCheck,
        'added' => LucideIcons.circlePlus,
        'deleted' => LucideIcons.trash2,
        'uncompleted' => LucideIcons.undo2,
        _ => LucideIcons.pencil,
      },
      iconColor: context.ink.body,
    );
  }
}
