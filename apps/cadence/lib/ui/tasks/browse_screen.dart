import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../common/app_scope.dart';
import 'filter_screens.dart';
import '../common/format.dart';
import '../focus/habits_screen.dart';
import 'history_screen.dart';
import '../common/kit.dart';
import '../common/pickers.dart';
import '../focus/planning_screens.dart';
import 'project_screen.dart';
import '../focus/reports_screen.dart';
import 'search_screen.dart';
import '../settings/settings_screen.dart';
import '../common/theme.dart';

class BrowseScreen extends StatelessWidget {
  const BrowseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final favorites = <(String, IconData, Color, int, Widget)>[
      for (final p in store.projects)
        if (p.isFavorite && !p.isInbox)
          (
            p.name,
            LucideIcons.hash,
            projectColor(p),
            store.openCount(p.id),
            ProjectScreen(p.id),
          ),
      for (final f in store.filters)
        if (f.isFavorite)
          (
            f.name,
            LucideIcons.funnel,
            namedColor(f.color),
            0,
            FilterScreen(f.id),
          ),
      for (final l in store.labels)
        if (l.isFavorite)
          (
            l.name,
            LucideIcons.tag,
            namedColor(l.color),
            0,
            LabelScreen(l.name),
          ),
    ];
    return Screen(
      title: const TwoTone('Browse', 'everything'),
      subtitle: store.isSignedIn
          ? store.user['full_name'] as String?
          : store.planName,
      onRefresh: store.isSignedIn ? store.sync : null,
      actions: [
        QuietIcon(
          LucideIcons.search,
          label: 'Search',
          onPressed: () => push(context, const SearchScreen()),
        ),
        QuietIcon(
          LucideIcons.settings,
          label: 'Settings',
          onPressed: () => push(context, const SettingsScreen()),
        ),
      ],
      children: [
        _InboxCard(store.inboxId),
        const Gap(8),
        for (final (title, icon, page) in [
          ('Filters and labels', LucideIcons.funnel, const FiltersScreen()),
          ('Habits', LucideIcons.sprout, const HabitsScreen()),
          ('Status board', LucideIcons.columns3, const StatusBoardScreen()),
          ('Priority matrix', LucideIcons.grid2x2, const MatrixScreen()),
          ('Timeline', LucideIcons.chartGantt, const TimelineScreen()),
          ('Reports', LucideIcons.chartNoAxesColumn, const ReportsScreen()),
          ('History', LucideIcons.history, const HistoryScreen()),
        ])
          Line(
            title: title,
            icon: icon,
            trailing: _arrow(context),
            onTap: () => push(context, page),
          ),
        if (favorites.isNotEmpty) ...[
          const Heading('Your', 'favourites'),
          for (final (name, icon, color, count, page) in favorites)
            Line(
              title: name,
              icon: icon,
              iconColor: color,
              trailing: CountText(count),
              onTap: () => push(context, page),
            ),
        ],
        Heading(
          'Your',
          'projects',
          trailing: PlusAction(
            'Add project',
            onPressed: () => editProject(context),
          ),
        ),
        for (final (:project, :depth) in store.projectTree)
          Line(
            title: project.name,
            subtitle: project.isLocalOnly ? 'On this $deviceName' : null,
            icon: project.isShared ? LucideIcons.users : LucideIcons.hash,
            iconColor: projectColor(project),
            indent: depth * 20,
            trailing: CountText(store.openCount(project.id)),
            onTap: () => push(context, ProjectScreen(project.id)),
          ),
        if (store.archivedProjects.isNotEmpty)
          PlusAction(
            plural(store.archivedProjects.length, 'archived project'),
            icon: LucideIcons.archive,
            onPressed: () => showActions(context, 'Archived projects', [
              for (final p in store.archivedProjects)
                SheetAction(
                  p.name,
                  LucideIcons.undo2,
                  () => store.archiveProject(p.id, archived: false),
                  detail: 'Tap to restore',
                ),
            ]),
          ),
      ],
    );
  }

  static Widget _arrow(BuildContext context) =>
      Icon(LucideIcons.chevronRight, size: 16, color: context.ink.faint);
}

/// The Inbox as the reference's outlined card with its first tasks.
class _InboxCard extends StatelessWidget {
  const _InboxCard(this.id);
  final String id;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final List<Task> tasks = store.projectTasks(id);
    return LineCard(
      onTap: () => push(context, ProjectScreen(id)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconTile(LucideIcons.inbox),
              const SizedBox(width: 12),
              Expanded(child: Text('Inbox', style: context.type.titleMedium)),
              CountText(store.openCount(id)),
            ],
          ),
          const Gap(8),
          if (tasks.isEmpty)
            Text('Nothing waiting here.', style: context.type.bodySmall),
          for (final t in tasks.take(3))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(LucideIcons.check, size: 13, color: context.ink.body),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      plain(t.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.type.bodySmall,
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
