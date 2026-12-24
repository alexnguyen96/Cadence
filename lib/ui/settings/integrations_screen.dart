import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../integrations/device_calendar.dart';
import '../../integrations/calendar_hub.dart';
import '../../integrations/google_calendar.dart';
import '../../integrations/notion.dart';
import '../../services/secrets.dart';
import '../common/app_scope.dart';
import '../common/art.dart';
import 'caldav_connect.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../tasks/task_detail.dart' show openLink;
import '../common/theme.dart';
import '../../core/device.dart';

class IntegrationsScreen extends StatelessWidget {
  const IntegrationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    context.store;
    return ListenableBuilder(
      listenable: Listenable.merge([app.calendars, app.notion, app.caldav]),
      builder: (context, _) => Screen(
        title: const TwoTone('Connected', 'apps'),
        subtitle:
            'Changes work both ways, except for calendars you set to one way. '
            'Under Privacy you can lock your text or '
            'hide titles before anything is sent.',
        children: [
          const _CalDavCard(),
          const Gap(14),
          if (Device.hasGoogle) ...[const _GoogleCard(), const Gap(14)],
          if (Device.hasICloud) ...[const _ICloudCard(), const Gap(14)],
          if (app.calendars.device != null) ...[
            _CalendarCard(
              id: 'apple',
              name: Device.calendars,
              about: Device.isIPhone && app.calendars.isConnected('icloud')
                  ? 'The other accounts in the settings of this $deviceName, '
                        'such as Outlook. iCloud is connected on its own.'
                  : 'Every account in the settings of this $deviceName, such '
                        'as ${Device.isAndroid ? 'Google, Outlook and DAVx5' : 'iCloud and Outlook'}.',
              connect: app.calendars.connectDevice,
              brand: Device.isAndroid ? null : const Brand('apple'),
            ),
            const Gap(14),
          ],
          const _NotionCard(),
        ],
      ),
    );
  }
}

class _CalendarCard extends StatefulWidget {
  const _CalendarCard({
    required this.id,
    required this.name,
    required this.about,
    required this.connect,
    this.action = 'Connect',
    this.extra,
    this.brand,
  });
  final String id;
  final String name;
  final String about;
  final Future<void> Function() connect;
  final String action;
  final Brand? brand;

  /// Shown under the button while it is not connected.
  final Widget? extra;
  @override
  State<_CalendarCard> createState() => _CalendarCardState();
}

class _CalendarCardState extends State<_CalendarCard> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = CalendarHub.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final hub = app.calendars;
    final on = hub.isConnected(widget.id);
    final error = _error ?? hub.errorOf(widget.id);
    final last = hub.lastRun(widget.id);
    final shown = hub.shownIn(widget.id);
    return LineCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(
            LucideIcons.calendarDays,
            widget.name,
            on,
            brand: widget.brand,
          ),
          const Gap(6),
          Text(widget.about, style: context.type.bodySmall),
          if (error != null) _ErrorText(error),
          const Gap(10),
          if (!on) ...[
            BlockButton(
              widget.action,
              busy: _busy,
              onPressed: () => _run(widget.connect),
            ),
            ?widget.extra,
          ] else ...[
            if (last != null)
              Text(
                'Synced ${context.time(last)}',
                style: context.type.bodySmall,
              ),
            SwitchLine(
              title: 'Keep events in Cadence',
              subtitle:
                  'You can edit them here, and they stay after you disconnect',
              value: hub.imports(widget.id),
              onChanged: _busy || hub.isBusy
                  ? null
                  : (v) => _run(() => hub.setImport(widget.id, v)),
            ),
            if (hub.imports(widget.id)) ...[
              SwitchLine(
                title: 'One-way sync',
                subtitle:
                    'Events you edit or delete in Cadence stay as they are in '
                    '${widget.name}',
                value: hub.oneWay(widget.id),
                onChanged: (v) => hub.setOneWay(widget.id, v),
              ),
              if (app.events.hiddenCount(widget.id) case final n when n > 0)
                PlusAction(
                  'Bring back ${plural(n, 'deleted event')}',
                  icon: LucideIcons.undo2,
                  onPressed: () {
                    app.events.bringBack(widget.id);
                    app.bridgeSoon();
                  },
                ),
            ],
            SwitchLine(
              title: 'Put my tasks in this calendar',
              subtitle: 'In a calendar of their own, named Cadence',
              value: hub.mirrors(widget.id),
              onChanged: _busy || hub.isBusy
                  ? null
                  : (v) => _run(() => hub.setMirror(widget.id, v)),
            ),
            for (final c in hub.calendarsOf(widget.id))
              if (c.name != CalendarHub.calendarName)
                SwitchLine(
                  title: c.name,
                  subtitle: c.account,
                  value: shown.contains(c.id),
                  onChanged: (v) =>
                      _run(() => hub.setShown(widget.id, c.id, v)),
                ),
            Wrap(
              spacing: 16,
              children: [
                PlusAction(
                  hub.isBusy ? 'Syncing' : 'Sync now',
                  icon: LucideIcons.refreshCw,
                  onPressed: hub.isBusy
                      ? null
                      : () => _run(() async {
                          await hub.sync();
                          await hub.reload();
                          await app.notion.sync();
                        }),
                ),
                PlusAction(
                  'Disconnect',
                  icon: LucideIcons.x,
                  onPressed: () => _run(() async {
                    final kept = hub.dataOf(widget.id);
                    await hub.disconnect(widget.id);
                    if (context.mounted && kept.events + kept.tasks > 0) {
                      toast(context, 'Your events stay in Cadence');
                    }
                  }),
                ),
              ],
            ),
          ],
          _KeptData(id: widget.id, name: widget.name),
        ],
      ),
    );
  }
}

/// What a calendar brought into the app, with a way to delete it at any time.
class _KeptData extends StatelessWidget {
  const _KeptData({required this.id, required this.name});
  final String id;
  final String name;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final data = app.calendars.dataOf(id);
    if (data.events + data.tasks == 0) return const SizedBox();
    final what = [
      if (data.events > 0) plural(data.events, 'event'),
      if (data.tasks > 0) plural(data.tasks, 'task'),
    ].join(' and ');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Line(
        title: 'Delete $name data',
        subtitle: '$what in Cadence',
        icon: LucideIcons.trash2,
        onTap: () async {
          final messenger = ScaffoldMessenger.of(context);
          final ok = await confirm(
            context,
            title: 'Delete $what?',
            body: [
              'They are removed from Cadence. $name keeps its own copy.',
              if (app.calendars.isConnected(id))
                'This also disconnects $name, or they would come right back.',
              if (data.tasks > 0)
                'The tasks are removed from the other services your task list '
                    'syncs with too.',
              if (app.notion.isActive && data.events > 0)
                'Rows already in Notion stay there.',
            ].join('\n\n'),
            action: 'Delete from Cadence',
          );
          if (!ok) return;
          await app.deleteCalendarData(id);
          toastOn(messenger, 'Deleted $what');
        },
      ),
    );
  }
}

/// Google Calendar, by signing in or through the accounts of the system.
class _GoogleCard extends StatelessWidget {
  const _GoogleCard();

  Future<void> _signIn(BuildContext context) async {
    final hub = context.app.calendars;
    final client = await hub.googleClient();
    if (client != null) return hub.connectGoogle(client);
    if (!context.mounted) return;
    // Without a registration of its own the app cannot open Google's page.
    if (hub.device == null) return _ownClient(context);
    await _system(context);
  }

  static Future<void> _ownClient(BuildContext context) async {
    final app = context.app;
    final saved = await app.secrets.read(Secret.googleClient);
    if (!context.mounted) return;
    final id = await askText(
      context,
      title: 'Google',
      second: 'client ID',
      note:
          'From your own project in the Google Cloud console, of the type iOS. '
          'The guide in the README shows each step.',
      hint: '…apps.googleusercontent.com',
      value: saved ?? '',
      action: 'Continue to Google',
    );
    if (id != null) await app.calendars.connectGoogle(id);
  }

  /// The system signs in to Google and Cadence uses that account.
  static Future<void> _system(BuildContext context) async {
    final hub = context.app.calendars;
    final accounts = await DeviceCalendar.accounts();
    if (!context.mounted) return;
    String? chosen;
    bool isGoogle(String name) =>
        RegExp('google|gmail', caseSensitive: false).hasMatch(name);
    accounts.sort((a, b) => (isGoogle(b) ? 1 : 0) - (isGoogle(a) ? 1 : 0));
    await showSheet<void>(
      context,
      (sheet) => SheetBody(
        title: 'Sign in with',
        second: 'Google',
        children: [
          Text(
            'This $deviceName signs in to Google for you:\n\n'
            '1. ${Device.accountSettings}\n'
            '2. Sign in and leave Calendar switched on.\n'
            '3. Come back and choose the account here.',
            style: sheet.type.bodySmall,
          ),
          const Gap(12),
          for (final name in accounts)
            Line(
              title: name,
              subtitle: isGoogle(name) ? 'Google account' : null,
              icon: LucideIcons.circleUserRound,
              onTap: () {
                chosen = name;
                Navigator.of(sheet).pop();
              },
            ),
        ],
      ),
    );
    if (chosen != null) await hub.connectSystemGoogle(chosen!);
  }

  @override
  Widget build(BuildContext context) {
    final hub = context.app.calendars;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CalendarCard(
          id: 'google',
          name: 'Google Calendar',
          brand: const Brand('googlecalendar'),
          about: hub.isConnected('google')
              ? hub.tasksNote ??
                    (hub.systemGoogle == null
                        ? hub.oneWay('google')
                              ? 'Events come in one way. Google Tasks sync '
                                    'both ways.'
                              : 'Events and Google Tasks sync both ways.'
                        : 'Signed in through ${hub.systemGoogle} in Settings. '
                              'Google Tasks need the direct sign-in.')
              : 'Brings your events into Cadence and puts your tasks in a '
                    'calendar named Cadence.',
          action: 'Sign in with Google',
          connect: () => _signIn(context),
          extra: _GoogleWays(
            own: Device.takesGoogleClient ? () => _ownClient(context) : null,
            system: hub.device == null ? null : () => _system(context),
          ),
        ),
      ],
    );
  }
}

/// The calendars of an Apple Account, read from iCloud itself.
class _ICloudCard extends StatelessWidget {
  const _ICloudCard();

  static Future<void> _connect(BuildContext context) async {
    final app = context.app;
    if (!await connectICloud(context)) return;
    await app.calendars.sync();
    await app.calendars.reload();
    app.bridgeSoon();
  }

  @override
  Widget build(BuildContext context) {
    final hub = context.app.calendars;
    return _CalendarCard(
      id: 'icloud',
      name: 'iCloud Calendar',
      brand: const Brand('icloud'),
      about: !hub.isConnected('icloud')
          ? 'Brings your events into Cadence straight from iCloud, on every '
                'device. You need a password that you make for Cadence.'
          : hub.oneWay('icloud')
          ? 'Events come in one way, straight from iCloud.'
          : 'Events sync both ways, straight with iCloud.',
      action: 'Sign in to iCloud',
      connect: () => _connect(context),
    );
  }
}

class _GoogleWays extends StatelessWidget {
  const _GoogleWays({this.own, this.system});
  final Future<void> Function()? own;
  final Future<void> Function()? system;

  @override
  Widget build(BuildContext context) {
    void run(Future<void> Function() action) {
      final messenger = ScaffoldMessenger.of(context);
      action().catchError(
        (Object e) => toastOn(messenger, CalendarHub.describe(e)),
      );
    }

    Widget way(String label, IconData icon, Future<void> Function() action) =>
        Line(
          title: label,
          icon: icon,
          trailing: Icon(
            LucideIcons.chevronRight,
            size: 16,
            color: context.ink.faint,
          ),
          onTap: () => run(action),
        );

    return Column(
      children: [
        const Gap(6),
        if (system != null)
          way('Use an account from Settings', LucideIcons.smartphone, system!),
        if (own != null) way('Use my client ID', LucideIcons.keyRound, own!),
      ],
    );
  }
}

/// Nextcloud, Tasks.org and every other CalDAV server.
class _CalDavCard extends StatelessWidget {
  const _CalDavCard();

  @override
  Widget build(BuildContext context) {
    final link = context.app.caldav;
    final last = link.lastRun;
    return LineCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(
            LucideIcons.server,
            link.isActive ? link.name : 'Nextcloud, Tasks.org, CalDAV',
            link.isActive,
            brand: link.isActive ? Brand.of(link.name) : null,
          ),
          const Gap(6),
          Text(
            link.isActive
                ? 'Projects and lists on ${link.host} stay the same on both '
                      'sides.'
                : Device.isWeb
                ? 'Most servers, Nextcloud included, refuse connections from '
                      'web pages. Connect them in the phone or Mac app.'
                : 'Keeps your projects as task lists on a server you choose. '
                      'Tasks.org and other apps can use the same lists.',
            style: context.type.bodySmall,
          ),
          if (link.error != null) _ErrorText(link.error!),
          for (final note in link.notes) _ErrorText(note),
          if (link.isBusy)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Busy(line: true),
            ),
          const Gap(10),
          if (!link.isActive)
            BlockButton(
              'Choose a service',
              onPressed: () => connectCalDav(context),
            )
          else
            Wrap(
              spacing: 16,
              children: [
                PlusAction(
                  link.isBusy
                      ? 'Syncing'
                      : last == null
                      ? 'Sync now'
                      : 'Synced ${context.time(last)}, sync now',
                  icon: LucideIcons.refreshCw,
                  onPressed: link.isBusy ? null : link.sync,
                ),
                PlusAction(
                  'Disconnect',
                  icon: LucideIcons.x,
                  onPressed: link.disconnect,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _NotionCard extends StatefulWidget {
  const _NotionCard();
  @override
  State<_NotionCard> createState() => _NotionCardState();
}

class _NotionCardState extends State<_NotionCard> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = CalendarHub.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    final notion = context.app.notion;
    List<NotionSource> found;
    if (notion.hasToken) {
      found = await notion.sources();
    } else {
      final token = await askText(
        context,
        title: 'Notion',
        second: 'token',
        hint: 'ntn_…',
        action: 'Continue',
        obscure: true,
      );
      if (token == null) return;
      found = await notion.connect(token);
    }
    if (!mounted) return;
    if (found.isEmpty) {
      throw const IntegrationException(
        'No database is shared with this integration. In Notion open the '
        'database, choose Connections in its menu, and add your integration.',
      );
    }
    NotionSource? chosen;
    await showActions(context, 'Choose a database', [
      for (final s in found)
        SheetAction(s.name, LucideIcons.database, () => chosen = s),
    ]);
    if (chosen == null || !mounted) return;
    bool? events;
    await showActions(context, 'What should sync?', [
      SheetAction(
        'Tasks and events',
        LucideIcons.calendarDays,
        () => events = true,
        detail: 'Events of the calendars you connect get rows too',
      ),
      SheetAction('Only tasks', LucideIcons.listTodo, () => events = false),
    ]);
    if (events == null) return;
    await notion.setSyncsEvents(events!);
    await notion.choose(chosen!);
  }

  static String _nameOf(String source) => switch (source) {
    'google' => 'Google Calendar',
    'icloud' => 'iCloud Calendar',
    _ => Device.calendars,
  };

  List<Widget> _eventLines(BuildContext context) {
    final notion = context.app.notion;
    final hub = context.app.calendars;
    final home = hub.home;
    final on = notion.syncsEvents;
    return [
      SwitchLine(
        title: 'Sync events',
        subtitle: !on
            ? 'Only tasks sync. Rows of events stay in Notion as they are'
            : home == null && context.app.events.all.isEmpty
            ? 'Connect a calendar on this page first'
            : 'Changes to events work both ways',
        value: on,
        onChanged: (v) => _run(() => notion.setSyncsEvents(v)),
      ),
      if (on && home != null)
        Line(
          title: 'New events go to',
          subtitle: hub.oneWay(home.source)
              ? '${home.calendar.name}, but only in Cadence with one-way sync'
              : '${home.calendar.name}, for new rows of the kind Event',
          trailing: Icon(
            LucideIcons.chevronRight,
            size: 16,
            color: context.ink.faint,
          ),
          onTap: () => showActions(context, 'New events go to', [
            for (final h in hub.homes)
              SheetAction(
                h.calendar.name,
                LucideIcons.calendarDays,
                () => hub.setHome(h),
                detail: _nameOf(h.source),
                selected:
                    h.source == home.source &&
                    h.calendar.id == home.calendar.id,
              ),
          ]),
        ),
      if (on)
        for (final id in hub.onlyShown)
          PlusAction(
            'Include ${_nameOf(id)}',
            onPressed: () => _run(() => notion.setSyncsEvents(true)),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final notion = context.app.notion;
    final store = context.store;
    final error = _error ?? notion.error;
    final last = DateTime.tryParse(store.setting<String>('notion_run') ?? '');
    final progress = notion.progress;
    return LineCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(
            LucideIcons.database,
            'Notion',
            notion.isActive,
            brand: const Brand('notion'),
          ),
          const Gap(6),
          Text(
            notion.isActive
                ? '${notion.syncsEvents ? 'Tasks and events' : 'Tasks'} sync '
                      'with ${notion.databaseName}. New rows become tasks.'
                : 'Syncs tasks, and events if you like, with one Notion '
                      'database. Missing columns are added, yours stay as '
                      'they are.',
            style: context.type.bodySmall,
          ),
          if (error != null) _ErrorText(error),
          if (notion.isBusy)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: progress == null || progress.$2 == 0
                  ? const Busy(line: true)
                  : LinearProgressIndicator(
                      minHeight: 3,
                      value: progress.$1 / progress.$2,
                    ),
            ),
          if (progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '${progress.$1} of ${plural(progress.$2, 'new row')} added. If '
                'you leave Cadence, it goes on when you come back.',
                style: context.type.bodySmall,
              ),
            ),
          const Gap(10),
          if (!notion.isActive) ...[
            BlockButton(
              notion.hasToken ? 'Choose a database' : 'Connect',
              busy: _busy,
              onPressed: () => _run(_connect),
            ),
            PlusAction(
              'Create a Notion token',
              icon: LucideIcons.externalLink,
              onPressed: () => openLink(
                context,
                'https://www.notion.so/profile/integrations',
              ),
            ),
          ] else ...[
            ..._eventLines(context),
            Wrap(
              spacing: 16,
              children: [
                PlusAction(
                  notion.isBusy
                      ? 'Syncing'
                      : last == null
                      ? 'Sync now'
                      : 'Synced ${context.time(last)}, sync now',
                  icon: LucideIcons.refreshCw,
                  onPressed: notion.isBusy ? null : () => _run(notion.sync),
                ),
                PlusAction(
                  'Disconnect',
                  icon: LucideIcons.x,
                  onPressed: () => _run(notion.disconnect),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.icon, this.name, this.on, {this.brand});
  final IconData icon;
  final Brand? brand;
  final String name;
  final bool on;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconTile(icon, brand: brand),
      const SizedBox(width: 12),
      Expanded(child: Text(name, style: context.type.titleMedium)),
      if (on)
        Icon(
          LucideIcons.circleCheck,
          size: 18,
          color: context.ink.accent,
          semanticLabel: 'Connected',
        ),
    ],
  );
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(
      liveRegion: true,
      child: Text(
        text,
        style: context.type.bodySmall?.copyWith(color: context.ink.danger),
      ),
    ),
  );
}
