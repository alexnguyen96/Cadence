import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';

sealed class TodoistException implements Exception {
  const TodoistException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The device is offline or Todoist did not answer.
class TodoistUnreachable extends TodoistException {
  const TodoistUnreachable() : super('Todoist can’t be reached right now');
}

class TodoistUnauthorized extends TodoistException {
  const TodoistUnauthorized()
    : super('Todoist no longer accepts this API token');
}

class TodoistBusy extends TodoistException {
  const TodoistBusy(this.retryAfter) : super('Todoist asked us to slow down');
  final Duration retryAfter;
}

class TodoistFailure extends TodoistException {
  const TodoistFailure(super.message, {this.tag, this.status});
  final String? tag;
  final int? status;
}

/// Thin client for Todoist's unified API v1. The token is only ever sent to
/// api.todoist.com.
class TodoistApi {
  TodoistApi(this._token, {http.Client? client})
    : _client = client ?? http.Client();

  static const _base = 'https://api.todoist.com/api/v1/';
  static const resourceTypes = [
    'items',
    'projects',
    'sections',
    'labels',
    'filters',
    'notes',
    'project_notes',
    'reminders',
    'reminders_location',
    'user',
    'user_plan_limits',
    'stats',
    'collaborators',
    'user_item_orders',
  ];

  final String _token;
  final http.Client _client;

  Map<String, String> get _auth => {'Authorization': 'Bearer $_token'};

  Future<Json> sync({
    required String syncToken,
    List<Json> commands = const [],
  }) async {
    final response = await _send(
      () => _client.post(
        Uri.parse('${_base}sync'),
        headers: _auth,
        body: {
          'sync_token': syncToken,
          'resource_types': jsonEncode(resourceTypes),
          if (commands.isNotEmpty) 'commands': jsonEncode(commands),
        },
      ),
      const Duration(seconds: 40),
    );
    return _decode(response);
  }

  Future<Json> get(String path, [Map<String, String> query = const {}]) async =>
      _decode(
        await _send(
          () => _client.get(
            Uri.parse(_base + path)
                .replace(queryParameters: query.isEmpty ? null : query),
            headers: _auth,
          ),
        ),
      );

  Future<String> getText(String path, Map<String, String> query) async {
    final response = await _send(
      () => _client.get(
        Uri.parse(_base + path).replace(queryParameters: query),
        headers: _auth,
      ),
    );
    _check(response);
    return utf8.decode(response.bodyBytes);
  }

  Future<Json> post(String path, Json body) async => _decode(
    await _send(
      () => _client.post(
        Uri.parse(_base + path),
        headers: {..._auth, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
    ),
  );

  /// Sends a file and returns the attachment object to put on a comment.
  Future<Json> upload(
    String path,
    List<int> bytes,
    String fileName, {
    Map<String, String> fields = const {},
  }) async => _decode(
    await _send(() async {
      final request = http.MultipartRequest('POST', Uri.parse(_base + path))
        ..headers.addAll(_auth)
        ..fields.addAll(fields)
        ..files.add(
          http.MultipartFile.fromBytes('file', bytes, filename: fileName),
        );
      return http.Response.fromStream(await _client.send(request));
    }, const Duration(minutes: 3)),
  );

  /// Follows `next_cursor` up to [max] results.
  Future<List<Json>> pages(
    String path,
    Map<String, String> query, {
    int max = 1000,
  }) async {
    final out = <Json>[];
    String? cursor;
    do {
      final page = await get(path, {...query, 'cursor': ?cursor});
      final results = (page['results'] ?? page['items']) as List? ?? const [];
      out.addAll(results.map((r) => (r as Map).cast<String, dynamic>()));
      cursor = page['next_cursor'] as String?;
    } while (cursor != null && out.length < max);
    return out;
  }

  Future<http.Response> _send(
    Future<http.Response> Function() request, [
    Duration timeout = const Duration(seconds: 20),
  ]) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      throw const TodoistUnreachable();
    } on http.ClientException {
      throw const TodoistUnreachable();
    }
  }

  static void _check(http.Response r) {
    if (r.statusCode < 300) return;
    if (r.statusCode == 401) throw const TodoistUnauthorized();
    Json body = const {};
    try {
      body = (jsonDecode(utf8.decode(r.bodyBytes)) as Map).cast();
    } catch (_) {}
    if (r.statusCode == 429 || r.statusCode >= 500) {
      final hint = (body['error_extra'] as Map?)?['retry_after'];
      throw TodoistBusy(Duration(seconds: hint is num ? hint.toInt() : 30));
    }
    throw TodoistFailure(
      (body['error_extra'] as Map?)?['explanation'] as String? ??
          body['error'] as String? ??
          'Todoist answered with ${r.statusCode}',
      tag: body['error_tag'] as String?,
      status: r.statusCode,
    );
  }

  static Json _decode(http.Response r) {
    _check(r);
    if (r.bodyBytes.isEmpty) return {};
    final decoded = jsonDecode(utf8.decode(r.bodyBytes));
    return decoded is Map
        ? decoded.cast<String, dynamic>()
        : {'results': decoded};
  }

  void close() => _client.close();
}
