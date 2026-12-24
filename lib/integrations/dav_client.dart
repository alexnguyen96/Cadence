import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../data/store.dart' show newUuid;
import 'integration_exception.dart';
import 'steady.dart';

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

/// What a server says about one address. [status] is that of the address
/// itself: 404 for one that is gone.
typedef DavItem = ({Uri uri, int status, Map<String, XmlElement> props});

/// A calendar or task list on the server.
typedef DavList = ({
  Uri uri,
  String name,
  bool writable,

  /// Changes whenever something in the list does.
  String? tag,

  /// As Apple writes it, `#RRGGBBAA`.
  String? color,
  int order,
});

/// A file in such a list.
typedef DavFile = ({Uri uri, String etag, String data});

/// The files that changed since a token was handed out, with their versions.
typedef DavChanges = ({
  Map<Uri, String> changed,
  Set<Uri> gone,

  /// Null when the server cannot tell changes apart. Then [changed] has every
  /// file, and what it does not have is gone.
  String? token,
});

/// The connection to a server that speaks CalDAV (RFC 4791).
class DavClient {
  DavClient(
    this.account, {
    http.Client? client,
    this.refused =
        'The server does not accept this name and password. Many services '
        'need an app password instead of your normal one.',
  }) : _client = client ?? http.Client(),
       _root = CalDavAccount.address(account.url);

  final CalDavAccount account;

  /// What to say when the sign-in fails.
  final String refused;
  final http.Client _client;
  final Uri _root;
  Uri? _home;

  /// How the server knows the user, for telling whose events these are.
  final addresses = <String>{};

  static const _dav = 'DAV:';
  static const _cal = 'urn:ietf:params:xml:ns:caldav';
  static const names =
      'xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" '
      'xmlns:s="http://calendarserver.org/ns/" '
      'xmlns:a="http://apple.com/ns/ical/"';

  void close() => _client.close();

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

  Future<http.Response> send(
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
        throw IntegrationException(refused);
      }
      return response;
    }
    throw const IntegrationException('The server keeps redirecting');
  }

  /// Throws the refusal in [r], in the server's words if it has any.
  Never fail(http.Response r) {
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

  static Iterable<DavItem> _items(XmlDocument doc, Uri base) sync* {
    for (final response in doc.findAllElements(
      'response',
      namespaceUri: _dav,
    )) {
      yield (
        uri: base.resolve(
          response.getElement('href', namespaceUri: _dav)!.innerText.trim(),
        ),
        status: _status(response) ?? 200,
        props: {
          for (final stat in response.findElements(
            'propstat',
            namespaceUri: _dav,
          ))
            if (_status(stat) case null || 200)
              for (final prop
                  in stat
                          .getElement('prop', namespaceUri: _dav)
                          ?.childElements ??
                      const <XmlElement>[])
                prop.name.local: prop,
        },
      );
    }
  }

  static int? _status(XmlElement e) => int.tryParse(
    RegExp(r' (\d{3})\b').firstMatch(
          e.getElement('status', namespaceUri: _dav)?.innerText ?? '',
        )?[1] ??
        '',
  );

  Future<XmlDocument> _ask(
    String method,
    Uri uri,
    String body,
    String depth,
  ) async {
    final r = await send(
      method,
      uri,
      body: '<?xml version="1.0" encoding="utf-8"?>$body',
      headers: {'Depth': depth},
    );
    if (r.statusCode != 207) fail(r);
    try {
      return XmlDocument.parse(utf8.decode(r.bodyBytes));
    } on XmlException {
      throw const IntegrationException('This is not a CalDAV server');
    }
  }

  /// The properties of every address in a multistatus answer.
  Future<List<DavItem>> query(
    String method,
    Uri uri,
    String body, {
    String depth = '0',
  }) async => _items(await _ask(method, uri, body, depth), uri).toList();

  // ------------------------------------------------------------- discovery

  static Iterable<String> _hrefs(XmlElement? e) =>
      e
          ?.findElements('href', namespaceUri: _dav)
          .map((e) => e.innerText.trim()) ??
      const [];

  /// Finds the folder that holds the user's lists.
  Future<Uri> home() async {
    if (_home != null) return _home!;
    const ask =
        '<d:propfind $names><d:prop><d:current-user-principal/>'
        '<c:calendar-home-set/><c:calendar-user-address-set/>'
        '<d:resourcetype/></d:prop></d:propfind>';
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
          final found = await query('PROPFIND', uri, ask);
          if (found.isEmpty) break;
          final props = found.first.props;
          addresses.addAll(
            _hrefs(props['calendar-user-address-set'])
                .map((a) => a.toLowerCase()),
          );
          final home = _hrefs(props['calendar-home-set']).firstOrNull;
          if (home != null) return _home = found.first.uri.resolve(home);
          if (_isList(props)) return _home = found.first.uri;
          final principal = _hrefs(props['current-user-principal']).firstOrNull;
          if (principal == null || uri.resolve(principal) == uri) break;
          uri = uri.resolve(principal);
        }
      } on IntegrationException catch (e) {
        // The first answer is about the address the user typed.
        problem ??= e;
        if (e.message == refused) rethrow;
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

  /// The user's lists that hold [kind], which is `VTODO` or `VEVENT`.
  Future<List<DavList>> lists(String kind) async {
    const ask =
        '<d:propfind $names><d:prop><d:displayname/><d:resourcetype/>'
        '<c:supported-calendar-component-set/><a:calendar-color/>'
        '<a:calendar-order/><d:current-user-privilege-set/><s:getctag/>'
        '</d:prop></d:propfind>';
    final out = <DavList>[];
    for (final r in await query('PROPFIND', await home(), ask, depth: '1')) {
      if (!_isList(r.props)) continue;
      // Without the property a list takes everything.
      final kinds = r.props['supported-calendar-component-set'];
      if (kinds != null &&
          !kinds.childElements.any((c) => c.getAttribute('name') == kind)) {
        continue;
      }
      final rights = r.props['current-user-privilege-set'];
      final name = r.props['displayname']?.innerText.trim() ?? '';
      out.add((
        uri: r.uri,
        name: name.isNotEmpty
            ? name
            : r.uri.pathSegments.where((s) => s.isNotEmpty).last,
        writable:
            rights == null ||
            rights.descendantElements.any(
              (e) => const {
                'write',
                'write-content',
                'all',
              }.contains(e.name.local),
            ),
        tag: r.props['getctag']?.innerText,
        color: r.props['calendar-color']?.innerText.trim(),
        order: int.tryParse(r.props['calendar-order']?.innerText ?? '') ?? 0,
      ));
    }
    return out;
  }

  static String xml(String text) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(text);

  /// Null when the server does not let the app make lists.
  Future<Uri?> createList(String name, String kind) async {
    final folder = await home();
    final uri = folder.replace(
      path:
          '${folder.path.replaceFirst(RegExp(r'/+$'), '')}/cadence-${newUuid()}/',
    );
    final r = await send(
      'MKCALENDAR',
      uri,
      body:
          '<?xml version="1.0" encoding="utf-8"?><c:mkcalendar $names>'
          '<d:set><d:prop><d:displayname>${xml(name)}</d:displayname>'
          '<c:supported-calendar-component-set><c:comp name="$kind"/>'
          '</c:supported-calendar-component-set></d:prop></d:set>'
          '</c:mkcalendar>',
    );
    return r.statusCode == 201 ? uri : null;
  }

  // ----------------------------------------------------------------- files

  /// Every file with a [kind] in it, by address, with its version.
  Future<Map<Uri, String>> versions(Uri list, String kind) async => {
    for (final r in await query(
      'REPORT',
      list,
      '<c:calendar-query $names><d:prop><d:getetag/></d:prop><c:filter>'
          '<c:comp-filter name="VCALENDAR"><c:comp-filter name="$kind"/>'
          '</c:comp-filter></c:filter></c:calendar-query>',
      depth: '1',
    ))
      if (r.props['getetag'] case final etag?) r.uri: etag.innerText,
  };

  /// What changed since [token] (RFC 6578), or everything without one. Throws
  /// [RequestRefused] when the server does not know the token any more.
  Future<DavChanges> changes(Uri list, String kind, String? token) async {
    final changed = <Uri, String>{};
    final gone = <Uri>{};
    var from = token;
    // A long answer comes in parts, each with a token for the next one.
    for (var part = 0; part < 200; part++) {
      final XmlDocument doc;
      try {
        doc = await _ask(
          'REPORT',
          list,
          '<d:sync-collection $names><d:sync-token>${xml(from ?? '')}'
              '</d:sync-token><d:sync-level>1</d:sync-level><d:prop>'
              '<d:getetag/></d:prop></d:sync-collection>',
          '0',
        );
      } on RequestRefused {
        if (from != null) rethrow;
        return (
          changed: await versions(list, kind),
          gone: const <Uri>{},
          token: null,
        );
      }
      var isCut = false;
      for (final item in _items(doc, list)) {
        if (item.uri.path == list.path) {
          isCut |= item.status == 507;
        } else if (item.status == 404 || item.status == 410) {
          changed.remove(item.uri);
          gone.add(item.uri);
        } else if (item.props['getetag'] case final etag?) {
          gone.remove(item.uri);
          changed[item.uri] = etag.innerText;
        }
      }
      final next = doc.rootElement
          .getElement('sync-token', namespaceUri: _dav)
          ?.innerText
          .trim();
      if (!isCut || next == null || next == from) {
        return (changed: changed, gone: gone, token: next ?? from);
      }
      from = next;
    }
    throw const IntegrationException('The server never finishes its list');
  }

  /// Reads files of a list. Those that are gone meanwhile are left out.
  Future<List<DavFile>> files(Uri list, Iterable<Uri> wanted) async {
    final all = wanted.toList();
    final out = <DavFile>[];
    for (var i = 0; i < all.length; i += 50) {
      for (final r in await query(
        'REPORT',
        list,
        '<c:calendar-multiget $names><d:prop><d:getetag/><c:calendar-data/>'
            '</d:prop>${all.skip(i).take(50).map((u) => '<d:href>${xml(u.path)}</d:href>').join()}'
            '</c:calendar-multiget>',
        depth: '1',
      )) {
        final data = r.props['calendar-data']?.innerText;
        if (data == null) continue;
        out.add((
          uri: r.uri,
          etag: r.props['getetag']?.innerText ?? '',
          data: data,
        ));
      }
    }
    return out;
  }

  /// Null when there is no such file.
  Future<DavFile?> read(Uri uri) async {
    final r = await send('GET', uri);
    if (r.statusCode == 404 || r.statusCode == 410) return null;
    if (r.statusCode != 200) fail(r);
    return (
      uri: uri,
      etag: r.headers['etag'] ?? '',
      data: utf8.decode(r.bodyBytes),
    );
  }

  /// Writes a file and returns its version. Null when a [condition] did not
  /// hold, because someone else was faster.
  Future<String?> write(
    Uri uri,
    String data, [
    Map<String, String> condition = const {},
  ]) async {
    final r = await send(
      'PUT',
      uri,
      body: data,
      headers: {'Content-Type': 'text/calendar; charset=utf-8', ...condition},
    );
    if (r.statusCode == 412) return null;
    if (r.statusCode >= 300) fail(r);
    // Without an ETag the server changed something; it is read again later.
    return r.headers['etag'] ?? '';
  }

  /// A file that is gone already counts as deleted.
  Future<void> delete(Uri uri) async {
    final r = await send('DELETE', uri);
    if (r.statusCode >= 300 && r.statusCode != 404 && r.statusCode != 410) {
      fail(r);
    }
  }
}
