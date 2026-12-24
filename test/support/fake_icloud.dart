import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xml/xml.dart';

/// The parts of iCloud's CalDAV service that Cadence uses.
class FakeICloud {
  static const user = 'sam@example.com';
  static const password = 'abcd-efgh-ijkl-mnop';
  static const _home = '/123/calendars/';

  /// Name, color and whether it can be written to, by path.
  final calendars = <String, ({String name, String color, bool writable})>{
    '${_home}home/': (name: 'Home', color: '#FF2968FF', writable: true),
  };

  /// Files by path, with the number of the change that wrote them.
  final files = <String, ({String text, int at})>{};
  final _gone = <String, int>{};
  final requests = <http.Request>[];

  /// The oldest change it can still tell about.
  int remembers = 0;
  int _clock = 0;

  /// Runs before the next file is written, like someone who is faster.
  void Function()? onWrite;

  static String path(String file, [String calendar = 'home']) =>
      '$_home$calendar/$file';

  void addCalendar(String id, String name, {bool writable = true}) =>
      calendars['$_home$id/'] = (
        name: name,
        color: '#34AADC',
        writable: writable,
      );

  /// Puts an event in, given as the lines of its VEVENT parts.
  void put(
    String file,
    List<String> parts, {
    String calendar = 'home',
    String zones = '',
  }) => files[path(file, calendar)] = (
    text: [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      if (zones.isNotEmpty) zones,
      for (final part in parts) ...['BEGIN:VEVENT', part, 'END:VEVENT'],
      'END:VCALENDAR',
    ].join('\n').replaceAll('\n', '\r\n'),
    at: ++_clock,
  );

  /// Someone edits a file in place.
  void replace(String path, String from, String to) => files[path] = (
    text: files[path]!.text.replaceFirst(from, to),
    at: ++_clock,
  );

  void remove(String file, [String calendar = 'home']) {
    files.remove(path(file, calendar));
    _gone[path(file, calendar)] = ++_clock;
  }

  String text(String file, [String calendar = 'home']) =>
      files[path(file, calendar)]!.text.replaceAll('\r\n ', '');

  int count(String method) => requests.where((r) => r.method == method).length;

  /// How many files were read.
  int get read => [
    for (final r in requests)
      if (r.method == 'REPORT') ...'<d:href>'.allMatches(r.body),
  ].length;

  static http.Response _xml(String body) => http.Response.bytes(
    utf8.encode(
      '<?xml version="1.0"?><multistatus xmlns="DAV:" '
      'xmlns:c="urn:ietf:params:xml:ns:caldav" '
      'xmlns:s="http://calendarserver.org/ns/" '
      'xmlns:a="http://apple.com/ns/ical/">$body</multistatus>',
    ),
    207,
  );

  static String _found(String href, String props) =>
      '<response><href>$href</href><propstat><prop>$props</prop>'
      '<status>HTTP/1.1 200 OK</status></propstat><propstat><prop><other/>'
      '</prop><status>HTTP/1.1 404 Not Found</status></propstat></response>';

  static String _missing(String href) =>
      '<response><href>$href</href><status>HTTP/1.1 404 Not Found</status>'
      '</response>';

  String _calendar(String path) {
    final c = calendars[path]!;
    return _found(
      path,
      '<displayname>${c.name}</displayname><resourcetype><collection/>'
      '<c:calendar/></resourcetype><c:supported-calendar-component-set>'
      '<c:comp name="VEVENT"/></c:supported-calendar-component-set>'
      '<current-user-privilege-set><privilege><read/></privilege>'
      '${c.writable ? '<privilege><write/></privilege>' : ''}'
      '</current-user-privilege-set>'
      '<a:calendar-color symbolic-color="red">${c.color}</a:calendar-color>',
    );
  }

  http.Response _changes(String list, http.Request request) {
    final token = XmlDocument.parse(request.body)
        .findAllElements('sync-token', namespaceUri: 'DAV:')
        .single
        .innerText;
    final from = token.isEmpty ? 0 : int.parse(token.split(':').last);
    if (token.isNotEmpty && from < remembers) {
      return http.Response('<error><valid-sync-token/></error>', 403);
    }
    // Two at a time, so an answer often comes in parts.
    final all = [
      for (final e in files.entries)
        if (e.key.startsWith(list) && e.value.at > from)
          (e.value.at, _found(e.key, '<getetag>"${e.value.at}"</getetag>')),
      if (token.isNotEmpty)
        for (final e in _gone.entries)
          if (e.key.startsWith(list) &&
              e.value > from &&
              !files.containsKey(e.key))
            (e.value, _missing(e.key)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final part = all.take(2).toList();
    final isCut = part.length < all.length;
    return _xml(
      '${part.map((p) => p.$2).join()}'
      '${isCut ? '<response><href>$list</href><status>HTTP/1.1 507 '
                'Insufficient Storage</status></response>' : ''}'
      '<sync-token>t:${isCut ? part.last.$1 : _clock}</sync-token>',
    );
  }

  late final client = MockClient((request) async {
    requests.add(request);
    final signedIn = base64Encode(utf8.encode('$user:$password'));
    if (request.headers['Authorization'] != 'Basic $signedIn') {
      return http.Response('', 401);
    }
    final path = request.url.path;
    if (request.url.host == 'caldav.icloud.com') {
      return switch (path) {
        '/' => _xml(
          _found(
            '/',
            '<current-user-principal><href>/123/principal/</href>'
                '</current-user-principal>',
          ),
        ),
        '/123/principal/' => _xml(
          _found(
            path,
            '<c:calendar-home-set><href>https://p12-caldav.icloud.com:443'
            '$_home</href></c:calendar-home-set><c:calendar-user-address-set>'
            '<href>mailto:$user</href><href>/123/principal/</href>'
            '</c:calendar-user-address-set>',
          ),
        ),
        _ => http.Response('', 404),
      };
    }
    final file = files[path];
    switch (request.method) {
      case 'PROPFIND' when path == _home:
        return _xml(
          _found(path, '<resourcetype><collection/></resourcetype>') +
              calendars.keys.map(_calendar).join() +
              // Reminders are lists of another kind.
              _found(
                '${_home}tasks/',
                '<displayname>Reminders</displayname><resourcetype>'
                    '<collection/><c:calendar/></resourcetype>'
                    '<c:supported-calendar-component-set>'
                    '<c:comp name="VTODO"/>'
                    '</c:supported-calendar-component-set>',
              ),
        );
      case 'MKCALENDAR':
        final name = XmlDocument.parse(request.body)
            .findAllElements('displayname', namespaceUri: 'DAV:')
            .single
            .innerText;
        calendars[path] = (name: name, color: '#1BADF8FF', writable: true);
        return http.Response('', 201);
      case 'REPORT' when !calendars.containsKey(path):
        return http.Response('', 404);
      case 'REPORT' when request.body.contains('sync-collection'):
        return _changes(path, request);
      case 'REPORT':
        return _xml(
          [
            for (final href in XmlDocument.parse(
              request.body,
            ).findAllElements('href', namespaceUri: 'DAV:'))
              switch (files[Uri.decodeFull(href.innerText)] ??
                  files[href.innerText]) {
                null => _missing(href.innerText),
                final f => _found(
                  href.innerText,
                  '<getetag>"${f.at}"</getetag><c:calendar-data><![CDATA['
                  '${f.text}]]></c:calendar-data>',
                ),
              },
          ].join(),
        );
      case 'GET':
        return file == null
            ? http.Response('', 404)
            : http.Response.bytes(
                utf8.encode(file.text),
                200,
                headers: {'etag': '"${file.at}"'},
              );
      case 'PUT':
        final first = onWrite;
        onWrite = null;
        first?.call();
        final now = files[path];
        final match = request.headers['If-Match'];
        if (match != null && match != '"${now?.at}"' ||
            request.headers['If-None-Match'] == '*' && now != null) {
          return http.Response('', 412);
        }
        files[path] = (text: utf8.decode(request.bodyBytes), at: ++_clock);
        return http.Response('', 204, headers: {'etag': '"$_clock"'});
      case 'DELETE':
        if (files.remove(path) == null) return http.Response('', 404);
        _gone[path] = ++_clock;
        return http.Response('', 204);
    }
    return http.Response('', 405);
  });
}
