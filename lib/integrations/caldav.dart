import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../core/ical.dart';
import '../core/models.dart';
import '../data/store.dart' show newUuid;
import 'integration_exception.dart';
import 'steady.dart';
import 'task_bridge.dart';

/// An address, a user name and an app password.
class CalDavAccount {
  const CalDavAccount({
    required this.url,
    required this.user,
    required this.password,
    this.name = '',
  });

  final String url;
  final String user;
  final String password;

  /// What to call it, such as `Nextcloud`.
  final String name;

  String encode() => jsonEncode({
    'url': url,
    'user': user,
    'password': password,
    'name': name,
  });

  static CalDavAccount decode(String text) {
    final j = jsonDecode(text) as Map;
    return CalDavAccount(
      url: j['url'] as String,
      user: j['user'] as String,
      password: j['password'] as String,
      name: j['name'] as String? ?? '',
    );
  }

  /// Completes a typed address. A password never travels unencrypted, except
  /// to a server in the user's own network.
  static Uri address(String typed) {
    var text = typed.trim();
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) {
      throw const IntegrationException('That is not a web address');
    }
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' && isPrivate(uri.host))) {
      throw const IntegrationException(
        'This address is not encrypted. Use one that starts with https://.',
      );
    }
    return uri.path.isEmpty ? uri.replace(path: '/') : uri;
  }

  static bool isPrivate(String host) {
    if (host == 'localhost' || host == '::1' || host.endsWith('.local')) {
      return true;
    }
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.contains(null)) return false;
    final (a, b) = (parts[0]!, parts[1]!);
    return a == 10 ||
        a == 127 ||
        (a == 172 && b >= 16 && b < 32) ||
        (a == 192 && b == 168) ||
        // Tailscale and other carrier-grade ranges.
        (a == 100 && b >= 64 && b < 128);
  }
}

/// A calendar server: Nextcloud, Tasks.org, Fastmail, mailbox.org, Radicale
/// and everything else that speaks RFC 4791.
class CalDav implements TaskBackend {
  CalDav(this.account, {http.Client? client})
    : _client = client ?? http.Client(),
      _root = CalDavAccount.address(account.url);

  final CalDavAccount account;
  final http.Client _client;
  final Uri _root;
  Uri? _home;
  final _cursors = <String, String?>{};

  static const _dav = 'DAV:';
  static const _cal = 'urn:ietf:params:xml:ns:caldav';
  static const _names =
      'xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" '
      'xmlns:s="http://calendarserver.org/ns/"';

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

  void close() => _client.close();

  // ------------------------------------------------------------------ http

  /// The password only goes to the server itself or a sibling of it, which is
  /// how larger providers split their hosts.
  bool _trusted(Uri uri) {
    String site(String host) {
      final parts = host.split('.');
      return parts.length < 2 || int.tryParse(parts.last) != null
          ? host
          : parts.sublist(parts.length - 2).join('.');
    }

    if (uri.scheme != _root.scheme && uri.scheme != 'https') return false;
    return uri.host == _root.host || site(uri.host) == site(_root.host);
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    var target = uri;
    for (var hop = 0; hop < 6; hop++) {
      if (!_trusted(target)) {
        throw IntegrationException(
          'The server points to another site, ${target.host}. Enter that '
          'address if you trust it.',
        );
      }
      Future<http.Response> ask() {
        final request = http.Request(method, target)
          ..followRedirects = false
          ..headers.addAll({
            'Authorization':
                'Basic ${base64Encode(utf8.encode('${account.user}:${account.password}'))}',
            'User-Agent': 'Cadence',
            if (body != null) 'Content-Type': 'application/xml; charset=utf-8',
            ...headers,
          });
        if (body != null) request.bodyBytes = utf8.encode(body);
        return answerTo(_client, request);
      }

      final http.Response response;
      try {
        response = const {'GET', 'PROPFIND', 'REPORT'}.contains(method)
            ? await steady(ask)
            : await ask();
      } on TimeoutException {
        throw const IntegrationException('The server does not answer');
      } on http.ClientException catch (e) {
        throw IntegrationException('No connection to the server: ${e.message}');
      }
      final next = response.headers['location'];
      if (response.statusCode >= 300 && response.statusCode < 400) {
        if (next == null) break;
        target = target.resolve(next);
        continue;
      }
      if (response.statusCode == 401) {
        throw const IntegrationException(
          'The server does not accept this name and password. Many services '
          'need an app password instead of your normal one.',
        );
      }
      return response;
    }
    throw const IntegrationException('The server keeps redirecting');
  }

  Never _fail(http.Response r) {
    String? message;
    try {
      message = XmlDocument.parse(utf8.decode(r.bodyBytes))
          .findAllElements('message', namespaceUri: 'http://sabredav.org/ns')
          .firstOrNull
          ?.innerText;
    } catch (_) {}
    final text =
        'The server refused a request (${r.statusCode}'
        '${message == null ? '' : ': $message'})';
    throw r.statusCode >= 500
        ? IntegrationException(text)
        : RequestRefused(text, r.statusCode);
  }

  /// The properties of every resource in a multistatus answer.
  Future<List<({Uri uri, Map<String, XmlElement> props})>> _query(
    String method,
    Uri uri,
    String body, {
    String depth = '0',
  }) async {
    final r = await _send(
      method,
      uri,
      body: '<?xml version="1.0" encoding="utf-8"?>$body',
      headers: {'Depth': depth},
    );
    if (r.statusCode != 207) _fail(r);
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(utf8.decode(r.bodyBytes));
    } on XmlException {
      throw const IntegrationException('This is not a CalDAV server');
    }
    return [
      for (final response in doc.findAllElements(
        'response',
        namespaceUri: _dav,
      ))
        (
          uri: uri.resolve(
            response.getElement('href', namespaceUri: _dav)!.innerText.trim(),
          ),
          props: {
            for (final stat in response.findElements(
              'propstat',
              namespaceUri: _dav,
            ))
              if (stat
                      .getElement('status', namespaceUri: _dav)
                      ?.innerText
                      .contains(' 200') ??
                  true)
                for (final prop
                    in stat
                            .getElement('prop', namespaceUri: _dav)
                            ?.childElements ??
                        const <XmlElement>[])
                  prop.name.local: prop,
          },
        ),
    ];
  }

  // ------------------------------------------------------------- discovery

  static String? _href(XmlElement? e) =>
      e?.findElements('href', namespaceUri: _dav).firstOrNull?.innerText.trim();

  /// Finds the folder that holds the user's lists.
  Future<Uri> _findHome() async {
    if (_home != null) return _home!;
    const ask =
        '<d:propfind $_names><d:prop><d:current-user-principal/>'
        '<c:calendar-home-set/><d:resourcetype/></d:prop></d:propfind>';
    final starts = {
      _root,
      _root.resolve('/.well-known/caldav'),
      // Nextcloud behind a proxy that does not forward the address above.
      _root.replace(
        path: '${_root.path.replaceFirst(RegExp(r'/+$'), '')}/remote.php/dav/',
      ),
    };
    IntegrationException? problem;
    for (final start in starts) {
      try {
        var uri = start;
        for (var i = 0; i < 3; i++) {
          final found = await _query('PROPFIND', uri, ask);
          if (found.isEmpty) break;
          final props = found.first.props;
          final home = _href(props['calendar-home-set']);
          if (home != null) return _home = found.first.uri.resolve(home);
          if (_isList(props)) return _home = found.first.uri;
          final principal = _href(props['current-user-principal']);
          if (principal == null || uri.resolve(principal) == uri) break;
          uri = uri.resolve(principal);
        }
      } on IntegrationException catch (e) {
        // The first answer is about the address the user typed.
        problem ??= e;
        if (e.message.contains('password')) rethrow;
      }
    }
    throw problem ??
        const IntegrationException('No calendars found at this address');
  }

  static bool _isList(Map<String, XmlElement> props) =>
      props['resourcetype']
          ?.findElements('calendar', namespaceUri: _cal)
          .isNotEmpty ??
      false;

  @override
  Future<List<RemoteList>> lists() async {
    const ask =
        '<d:propfind $_names><d:prop><d:displayname/><d:resourcetype/>'
        '<c:supported-calendar-component-set/>'
        '<d:current-user-privilege-set/><s:getctag/></d:prop></d:propfind>';
    final out = <RemoteList>[];
    for (final r in await _query(
      'PROPFIND',
      await _findHome(),
      ask,
      depth: '1',
    )) {
      if (!_isList(r.props)) continue;
      // Without the property a list takes everything.
      final kinds = r.props['supported-calendar-component-set'];
      if (kinds != null &&
          !kinds.childElements.any((c) => c.getAttribute('name') == 'VTODO')) {
        continue;
      }
      final rights = r.props['current-user-privilege-set'];
      final writable =
          rights == null ||
          rights.descendantElements.any(
            (e) =>
                const {'write', 'write-content', 'all'}.contains(e.name.local),
          );
      final name = r.props['displayname']?.innerText.trim() ?? '';
      _cursors['${r.uri}'] = r.props['getctag']?.innerText;
      out.add(
        RemoteList(
          '${r.uri}',
          name.isNotEmpty
              ? name
              : r.uri.pathSegments.where((s) => s.isNotEmpty).last,
          writable: writable,
        ),
      );
    }
    return out;
  }

  static String _xml(String text) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(text);

  @override
  Future<RemoteList?> createList(String name) async {
    final home = await _findHome();
    final uri = home.replace(
      path:
          '${home.path.replaceFirst(RegExp(r'/+$'), '')}/cadence-${newUuid()}/',
    );
    final r = await _send(
      'MKCALENDAR',
      uri,
      body:
          '<?xml version="1.0" encoding="utf-8"?><c:mkcalendar $_names>'
          '<d:set><d:prop><d:displayname>${_xml(name)}</d:displayname>'
          '<c:supported-calendar-component-set><c:comp name="VTODO"/>'
          '</c:supported-calendar-component-set></d:prop></d:set>'
          '</c:mkcalendar>',
    );
    return r.statusCode == 201 ? RemoteList('$uri', name) : null;
  }

  @override
  Future<void> renameList(String list, String name) => _query(
    'PROPPATCH',
    Uri.parse(list),
    '<d:propertyupdate $_names><d:set><d:prop><d:displayname>${_xml(name)}'
        '</d:displayname></d:prop></d:set></d:propertyupdate>',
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
    final found = await _query(
      'REPORT',
      uri,
      '<c:calendar-query $_names><d:prop><d:getetag/></d:prop><c:filter>'
          '<c:comp-filter name="VCALENDAR"><c:comp-filter name="VTODO"/>'
          '</c:comp-filter></c:filter></c:calendar-query>',
      depth: '1',
    );
    final present = <String>{};
    final wanted = <Uri>[];
    for (final r in found) {
      final etag = r.props['getetag']?.innerText;
      if (etag == null) continue;
      present.add('${r.uri}');
      if (known['${r.uri}'] != etag) wanted.add(r.uri);
    }
    final changed = <RemoteTask>[];
    for (var i = 0; i < wanted.length; i += 50) {
      final part = wanted.skip(i).take(50);
      for (final r in await _query(
        'REPORT',
        uri,
        '<c:calendar-multiget $_names><d:prop><d:getetag/><c:calendar-data/>'
            '</d:prop>${part.map((u) => '<d:href>${_xml(u.path)}</d:href>').join()}'
            '</c:calendar-multiget>',
        depth: '1',
      )) {
        final data = r.props['calendar-data']?.innerText;
        if (data == null) continue;
        final task = _task('${r.uri}', r.props['getetag']?.innerText, data);
        if (task != null) changed.add(task);
      }
    }
    return (changed: changed, present: present, cursor: tag);
  }

  @override
  Future<RemoteTask?> read(String list, String id) async {
    final r = await _send('GET', Uri.parse(id));
    if (r.statusCode == 404 || r.statusCode == 410) return null;
    if (r.statusCode != 200) _fail(r);
    return _task(id, r.headers['etag'], utf8.decode(r.bodyBytes));
  }

  static RemoteTask? _task(String id, String? etag, String data) {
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
      version: etag ?? '',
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
    final r = await _send(
      'PUT',
      uri,
      body: '$file',
      headers: {'Content-Type': 'text/calendar; charset=utf-8', ...condition},
    );
    if (r.statusCode == 412) throw const RemoteConflict();
    if (r.statusCode >= 300) _fail(r);
    // Without an ETag the server changed something; it is read again later.
    return _task('$uri', r.headers['etag'], '$file')!;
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
  Future<void> delete(String list, String id) async {
    final r = await _send('DELETE', Uri.parse(id));
    if (r.statusCode >= 300 && r.statusCode != 404 && r.statusCode != 410) {
      _fail(r);
    }
  }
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
