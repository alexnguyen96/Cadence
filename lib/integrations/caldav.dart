import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/ical.dart';
import '../core/models.dart';
import '../data/store.dart' show newUuid;
import 'dav_client.dart';
import 'integration_exception.dart';
import 'task_bridge.dart';

export 'dav_client.dart' show CalDavAccount;

/// A calendar server: Nextcloud, Tasks.org, Fastmail, mailbox.org, Radicale
/// and everything else that speaks RFC 4791.
class CalDav implements TaskBackend {
  CalDav(CalDavAccount account, {http.Client? client})
    : _dav = DavClient(account, client: client);

  final DavClient _dav;
  final _cursors = <String, String?>{};

  @override
  String get id => 'caldav';
  @override
  bool get hasTime => true;
  @override
  bool get hasRepeat => true;
  @override
  bool get hasPriority => true;
  @override
  bool get hasLabels => true;
  @override
  bool get takesAll => true;

  void close() => _dav.close();

  @override
  Future<List<RemoteList>> lists() async => [
    for (final l in await _dav.lists('VTODO'))
      () {
        _cursors['${l.uri}'] = l.tag;
        return RemoteList('${l.uri}', l.name, writable: l.writable);
      }(),
  ];

  @override
  Future<RemoteList?> createList(String name) async {
    final uri = await _dav.createList(name, 'VTODO');
    return uri == null ? null : RemoteList('$uri', name);
  }

  @override
  Future<void> renameList(String list, String name) => _dav.query(
    'PROPPATCH',
    Uri.parse(list),
    '<d:propertyupdate ${DavClient.names}><d:set><d:prop><d:displayname>'
        '${DavClient.xml(name)}</d:displayname></d:prop></d:set>'
        '</d:propertyupdate>',
  );

  // ----------------------------------------------------------------- tasks

  @override
  Future<RemoteChanges> changes(
    String list,
    Map<String, String> known,
    String? cursor,
  ) async {
    final tag = _cursors[list];
    if (tag != null && tag == cursor) {
      return (
        changed: <RemoteTask>[],
        present: known.keys.toSet(),
        cursor: tag,
      );
    }
    final uri = Uri.parse(list);
    final versions = await _dav.versions(uri, 'VTODO');
    final files = await _dav.files(uri, [
      for (final e in versions.entries)
        if (known['${e.key}'] != e.value) e.key,
    ]);
    return (
      changed: [for (final f in files) ?_task('${f.uri}', f.etag, f.data)],
      present: {for (final uri in versions.keys) '$uri'},
      cursor: tag,
    );
  }

  @override
  Future<RemoteTask?> read(String list, String id) async {
    final file = await _dav.read(Uri.parse(id));
    return file == null ? null : _task(id, file.etag, file.data);
  }

  static RemoteTask? _task(String id, String etag, String data) {
    final ICal file;
    try {
      file = ICal.parse(data);
    } on FormatException {
      return null;
    }
    final todo = file.todo;
    final uid = todo?['UID']?.value;
    if (todo == null || uid == null) return null;
    return RemoteTask(
      id: id,
      uid: uid,
      version: etag,
      taskId: todo['X-CADENCE-ID']?.value,
      fields: _fields(todo),
      handle: file,
    );
  }

  static TaskFields _fields(ICal todo) {
    final due = icalTime(todo['DUE']);
    final wording = todo['X-CADENCE-REPEAT']?.text;
    final rule = todo['RRULE']?.value;
    final level = int.tryParse(todo['PRIORITY']?.value.trim() ?? '') ?? 0;
    String? parent;
    for (final p in todo.props) {
      final type = p.param('RELTYPE')?.toUpperCase() ?? 'PARENT';
      if (p.name == 'RELATED-TO' && type == 'PARENT') parent = p.value;
    }
    return TaskFields(
      title: todo['SUMMARY']?.text ?? '',
      notes: todo['DESCRIPTION']?.text ?? '',
      due: due?.at,
      timed: due?.timed ?? false,
      minutes: int.tryParse(todo['X-CADENCE-MINUTES']?.value ?? ''),
      repeat: rule == null || due == null
          ? null
          : '${wording == 'after' ? '!' : ''}${RepeatRule.normal(rule)}',
      priority: switch (level) {
        0 => 4,
        < 5 => 1,
        5 => 2,
        _ => 3,
      },
      labels: [
        for (final p in todo.props)
          if (p.name == 'CATEGORIES')
            for (final part in p.value.split(RegExp(r'(?<!\\),')))
              if (part.trim().isNotEmpty)
                ICalProp('CATEGORIES', part.trim()).text,
      ],
      done:
          todo['STATUS']?.value.toUpperCase() == 'COMPLETED' ||
          (todo['STATUS'] == null && todo['COMPLETED'] != null),
      parent: parent,
    );
  }

  static final _all = {
    'title',
    'notes',
    'due',
    'minutes',
    'repeat',
    'priority',
    'labels',
    'done',
    'parent',
  };

  /// Writes only the named fields, so nothing else in the task changes.
  static void _write(ICal todo, TaskFields f, Set<String> changed) {
    final now = icalUtc(DateTime.now());
    String? text(String value) => value.isEmpty ? null : ICalProp.escape(value);
    if (changed.contains('title')) todo.set('SUMMARY', text(f.title));
    if (changed.contains('notes')) {
      // A formatted copy from another app would now be out of date.
      todo
        ..set('DESCRIPTION', text(f.notes))
        ..set('X-ALT-DESC', null);
    }
    if (changed.contains('priority')) {
      todo.set('PRIORITY', switch (f.priority) {
        1 => '1',
        2 => '5',
        3 => '9',
        _ => null,
      });
    }
    if (changed.contains('labels')) {
      todo.set(
        'CATEGORIES',
        f.labels.isEmpty ? null : f.labels.map(ICalProp.escape).join(','),
      );
    }
    if (changed.contains('minutes')) {
      todo.set('X-CADENCE-MINUTES', f.minutes?.toString());
    }
    if (changed.contains('due') || changed.contains('repeat')) {
      final due = f.due;
      final value = due == null
          ? null
          : f.timed
          ? icalFloating(due)
          : icalDate(due);
      final params = f.timed ? '' : 'VALUE=DATE';
      final odd = f.repeat?.startsWith('?') ?? false;
      todo
        ..set('DUE', value, params)
        // DURATION and DUE exclude each other.
        ..set('DURATION', null);
      if (!odd) {
        final after = f.repeat?.startsWith('!') ?? false;
        todo
          ..set('RRULE', after ? f.repeat!.substring(1) : f.repeat)
          ..set('X-CADENCE-REPEAT', after ? 'after' : null);
      }
      final start = icalTime(todo['DTSTART']);
      if (value != null && todo['RRULE'] != null) {
        // A repeat rule is counted from the start date.
        todo.set('DTSTART', value, params);
      } else if (start != null &&
          (due == null || start.timed != f.timed || start.at.isAfter(due))) {
        todo.set('DTSTART', null);
      }
    }
    if (changed.contains('done')) {
      todo
        ..set('STATUS', f.done ? 'COMPLETED' : 'NEEDS-ACTION')
        ..set('COMPLETED', f.done ? now : null)
        ..set('PERCENT-COMPLETE', f.done ? '100' : null);
    }
    if (changed.contains('parent')) {
      todo.props.removeWhere(
        (p) =>
            p.name == 'RELATED-TO' &&
            (p.param('RELTYPE')?.toUpperCase() ?? 'PARENT') == 'PARENT',
      );
      if (f.parent != null) {
        todo.props.add(ICalProp('RELATED-TO', f.parent!, 'RELTYPE=PARENT'));
      }
    }
    todo
      ..set('DTSTAMP', now)
      ..set('LAST-MODIFIED', now);
  }

  Future<RemoteTask> _put(
    Uri uri,
    ICal file,
    Map<String, String> condition,
  ) async {
    final version = await _dav.write(uri, '$file', condition);
    if (version == null) throw const RemoteConflict();
    return _task('$uri', version, '$file')!;
  }

  @override
  Future<RemoteTask> create(String list, TaskFields fields, String taskId) {
    final uid = newUuid();
    final todo = ICal('VTODO')
      ..set('UID', uid)
      ..set('CREATED', icalUtc(DateTime.now()))
      ..set('X-CADENCE-ID', taskId);
    _write(todo, fields, _all);
    final file = ICal('VCALENDAR')
      ..set('VERSION', '2.0')
      ..set('PRODID', '-//Cadence//Cadence//EN')
      ..children.add(todo);
    return _put(Uri.parse(list).resolve('$uid.ics'), file, {
      'If-None-Match': '*',
    });
  }

  @override
  Future<RemoteTask> update(
    String list,
    RemoteTask task,
    TaskFields fields,
    Set<String> changed,
  ) {
    final file = task.handle! as ICal;
    _write(file.todo!, fields, changed);
    return _put(Uri.parse(task.id), file, {
      if (task.version.isNotEmpty) 'If-Match': task.version,
    });
  }

  @override
  Future<RemoteTask> move(String from, String to, RemoteTask task) async {
    final target = Uri.parse(to).resolve(Uri.parse(task.id).pathSegments.last);
    final moved = await _put(target, task.handle! as ICal, const {});
    await delete(from, task.id);
    return moved;
  }

  @override
  Future<void> delete(String list, String id) => _dav.delete(Uri.parse(id));
}

/// Signs in to Nextcloud in the browser. The app never sees the real password
/// and gets one of its own, which the user can revoke in Nextcloud.
class NextcloudLogin {
  NextcloudLogin._(this.page, this._endpoint, this._token, this._client);

  /// Where the user signs in.
  final Uri page;
  final Uri _endpoint;
  final String _token;
  final http.Client _client;

  static Future<NextcloudLogin> start(
    String server, {
    http.Client? client,
  }) async {
    final http_ = client ?? http.Client();
    final base = CalDavAccount.address(server);
    final uri = base.replace(
      path:
          '${base.path.replaceFirst(RegExp(r'/(index\.php.*|remote\.php.*)?$'), '')}'
          '/index.php/login/v2',
    );
    final http.Response r;
    try {
      r = await http_
          .post(uri, headers: {'User-Agent': 'Cadence'})
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const IntegrationException('The server does not answer');
    } on http.ClientException catch (e) {
      throw IntegrationException('No connection to the server: ${e.message}');
    }
    Json? body;
    try {
      body = (jsonDecode(r.body) as Map).cast();
    } catch (_) {}
    final poll = body?['poll'];
    if (r.statusCode != 200 || poll is! Map) {
      throw const IntegrationException(
        'There is no Nextcloud at this address. Enter the one you use in the '
        'browser.',
      );
    }
    final page = Uri.parse('${body!['login']}');
    final endpoint = Uri.parse('${poll['endpoint']}');
    if (endpoint.host != base.host || page.host != base.host) {
      throw IntegrationException(
        'This server calls itself ${endpoint.host}. Enter that address.',
      );
    }
    return NextcloudLogin._(page, endpoint, '${poll['token']}', http_);
  }

  /// Waits until the user has allowed access. Null when [cancelled].
  Future<CalDavAccount?> finish({
    bool Function()? cancelled,
    Duration pause = const Duration(seconds: 2),
    Duration limit = const Duration(minutes: 10),
  }) async {
    for (var waited = Duration.zero; waited < limit; waited += pause) {
      if (cancelled?.call() ?? false) return null;
      await Future<void>.delayed(pause);
      try {
        final r = await _client
            .post(_endpoint, body: {'token': _token})
            .timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) continue;
        final j = jsonDecode(r.body) as Map;
        final server = '${j['server']}'.replaceFirst(RegExp(r'/+$'), '');
        return CalDavAccount(
          url: '$server/remote.php/dav/',
          user: '${j['loginName']}',
          password: '${j['appPassword']}',
          name: 'Nextcloud',
        );
      } on TimeoutException {
        continue;
      } on http.ClientException {
        // The app was in the background while the browser was open.
        continue;
      }
    }
    throw const IntegrationException('The sign-in took too long. Try again.');
  }
}
