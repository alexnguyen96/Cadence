import 'dart:convert';

import 'package:cadence/core/models.dart';
import 'package:cadence/core/order_key.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Reproduces the parts of Todoist's sync endpoint that Cadence relies on,
/// including free-plan behaviour recorded from the real service.
class FakeTodoist {
  FakeTodoist({this.pro = false, this.maxProjects = 5}) {
    put('projects', {
      'id': 'inbox',
      'name': 'Inbox',
      'inbox_project': true,
      'child_order': 0,
    });
  }

  bool pro;
  String userId = '1';
  int maxProjects;
  bool offline = false;

  /// Applies the commands, then loses the answer on the way back.
  bool dropNextResponse = false;
  int? failNextWith;

  final entities = <String, Map<String, Json>>{
    for (final t in [
      'items',
      'projects',
      'sections',
      'labels',
      'filters',
      'notes',
      'project_notes',
      'reminders',
    ])
      t: {},
  };

  /// The place of each task on Today.
  final dayKeys = <String, String>{};
  final _changed = <({int at, String type, String id})>[];
  final _done = <String>{};
  final _temp = <String, String>{};
  final log = <Json>[];
  int _clock = 1;
  int _ids = 1;
  int fullSyncs = 0;

  void put(String type, Json entity) {
    entities[type]![entity['id'] as String] = entity;
    _changed.add((at: ++_clock, type: type, id: entity['id'] as String));
  }

  Json item(String content) =>
      entities['items']!.values.firstWhere((i) => i['content'] == content);

  http.Client get client => MockClient((request) async {
    if (offline) throw http.ClientException('offline');
    if (failNextWith case final int code) {
      failNextWith = null;
      return http.Response('{"error":"busy"}', code);
    }
    final form = Uri.splitQueryString(request.body);
    final status = <String, dynamic>{};
    final mapping = <String, String>{};
    for (final raw in jsonDecode(form['commands'] ?? '[]') as List) {
      final c = (raw as Map).cast<String, dynamic>();
      final uuid = c['uuid'] as String;
      final temp = c['temp_id'] as String?;
      if (_done.contains(uuid)) {
        status[uuid] = 'ok';
        if (temp != null) mapping[temp] = _temp[temp]!;
        continue;
      }
      log.add(c);
      final error = _run(c);
      status[uuid] = error ?? 'ok';
      if (error == null) {
        _done.add(uuid);
        if (temp != null && _temp[temp] != null) mapping[temp] = _temp[temp]!;
      }
    }
    if (dropNextResponse) {
      dropNextResponse = false;
      throw http.ClientException('connection lost');
    }
    final token = form['sync_token']!;
    final full = token == '*';
    if (full) fullSyncs++;
    final since = full ? 0 : int.parse(token);
    final body = <String, dynamic>{
      'full_sync': full,
      'sync_token': '$_clock',
      'sync_status': status,
      'temp_id_mapping': mapping,
      'user': {
        'id': userId,
        'inbox_project_id': 'inbox',
        'is_premium': pro,
        'token': 'secret',
        'daily_goal': 5,
      },
      'user_plan_limits': {
        'current': {
          'deadlines': pro,
          'durations': pro,
          'reminders': pro,
          'reminders_at_due': true,
          'max_projects': pro ? 300 : maxProjects,
          'max_filters': pro ? 150 : 3,
        },
      },
      'user_item_orders': [
        for (final e in dayKeys.entries)
          {'item_id': e.key, 'scope': 'day', 'order_key': e.value},
      ],
      for (final e in entities.entries)
        e.key: [
          for (final v in e.value.values)
            if (full
                ? v['is_deleted'] != true && v['checked'] != true
                : _changed.any(
                    (c) => c.type == e.key && c.id == v['id'] && c.at > since,
                  ))
              v,
        ],
    };
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
  });

  static Json _error(String tag, String text, int code) => {
    'error_tag': tag,
    'error': text,
    'http_code': code,
    'error_extra': <String, dynamic>{},
  };

  Json? _run(Json c) {
    final type = c['type'] as String;
    final args = {
      for (final e in (c['args'] as Map).cast<String, dynamic>().entries)
        e.key: _temp[e.value] ?? e.value,
    };
    final id = args['id'] as String?;
    for (final key in ['project_id', 'section_id', 'parent_id', 'item_id']) {
      final value = args[key] as String?;
      if (value != null &&
          !entities.values.any((map) => map.containsKey(value))) {
        return _error('INVALID_TEMP_ID', 'Invalid temporary id', 400);
      }
    }
    if (args['order_key'] != null && !isOrderKey(args['order_key'] as String)) {
      return _error('INVALID_ARGUMENT_VALUE', 'Invalid argument value', 400);
    }
    String create(String kind, Json values) {
      final real = '$kind${_ids++}';
      _temp[c['temp_id'] as String] = real;
      put(kind, {...values, 'id': real});
      return real;
    }

    switch (type) {
      case 'item_add' || 'item_update':
        if (args['deadline'] != null && !pro) {
          return _error('PREMIUM_ONLY', 'Premium only feature', 403);
        }
        if (!pro) args.remove('duration');
        if (args['content'] == 'reject me') {
          return _error('INVALID_ARGUMENT_VALUE', 'Invalid argument', 400);
        }
        final due = args['due'];
        if (due is Map && due['date'] == null) {
          // The server resolves the text; a fixed answer is enough here.
          args['due'] = {
            'date': '2027-01-15',
            'string': due['string'],
            'lang': 'en',
            'is_recurring': true,
          };
        }
        if (type == 'item_add') {
          create('items', {
            'project_id': 'inbox',
            'labels': <dynamic>[],
            'priority': 1,
            'checked': false,
            'order_key': 'b${_ids.toString().padLeft(2, '0')}',
            ...args,
          });
        } else {
          final current = entities['items']![id];
          if (current == null) {
            return _error('ITEM_NOT_FOUND', 'Not found', 404);
          }
          put('items', {...current, ...args});
        }
      case 'item_close':
        final item = entities['items']![id]!;
        final due = item['due'] as Map?;
        put('items', {
          ...item,
          if (due?['is_recurring'] == true)
            'due': {...due!, 'date': '2027-02-19'}
          else
            'checked': true,
          'completed_at': '2026-12-22T10:00:00Z',
        });
        if (due?['is_recurring'] == true) break;
        // Its sub-tasks are completed with it.
        for (final e in entities['items']!.values.toList()) {
          if (e['parent_id'] == id && e['checked'] != true) {
            _run({
              'type': type,
              'args': {'id': e['id']},
            });
          }
        }
      case 'item_uncomplete':
        put('items', {...entities['items']![id]!, 'checked': false});
      case 'item_delete':
        put('items', {...entities['items']![id]!, 'is_deleted': true});
      case 'item_move':
        final home =
            entities['items']![args['parent_id']] ??
            entities['sections']![args['section_id']];
        put('items', {
          ...entities['items']![id]!,
          'parent_id': args['parent_id'],
          'section_id': args['section_id'],
          'project_id': args['project_id'] ?? home?['project_id'] ?? 'inbox',
        });
      case 'user_item_order_update':
        dayKeys[args['item_id'] as String] = args['order_key'] as String;
      case 'item_update_date_complete':
        put('items', {...entities['items']![id]!, 'due': args['due']});
      case 'project_add':
        final count = entities['projects']!.values
            .where((p) => p['inbox_project'] != true)
            .length;
        if (!pro && count >= maxProjects) {
          return _error(
            'MAX_PROJECTS_LIMIT_REACHED',
            'Maximum number of projects per user limit reached',
            403,
          );
        }
        create('projects', {
          'order_key': 'b${_ids.toString().padLeft(2, '0')}',
          ...args,
        });
      case 'section_add':
        create('sections', args);
      case 'project_update':
        put('projects', {...entities['projects']![id]!, ...args});
      case 'project_move':
        put('projects', {
          ...entities['projects']![id]!,
          'parent_id': args['parent_id'],
        });
      case 'project_delete' || 'project_archive':
        put('projects', {...entities['projects']![id]!, 'is_deleted': true});
        for (final i in entities['items']!.values.toList()) {
          if (i['project_id'] == id) put('items', {...i, 'is_deleted': true});
        }
      case 'section_update':
        put('sections', {...entities['sections']![id]!, ...args});
      case 'note_update':
        put('notes', {...entities['notes']![id]!, ...args});
      case 'label_add':
        create('labels', args);
      case 'filter_add':
        create('filters', args);
      case 'note_add':
        create('notes', args);
      case 'reminder_add':
        if (!pro && args['minute_offset'] != 0) {
          return _error('PREMIUM_ONLY', 'Premium only feature', 403);
        }
        create('reminders', args);
    }
    return null;
  }
}
