import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Stores pages the way Notion returns them.
class FakeNotion {
  final pages = <String, Map<String, dynamic>>{};
  final columns = <String, dynamic>{
    'Name': {'type': 'title'},
  };
  var _next = 0;

  /// Pages edited since the last time the database was read.
  final recent = <String>{};

  late final client = MockClient((request) async {
    final path = request.url.path;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(request.body) as Map).cast<String, dynamic>();
    Object reply;
    if (path.endsWith('/query')) {
      reply = {
        'results': [
          for (final e in pages.entries)
            if (body['filter'] == null || recent.contains(e.key)) e.value,
        ],
        'next_cursor': null,
      };
      recent.clear();
    } else if (path.contains('/data_sources/')) {
      for (final e in ((body['properties'] as Map?) ?? {}).entries) {
        columns['${e.key}'] = {'type': (e.value as Map).keys.first};
      }
      reply = {'properties': columns};
    } else if (path.endsWith('/pages')) {
      final id = 'page${_next++}';
      pages[id] = {'id': id, 'properties': _read(body['properties'] as Map)};
      recent.add(id);
      reply = pages[id]!;
    } else {
      final id = path.split('/').last;
      if (pages[id] == null) {
        return http.Response('{"message":"Could not find page"}', 404);
      }
      if (body['in_trash'] == true) {
        reply = pages.remove(id)!;
        return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
      }
      recent.add(id);
      (pages[id]!['properties'] as Map).addAll(
        _read(body['properties'] as Map),
      );
      reply = pages[id]!;
    }
    return http.Response.bytes(utf8.encode(jsonEncode(reply)), 200);
  });

  static Map<String, dynamic> _read(Map properties) => {
    for (final e in properties.entries)
      '${e.key}': {
        for (final v in (e.value as Map).entries)
          '${v.key}': v.key == 'title' || v.key == 'rich_text'
              ? [
                  for (final t in v.value as List)
                    {'plain_text': ((t as Map)['text'] as Map)['content']},
                ]
              : v.value,
      },
  };

  /// A property, for reading or for editing like a person would.
  Map prop(String page, String name) {
    recent.add(page);
    return (pages[page]!['properties'] as Map)[name] as Map;
  }

  String title(String page) => [
    for (final t in prop(page, 'Name')['title'] as List)
      (t as Map)['plain_text'],
  ].join();

  String named(String text) => pages.keys.firstWhere((p) => title(p) == text);
}
