import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../services/app_lock.dart';
import '../common/app_scope.dart';
import '../common/format.dart';
import '../common/kit.dart';
import '../common/theme.dart';
import '../../core/device.dart';

/// Everything about who can read the user's tasks, in one place.
class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});
  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  bool _canLock = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      AppLock.isAvailable().then((v) {
        if (mounted) setState(() => _canLock = v);
      }),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      toastOn(messenger, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() => _run(() async {
    await context.app.createVault();
    if (mounted) await _showCode(first: true);
  });

  Future<void> _enter() async {
    final code = await askText(
      context,
      title: 'Recovery',
      second: 'code',
      note: 'The 36 letters and digits you saved on your other device.',
      hint: 'XXXX-XXXX-…',
      action: 'Use this key',
    );
    if (code != null && mounted) {
      await _run(() => context.app.enterVault(code));
    }
  }

  Future<void> _showCode({bool first = false}) async {
    final app = context.app;
    if (!first && _canLock && !await app.lock.confirm('Show your key')) return;
    if (!mounted) return;
    final code = app.store.vault!.code;
    await showSheet<void>(
      context,
      (sheet) => SheetBody(
        title: 'Your recovery',
        second: 'code',
        footer: BlockButton(
          'I have saved it',
          onPressed: () => Navigator.of(sheet).pop(),
        ),
        children: [
          Text(
            'Save this in your password manager or on paper now. It is the '
            'only way to read locked text on another device or after a reset. '
            'Nobody can send you a new one.',
            style: sheet.type.bodySmall,
          ),
          const Gap(16),
          LineCard(
            child: SelectableText(
              code,
              style: sheet.type.titleMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                height: 1.6,
              ),
            ),
          ),
          const Gap(8),
          PlusAction(
            'Copy',
            icon: LucideIcons.copy,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              toast(context, 'Copied. Clear the clipboard after saving it.');
            },
          ),
        ],
      ),
    );
  }

  Future<void> _lockTodoist(bool on) async {
    final store = context.app.store;
    final ok = await confirm(
      context,
      title: on ? 'Lock your text in Todoist?' : 'Unlock your text in Todoist?',
      body: on
          ? 'Task titles, descriptions, comments, project and section names '
                'are encrypted before they leave this $deviceName. Todoist’s own apps, '
                'search, emails and integrations then only show 🔒 and random '
                'letters.\n\nDates, repeats, priorities, labels, filters and '
                'files stay readable, because Todoist works with them. Shared '
                'projects stay readable for the people in them.\n\nTodoist '
                'may keep older readable copies in its activity log and '
                'backups. Without your recovery code the text is lost.'
          : 'Everything is sent to Todoist again in readable form.',
      action: on ? 'Lock my text' : 'Make it readable',
      danger: !on,
    );
    if (ok) await _run(() => store.setVaultOn(on));
  }

  Future<void> _forget() async {
    final app = context.app;
    final counts = app.store.vaultCounts;
    final messenger = ScaffoldMessenger.of(context);
    if (app.store.isVaultOn ||
        counts.sealed > 0 ||
        app.store.setting<bool>('lock_notion') == true ||
        app.store.setting<bool>('lock_caldav') == true) {
      toastOn(messenger, 'Turn off the locks above first');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Remove the key?',
      body:
          'Backups and older copies locked with it can only be opened with '
          'its recovery code.',
      action: 'Remove from this $deviceName',
    );
    if (ok) await _run(app.forgetVault);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final store = context.store;
    final vault = store.vault;
    final counts = store.vaultCounts;
    final working = _busy || store.pendingCount > 0;

    bool on(String key) => store.setting<bool>(key) == true;
    Widget toggle(
      String key,
      String title,
      String subtitle, [
      ValueChanged<bool>? change,
    ]) => SwitchLine(
      title: title,
      subtitle: subtitle,
      value: on(key),
      onChanged: change ?? (v) => store.setSetting(key, v),
    );

    return Screen(
      title: const TwoTone('Your', 'privacy'),
      subtitle:
          'Cadence has no server, no analytics and no ads. It only talks to '
          'the services you connect.',
      children: [
        const Heading('Lock with', 'your key'),
        if (vault == null) ...[
          Text(
            'With a key, your text is encrypted on this $deviceName before any '
            'service receives it. Only devices with the key can read it.',
            style: context.type.bodySmall,
          ),
          const Gap(12),
          BlockButton('Create my key', busy: _busy, onPressed: _create),
          const Gap(8),
          BlockButton(
            'I already have a recovery code',
            quiet: true,
            onPressed: _busy ? null : _enter,
          ),
          if (store.shutCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '${plural(store.shutCount, 'entry', 'entries')} in your account '
                'are locked with a key this $deviceName does not have.',
                style: context.type.bodySmall?.copyWith(
                  color: context.ink.danger,
                ),
              ),
            ),
        ] else ...[
          if (store.isSignedIn)
            SwitchLine(
              title: 'Lock text in Todoist',
              subtitle: !store.isVaultOn
                  ? 'Todoist can read your text'
                  : [
                      '${counts.sealed} locked',
                      if (counts.plain > 0) '${counts.plain} still readable',
                      if (counts.shared > 0) '${counts.shared} shared',
                      if (working) 'working',
                    ].join(', '),
              value: store.isVaultOn,
              onChanged: _busy ? null : _lockTodoist,
            ),
          toggle(
            'lock_notion',
            'Lock text in Notion',
            'Titles and projects become unreadable in Notion too. Dates, '
                'priority and Done still work there.',
            (v) {
              store.setSetting('lock_notion', v);
              unawaited(app.notion.sync());
            },
          ),
          toggle(
            'lock_caldav',
            'Lock text on CalDAV servers',
            'Other apps on the same account, such as Tasks.org, only see 🔒.',
            (v) {
              store.setSetting('lock_caldav', v);
              unawaited(app.caldav.sync());
            },
          ),
          toggle(
            'lock_backup',
            'Lock exported backups',
            'The file only opens with your key',
          ),
          Line(
            title: 'Show recovery code',
            icon: LucideIcons.keyRound,
            onTap: () => unawaited(_showCode()),
          ),
          if (store.shutCount > 0)
            Line(
              title: 'Use another recovery code',
              subtitle:
                  '${plural(store.shutCount, 'entry', 'entries')} need a '
                  'different key',
              icon: LucideIcons.key,
              onTap: _enter,
            ),
          Line(
            title: 'Remove the key from this $deviceName',
            icon: LucideIcons.trash2,
            onTap: _forget,
          ),
        ],
        Heading('On this', deviceName),
        if (_canLock)
          SwitchLine(
            title: 'Ask who is there',
            subtitle: 'Face, fingerprint or passcode before tasks are shown',
            value: app.lock.isOn,
            onChanged: (v) async {
              if (await app.lock.setOn(v)) app.setShield('app_lock', v);
            },
          ),
        if (app.lock.isOn)
          Segments<int>(
            value: app.lock.grace,
            options: const {0: 'At once', 1: 'After 1 min', 15: 'After 15 min'},
            onChanged: (v) => store.setSetting('lock_after', v),
          ),
        if (Device.hasCover)
          SwitchLine(
            title: 'Hide in the app switcher',
            subtitle: Device.isAndroid ? 'Also blocks screenshots' : null,
            value: store.setting<bool>('cover') ?? app.lock.isOn,
            onChanged: (v) => app.setShield('cover', v),
          ),
        if (Device.hasNotices)
          toggle(
            'hide_notices',
            'Hide titles in notifications',
            'The lock screen only says that a task or event is due',
          ),
        if (Device.asksAboutBackups)
          SwitchLine(
            title: 'Keep out of $deviceName backups',
            subtitle:
                'Your tasks are not copied into iCloud or computer backups. '
                'Export a backup yourself.',
            value: on('skip_backup'),
            onChanged: (v) => app.setShield('skip_backup', v),
          ),
        const Heading('In your', 'calendars'),
        toggle(
          'mask_calendar',
          'Only write “Busy”',
          'Your calendars get the time of a task, not its title',
        ),
        const Heading('What services', 'can see'),
        for (final (icon, title, text) in const [
          (
            LucideIcons.listTodo,
            'Todoist',
            'Says it never sells data. It can read everything that is not '
                'locked with your key.',
          ),
          (
            LucideIcons.server,
            'Nextcloud or your own server',
            'Whoever runs the server can read tasks that are not locked.',
          ),
          (
            LucideIcons.database,
            'Notion, Google and iCloud',
            'Can read what is synced with them. Notion entries can be locked, '
                'calendar titles can be hidden.',
          ),
        ])
          Line(title: title, subtitle: text, icon: icon),
      ],
    );
  }
}
