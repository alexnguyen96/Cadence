import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models.dart';
import '../../services/notice_plan.dart' show clockText;
import '../../services/sounds.dart';
import '../common/app_scope.dart';
import '../focus/focus_screen.dart' show NumberLine;
import '../common/format.dart';
import 'integrations_screen.dart';
import '../common/kit.dart';
import '../common/pickers.dart' show go;
import 'privacy_screen.dart';
import '../tasks/project_screen.dart' show pickTextFile, shareText;
import '../shell.dart' show chooseSignIn, showIssues;
import '../common/theme.dart';
import '../../core/device.dart';
import '../common/paper.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final store = context.store;
    final c = context.ink;
    final messenger = ScaffoldMessenger.of(context);
    final accent = store.setting<String>('accent') ?? 'brick';
    final theme = store.setting<String>('theme') ?? 'system';
    final auto = store.setting<num>('auto_reminder')?.toInt() ?? 0;
    final plan = store.setting<num>('daily_plan')?.toInt();
    final pack = app.feedback.pack;

    Future<void> choose<T>(
      String title,
      Map<T, String> options,
      T value,
      ValueChanged<T> onPicked,
    ) => showActions(context, title, [
      for (final e in options.entries)
        SheetAction(
          e.value,
          e.key == value ? LucideIcons.circleCheck : LucideIcons.circle,
          () => onPicked(e.key),
          selected: e.key == value,
        ),
    ]);

    const autoOptions = {
      -1: 'Off',
      0: 'When the task starts',
      5: '5 minutes before',
      10: '10 minutes before',
      15: '15 minutes before',
      30: '30 minutes before',
      60: '1 hour before',
    };

    return Screen(
      title: const TwoTone('App', 'settings'),
      children: [
        LineCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                store.isSignedIn
                    ? '${store.user['full_name'] ?? 'Todoist'}'
                    : store.hasTodoistData
                    ? 'Signed out of Todoist'
                    : store.planName,
                style: context.type.titleMedium,
              ),
              Text(
                store.isDemo
                    ? 'Nothing here leaves this $deviceName.'
                    : store.hasTodoistData
                    ? 'Your tasks are still on this $deviceName, but no longer '
                          'sync with Todoist. Signing in to the same account '
                          'again sends what you changed here.'
                    : store.isLocal
                    ? app.caldav.isActive
                          ? 'Your tasks are on this $deviceName and on '
                                '${app.caldav.host}.'
                          : 'Your tasks are only on this $deviceName. Export a '
                                'backup or connect a server to keep them safe.'
                    : '${store.planName}, '
                          '${store.lastSync == null
                              ? 'not synced yet'
                              : store.phase == SyncPhase.syncing
                              ? 'syncing now'
                              : 'synced ${context.time(store.lastSync!)}'}'
                          '${store.pendingCount == 0 ? '' : ', ${plural(store.pendingCount, 'change')} waiting'}',
                style: context.type.bodySmall,
              ),
              const Gap(4),
              Wrap(
                spacing: 16,
                children: [
                  if (store.isSignedIn)
                    PlusAction(
                      'Sync now',
                      icon: LucideIcons.refreshCw,
                      onPressed: () => go(store.sync()),
                    ),
                  if (store.issues.isNotEmpty)
                    PlusAction(
                      'Review ${plural(store.issues.length, 'issue')}',
                      icon: LucideIcons.triangleAlert,
                      onPressed: () => showIssues(context),
                    ),
                  if (store.isLocal)
                    PlusAction(
                      store.hasTodoistData
                          ? 'Sign in to Todoist'
                          : 'Move to Todoist',
                      icon: LucideIcons.logIn,
                      onPressed: () => go(chooseSignIn(context)),
                    ),
                  if (store.hasTodoistData)
                    PlusAction(
                      'Remove Todoist tasks',
                      icon: LucideIcons.trash2,
                      onPressed: () => _removeTodoist(context),
                    ),
                  PlusAction(
                    store.isDemo
                        ? 'Leave sample data'
                        : store.isLocal
                        ? 'Erase everything'
                        : 'Sign out',
                    icon: LucideIcons.logOut,
                    onPressed: () => _signOut(context),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Heading('Look and', 'feel'),
        if (Paper.isPossible) const ScreenChoice(),
        if (Paper.isOn)
          SwitchLine(
            title: 'Turn pages with the volume keys',
            subtitle: 'Page buttons always work',
            value: Paper.volumeKeys,
            onChanged: (v) => store.setSetting('volume_keys', v),
          )
        else ...[
          Segments<String>(
            value: theme,
            options: const {
              'system': 'System',
              'light': 'Light',
              'dark': 'Dark',
            },
            onChanged: (v) => store.setSetting('theme', v),
          ),
          const Gap(12),
          Wrap(
            children: [
              for (final e in accents.entries)
                Semantics(
                  button: true,
                  selected: e.key == accent,
                  label: '${e.value.$1} accent',
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => store.setSetting('accent', e.key),
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: context.isDark ? e.value.$3 : e.value.$2,
                          ),
                          child: e.key == accent
                              ? Icon(
                                  LucideIcons.check,
                                  size: 16,
                                  color: c.onInk,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        const Heading('Connected', 'apps'),
        Line(
          title: 'Servers, calendars and Notion',
          subtitle: [
            if (app.caldav.isActive) app.caldav.name,
            if (app.calendars.isConnected('apple')) Device.calendars,
            if (app.calendars.isConnected('icloud')) 'iCloud Calendar',
            if (app.calendars.isConnected('google')) 'Google Calendar',
            if (app.notion.isActive) 'Notion',
          ].join(', '),
          icon: LucideIcons.calendarRange,
          trailing: _arrow(context),
          onTap: () => push(context, const IntegrationsScreen()),
        ),
        const Heading('Your', 'privacy'),
        Line(
          title: 'Encryption, app lock and what others see',
          subtitle: [
            if (store.isVaultOn) 'Text locked in Todoist',
            if (app.lock.isOn) 'App lock on',
          ].join(', '),
          icon: LucideIcons.shieldCheck,
          trailing: _arrow(context),
          onTap: () => push(context, const PrivacyScreen()),
        ),
        const Heading('Dates and', 'time'),
        Line(
          title: 'Week starts on',
          subtitle: weekdayNames[store.weekStart - 1],
          icon: LucideIcons.calendarDays,
          onTap: () => choose(
            'Week starts on',
            {
              for (final d in const [1, 6, 7]) d: weekdayNames[d - 1],
            },
            store.weekStart,
            (v) => store.setSetting('week_start', v),
          ),
        ),
        Line(
          title: 'Typed dates like 3/4 mean',
          subtitle: store.dates.dayFirst ? '3 April' : 'March 4',
          icon: LucideIcons.calendar,
          onTap: () => choose(
            'Typed dates',
            const {true: 'Day first, 3 April', false: 'Month first, March 4'},
            store.dates.dayFirst,
            (v) => store.setSetting('day_first', v),
          ),
        ),
        SwitchLine(
          title: '24-hour time',
          value: context.h24,
          onChanged: (v) => store.setSetting('h24', v),
        ),
        const Heading('Reminders and', 'sounds'),
        if (Device.hasNotices) ...[
          Line(
            title: 'Allow notifications',
            icon: LucideIcons.bellRing,
            onTap: () async {
              final ok = await app.notifier.requestPermission();
              toastOn(
                messenger,
                ok
                    ? 'Notifications are on'
                    : 'Turn them on in the Settings app, under Cadence',
              );
            },
          ),
          Line(
            title: 'Remind me of timed tasks',
            subtitle: autoOptions[auto] ?? '$auto minutes before',
            icon: LucideIcons.bell,
            onTap: () => choose(
              'Timed tasks',
              autoOptions,
              auto,
              (v) => store.setSetting('auto_reminder', v),
            ),
          ),
          Line(
            title: 'Morning plan',
            subtitle: plan == null ? 'Off' : clockText(plan),
            icon: LucideIcons.sunrise,
            trailing: plan == null
                ? null
                : QuietIcon(
                    LucideIcons.x,
                    label: 'Turn off morning plan',
                    onPressed: () => store.setSetting('daily_plan', null),
                  ),
            onTap: () async {
              final t = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(
                  hour: (plan ?? 480) ~/ 60,
                  minute: (plan ?? 480) % 60,
                ),
              );
              if (t != null) {
                store.setSetting('daily_plan', t.hour * 60 + t.minute);
                go(app.notifier.requestPermission());
              }
            },
          ),
          SwitchLine(
            title: 'Tell me when a focus round ends',
            value: store.setting<bool>('notify_focus') != false,
            onChanged: (v) => store.setSetting('notify_focus', v),
          ),
        ],
        Line(
          title: 'Focus sounds',
          subtitle: FocusFeedback.packs[pack],
          icon: LucideIcons.volume2,
          onTap: () => choose('Focus sounds', FocusFeedback.packs, pack, (v) {
            store.setSetting('sound_pack', v);
            go(app.feedback.play('focus_complete', from: v));
          }),
        ),
        SwitchLine(
          title: 'Keep the screen on while focusing',
          value: store.setting<bool>('keep_awake') != false,
          onChanged: (v) => store.setSetting('keep_awake', v),
        ),
        const Heading('Your', 'goals'),
        NumberLine(
          'Tasks a day',
          store.dailyGoal,
          '',
          0,
          50,
          1,
          (v) => store.updateGoals(daily: v),
        ),
        NumberLine(
          'Tasks a week',
          store.weeklyGoal,
          '',
          0,
          300,
          5,
          (v) => store.updateGoals(weekly: v),
        ),
        Heading('Data on this', deviceName),
        Text(
          '${store.isSignedIn ? 'Tasks live in your Todoist account. Focus sessions, habits, estimates '
                    'and anything your plan does not store stay here, so back them up.' : 'Everything is kept here, so back it up.'} '
          'A copy is also made every day and kept for a week.',
          style: context.type.bodySmall,
        ),
        Line(
          title: 'Export a backup',
          icon: LucideIcons.upload,
          onTap: () => go(
            shareText(
              'Cadence ${isoDate(store.today)}.json',
              app.exportBackup(),
            ),
          ),
        ),
        Line(
          title: 'Restore from a file',
          icon: LucideIcons.download,
          onTap: () async {
            final text = await pickTextFile(messenger, const ['json']);
            if (text == null) return;
            try {
              app.importBackup(text);
              toastOn(messenger, 'Backup restored');
            } on FormatException catch (e) {
              toastOn(messenger, e.message);
            }
          },
        ),
        Line(
          title: 'Restore a daily copy',
          icon: LucideIcons.history,
          onTap: () async {
            final copies = await app.backups();
            if (!context.mounted) return;
            if (copies.isEmpty) {
              toastOn(messenger, 'No daily copy yet');
              return;
            }
            await showActions(context, 'Daily copies', [
              for (final b in copies)
                SheetAction(
                  '${b['exported_at']}'.substring(0, 16).replaceFirst('T', ' '),
                  LucideIcons.history,
                  () {
                    app.restore(b);
                    toastOn(messenger, 'Copy restored');
                  },
                ),
            ]);
          },
        ),
        const Heading('About', 'Cadence'),
        Text(
          'An independent client that uses the Todoist API. Not created by, '
          'affiliated with, or supported by Doist. Based on Pomodoist and '
          'licensed under AGPL-3.0.',
          style: context.type.bodySmall,
        ),
        Line(
          title: 'Open-source licences',
          icon: LucideIcons.info,
          onTap: () =>
              showLicensePage(context: context, applicationName: 'Cadence'),
        ),
      ],
    );
  }

  static Widget _arrow(BuildContext context) =>
      Icon(LucideIcons.chevronRight, size: 16, color: context.ink.faint);

  static Future<void> _signOut(BuildContext context) async {
    final app = context.app;
    final waiting = app.store.pendingCount;
    final ok =
        app.store.isDemo ||
        await confirm(
          context,
          title: app.store.isLocal ? 'Erase everything?' : 'Sign out?',
          body: [
            if (app.store.isLocal)
              'All tasks, focus sessions, habits, calendar events and daily '
                  'backups on this $deviceName are deleted, together with '
                  'every connection and your privacy key. Export a backup and '
                  'save your recovery code first to keep them.'
            else
              'Your tasks and everything else stay on this $deviceName, but '
                  'no longer sync with Todoist. You can then remove the '
                  'tasks that came from Todoist here in the settings.',
            if (waiting > 0)
              '${plural(waiting, 'change')} not yet in Todoist. Signing in to '
                  'the same account again sends ${waiting == 1 ? 'it' : 'them'}.',
          ].join('\n\n'),
          action: app.store.isLocal ? 'Erase everything' : 'Sign out',
          danger: app.store.isLocal,
        );
    if (!ok || !context.mounted) return;
    await (app.store.isLocal
        ? app.eraseAll()
        : app.store.isDemo
        ? app.leave()
        : app.signOut());
  }

  static Future<void> _removeTodoist(BuildContext context) async {
    final app = context.app;
    final messenger = ScaffoldMessenger.of(context);
    final copies = [
      if (app.notion.isActive) 'Notion',
      if (app.caldav.isActive) app.caldav.host,
    ];
    final mirrored = ['apple', 'icloud', 'google'].any(app.calendars.mirrors);
    final ok = await confirm(
      context,
      title: 'Remove Todoist tasks?',
      body: [
        '${plural(app.store.todoistTaskCount, 'open task')} and the finished '
            'tasks, projects, labels, filters and comments from Todoist are '
            'removed from this $deviceName. Your Todoist account keeps them.',
        'What you added after signing out stays, with the projects it is in.',
        if (app.store.hasUnsentChanges)
          'What you changed on tasks from Todoist after signing out is lost.',
        if (copies.isNotEmpty) 'The copies in ${copies.join(' and ')} stay.',
        if (mirrored) 'Their entries in your calendar are removed.',
        'The daily backups keep them for up to a week.',
      ].join('\n\n'),
      action: 'Remove Todoist tasks',
    );
    if (!ok) return;
    await app.removeTodoist();
    toastOn(messenger, 'Todoist tasks removed');
  }
}
