import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../integrations/caldav.dart';
import '../../integrations/calendar_hub.dart' show CalendarHub;
import '../../integrations/integration_exception.dart';
import '../common/app_scope.dart';
import '../common/art.dart';
import '../common/kit.dart';
import '../common/theme.dart';
import '../tasks/task_detail.dart' show openLink;

/// Services known to keep tasks over CalDAV, with their addresses.
const _services = [
  (
    'Tasks.org',
    'https://caldav.tasks.org/',
    'Create an app password at tasks.org/account',
  ),
  ('mailbox.org', 'https://dav.mailbox.org/', 'Your address and password'),
  ('Posteo', 'https://posteo.de:8443/', 'Your address and password'),
  (
    'Fastmail',
    'https://caldav.fastmail.com/',
    'Create an app password in Settings, Privacy & Security',
  ),
  (
    'Infomaniak',
    'https://sync.infomaniak.com/',
    'Your sync user name and an app password',
  ),
  (
    'Vikunja Cloud',
    'https://app.vikunja.cloud/dav/',
    'Create a CalDAV token in your Vikunja settings',
  ),
];

/// Asks for a service and an account, then connects.
Future<void> connectCalDav(BuildContext context) async {
  Future<void> Function()? next;
  await showActions(context, 'Where should tasks go?', [
    SheetAction(
      'Nextcloud',
      LucideIcons.cloud,
      () => next = () => _nextcloud(context),
      detail: 'Sign in on your own server',
      brand: Brand.of('Nextcloud'),
    ),
    for (final (name, url, note) in _services)
      SheetAction(
        name,
        LucideIcons.server,
        () => next = () => _account(context, name: name, url: url, note: note),
        brand: Brand.of(name),
      ),
    SheetAction(
      'Another CalDAV server',
      LucideIcons.globe,
      () => next = () => _account(
        context,
        name: '',
        note:
            'For example Radicale, Baïkal, Vikunja or a Synology. The server '
            'must offer task lists.',
      ),
      detail: 'Enter its address',
    ),
  ]);
  if (context.mounted) await next?.call();
}

Future<void> _nextcloud(BuildContext context) async {
  final link = context.app.caldav;
  final messenger = ScaffoldMessenger.of(context);
  final server = await askText(
    context,
    title: 'Your',
    second: 'Nextcloud',
    note:
        'You sign in on your server’s own page. Cadence gets a separate app '
        'password that you can revoke there.',
    hint: 'cloud.example.com',
    action: 'Continue',
  );
  if (server == null || !context.mounted) return;
  var cancelled = false;
  try {
    final login = await NextcloudLogin.start(server);
    if (!context.mounted) return;
    final inApp = await supportsLaunchMode(LaunchMode.inAppBrowserView);
    await launchUrl(
      login.page,
      mode: inApp
          ? LaunchMode.inAppBrowserView
          : LaunchMode.externalApplication,
    );
    if (!context.mounted) return;
    final waiting = showSheet<void>(
      context,
      (sheet) => SheetBody(
        title: 'Waiting for',
        second: 'Nextcloud',
        footer: BlockButton(
          'Cancel',
          quiet: true,
          onPressed: () => Navigator.of(sheet).pop(),
        ),
        children: [
          Text(
            'Allow access in the browser, then come back here.',
            style: sheet.type.bodySmall,
          ),
          const Gap(16),
          const Busy(line: true),
          PlusAction(
            'Open the page again',
            icon: LucideIcons.externalLink,
            onPressed: () =>
                launchUrl(login.page, mode: LaunchMode.externalApplication),
          ),
        ],
      ),
    ).whenComplete(() => cancelled = true);
    final account = await login.finish(cancelled: () => cancelled);
    if (account == null) return;
    if (await supportsCloseForLaunchMode(LaunchMode.inAppBrowserView)) {
      await closeInAppWebView();
    }
    if (!cancelled && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    await waiting;
    await link.connect(account);
  } catch (e) {
    toastOn(messenger, CalendarHub.describe(e));
  }
}

Future<void> _account(
  BuildContext context, {
  required String name,
  String? url,
  required String note,
}) => showSheet<void>(
  context,
  (_) => _AccountSheet(
    name: name,
    url: url,
    note: note,
    connect: context.app.caldav.connect,
  ),
);

/// Signs in to the calendars of an Apple Account. True once that worked.
Future<bool> connectICloud(BuildContext context) async {
  final hub = context.app.calendars;
  await showSheet<void>(
    context,
    (_) => _AccountSheet(
      name: 'iCloud',
      url: 'https://caldav.icloud.com/',
      note:
          'Apple lets other apps in with a password made for each of them:\n\n'
          '1. Sign in at account.apple.com.\n'
          '2. Open Sign-In and Security, then App-Specific Passwords.\n'
          '3. Create one named Cadence and paste it here.',
      link: ('Open account.apple.com', 'https://account.apple.com/'),
      userHint: 'Email of your Apple Account',
      passwordHint: 'App-specific password',
      connect: (a) => hub.connectICloud(a.user, a.password),
    ),
  );
  return hub.isConnected('icloud');
}

class _AccountSheet extends StatefulWidget {
  const _AccountSheet({
    required this.name,
    this.url,
    required this.note,
    this.link,
    this.userHint = 'User name',
    this.passwordHint = 'App password',
    required this.connect,
  });
  final String name;
  final String? url;
  final String note;

  /// Where to get the password: what the button says and what it opens.
  final (String, String)? link;
  final String userHint;
  final String passwordHint;

  /// Checks the account and keeps it, or throws.
  final Future<void> Function(CalDavAccount account) connect;
  @override
  State<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<_AccountSheet> {
  late final _url = TextEditingController(text: widget.url);
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final address = CalDavAccount.address(_url.text);
      if (_user.text.trim().isEmpty || _password.text.isEmpty) {
        throw const IntegrationException('Fill in both fields');
      }
      await widget.connect(
        CalDavAccount(
          url: '$address',
          user: _user.text.trim(),
          password: _password.text,
          name: widget.name.isEmpty ? address.host : widget.name,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = CalendarHub.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.name.isEmpty ? 'CalDAV' : widget.name,
    second: 'account',
    footer: BlockButton('Connect', busy: _busy, onPressed: _connect),
    children: [
      Text(widget.note, style: context.type.bodySmall),
      if (widget.link case (final label, final address))
        PlusAction(
          label,
          icon: LucideIcons.externalLink,
          onPressed: () => openLink(context, address),
        ),
      const Gap(12),
      if (widget.url == null) ...[
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(hintText: 'https://'),
        ),
        const Gap(8),
      ],
      AutofillGroup(
        child: Column(
          children: [
            TextField(
              controller: _user,
              autocorrect: false,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.username],
              decoration: InputDecoration(hintText: widget.userHint),
            ),
            const Gap(8),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(hintText: widget.passwordHint),
              onSubmitted: (_) => _connect(),
            ),
          ],
        ),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: context.type.bodySmall?.copyWith(
                color: context.ink.danger,
              ),
            ),
          ),
        ),
    ],
  );
}
