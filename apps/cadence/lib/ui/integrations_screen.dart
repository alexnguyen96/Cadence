import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../integrations/calendar_hub.dart';
import '../integrations/google_calendar.dart';
import '../integrations/notion.dart';
import '../services/secrets.dart';
import 'app_scope.dart';
import 'format.dart';
import 'kit.dart';
import 'task_detail.dart' show openLink;
import 'theme.dart';

class IntegrationsScreen extends StatelessWidget {
  const IntegrationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    context.store;
    return ListenableBuilder(
      listenable: Listenable.merge([app.calendars, app.notion]),
      builder: (context, _) => Screen(
        title: const TwoTone('Connected', 'apps'),
        subtitle:
            'Tasks go to a calendar of their own, called Cadence. Changes work '
            'both ways, and your other calendars are only read.',
        children: [
          _CalendarCard(
            id: 'apple',
            name: 'Apple Calendar',
            about: app.calendars.apple == null ? 'Available on iPhone.' : 'Includes every account added in iOS Settings, also Google and Outlook.',
            connect: app.calendars.apple == null
                ? null
                : app.calendars.connectApple,
          ),
          const Gap(14),
          _CalendarCard(
            id: 'google',
            name: 'Google Calendar',
            about:
                'Connects directly to Google with your own client ID. '
                'If the account is already in iOS Settings, Apple Calendar is easier.',
            connect: () async {
              final saved = await app.secrets.read(Secret.googleClient);
              if (!context.mounted) return;
              final id = await askText(
                context,
                title: 'Google',
                second: 'client ID',
                hint: '…apps.googleusercontent.com',
                value: saved ?? '',
                action: 'Continue to Google',
              );
              if (id != null) await app.calendars.connectGoogle(id);
            },
          ),
          const Gap(14),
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
  });
  final String id;
  final String name;
  final String about;
  final Future<void> Function()? connect;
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
    final hub = context.app.calendars;
    final on = hub.isConnected(widget.id);
    final error = _error ?? hub.errorOf(widget.id);
    final last = hub.lastRun(widget.id);
    final shown = hub.shownIn(widget.id);
    return LineCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(LucideIcons.calendarDays, widget.name, on),
          const Gap(6),
          Text(widget.about, style: context.type.bodySmall),
          if (error != null) _ErrorText(error),
          const Gap(10),
          if (!on)
            BlockButton(
              'Connect',
              busy: _busy,
              onPressed: widget.connect == null
                  ? null
                  : () => _run(widget.connect!),
            )
          else ...[
            SwitchLine(
              title: 'Sync tasks both ways',
              subtitle: hub.mirrors(widget.id)
                  ? last == null
                        ? 'Not synced yet'
                        : 'Synced ${context.time(last)}'
                  : 'Creates a calendar named Cadence',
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
                        }),
                ),
                PlusAction(
                  'Disconnect',
                  icon: LucideIcons.x,
                  onPressed: () => _run(() => hub.disconnect(widget.id)),
                ),
              ],
            ),
          ],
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
    if (chosen != null) await notion.choose(chosen!);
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
          _CardTitle(LucideIcons.database, 'Notion', notion.isActive),
          const Gap(6),
          Text(
            notion.isActive
                ? 'Tasks sync with ${notion.databaseName}. New rows become tasks.'
                : 'Syncs tasks with one Notion database. Missing columns are added, yours stay as they are.',
            style: context.type.bodySmall,
          ),
          if (error != null) _ErrorText(error),
          if (notion.isBusy)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(
                minHeight: 3,
                value: progress == null || progress.$2 == 0
                    ? null
                    : progress.$1 / progress.$2,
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
          ] else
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
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.icon, this.name, this.on);
  final IconData icon;
  final String name;
  final bool on;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconTile(icon),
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

class AiSetupScreen extends StatefulWidget {
  const AiSetupScreen({super.key});
  @override
  State<AiSetupScreen> createState() => _AiSetupScreenState();
}

class _AiSetupScreenState extends State<AiSetupScreen> {
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _hasKey = false;

  @override
  void initState() {
    super.initState();
    final app = context.app;
    _url.text = app.aiBaseUrl;
    _model.text = app.aiModel;
    app.secrets.read(Secret.ai).then((k) {
      if (mounted) setState(() => _hasKey = k != null);
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final app = context.app;
    final navigator = Navigator.of(context);
    app.store
      ..setSetting('ai_url', _url.text.trim())
      ..setSetting('ai_model', _model.text.trim());
    if (_key.text.trim().isNotEmpty) {
      await app.secrets.write(Secret.ai, _key.text.trim());
    }
    await navigator.maybePop();
  }

  @override
  Widget build(BuildContext context) => Screen(
    title: const TwoTone('AI', 'planning'),
    subtitle:
        'Works with any service that offers an OpenAI-compatible chat address, '
        'also one on your own network. Text is sent only when you ask for a plan.',
    children: [
      TextField(
        controller: _url,
        autocorrect: false,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(labelText: 'Server address'),
      ),
      const Gap(12),
      TextField(
        controller: _model,
        autocorrect: false,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(labelText: 'Model name'),
      ),
      const Gap(12),
      TextField(
        controller: _key,
        autocorrect: false,
        obscureText: true,
        decoration: InputDecoration(
          labelText: _hasKey ? 'API key (saved)' : 'API key',
        ),
      ),
      const Gap(20),
      BlockButton('Save', onPressed: _model.text.trim().isEmpty ? null : _save),
      if (_hasKey)
        PlusAction(
          'Remove saved key',
          icon: LucideIcons.x,
          onPressed: () async {
            await context.app.secrets.write(Secret.ai, null);
            if (mounted) setState(() => _hasKey = false);
          },
        ),
    ],
  );
}
