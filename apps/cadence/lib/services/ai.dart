import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/models.dart';

class AiSuggestion {
  const AiSuggestion(this.quickAdd, this.description, this.subtasks);
  final String quickAdd;
  final String description;
  final List<String> subtasks;
}

/// Turns free text into tasks, and tasks into steps, through any
/// OpenAI-compatible chat endpoint the user configures.
class AiPlanner {
  AiPlanner({
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String model;
  final String apiKey;
  final http.Client _client;

  static const _format =
      'Return only JSON: {"tasks":[{"quickAdd":"task",'
      '"description":"optional note","subtasks":["step"]}]}.';

  static const _planPrompt =
      '''
You turn a note or a spoken transcript into separate to-do items.
$_format

Rules:
- Split into actionable tasks. If there is one task, return one item.
- Use subtasks only when the note describes steps under a parent task.
- Correct obvious typos only. Never invent tasks, projects, labels or times.
- Keep the language of the note.
- Put extra context in description and omit it when there is none.
- Preserve explicit #project, @label, p1 to p4, and focus estimates like 3p.
- Add a priority only when the note expresses urgency or importance.
- Resolve dates against the supplied local time and append them to quickAdd as
  YYYY-MM-DD and HH:mm. Append a stated length as "for 45min". Omit anything
  ambiguous rather than guess.''';

  static const _stepsPrompt =
      '''
You break one to-do item into small concrete steps.
$_format

Rules:
- Return three to eight tasks, in the order they should be done.
- Each step starts with a verb and can be finished in one sitting.
- Append a focus estimate such as 1p or 2p, where 1p is one 25-minute interval.
- Do not add dates, projects, labels or subtasks.
- Keep the language of the item.''';

  Future<List<AiSuggestion>> planFromNote(String note, DateTime now) => _ask(
    _planPrompt,
    'Current local time: ${isoDateTime(now)} (weekday ${now.weekday}, 1 is Monday)\n\n$note',
  );

  Future<List<AiSuggestion>> stepsFor(String title, String description) => _ask(
    _stepsPrompt,
    description.isEmpty ? title : '$title\n\n$description',
  );

  Future<List<AiSuggestion>> _ask(String system, String user) async {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final uri = Uri.tryParse('$base/chat/completions');
    if (uri == null || !uri.isScheme('https') && !uri.isScheme('http')) {
      throw const FormatException('The AI server address is not valid');
    }
    final response = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
          },
          body: jsonEncode({
            'model': model,
            'messages': [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
          }),
        )
        .timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw FormatException(switch (response.statusCode) {
        401 || 403 => 'The AI server does not accept this key',
        404 => 'The AI server does not know this address or model',
        429 => 'The AI server is busy or out of credit',
        _ => 'The AI server answered with error ${response.statusCode}',
      });
    }
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      final message = ((body['choices'] as List).first as Map)['message'];
      return parse((message as Map)['content'] as String);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('The AI answer could not be read');
    }
  }

  /// Reads the answer, also when the model wrapped it in prose or a fence.
  static List<AiSuggestion> parse(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw const FormatException('The AI answer contained no tasks');
    }
    final Object? data;
    try {
      data = jsonDecode(text.substring(start, end + 1));
    } on FormatException {
      throw const FormatException('The AI answer could not be read');
    }
    final list = data is Map ? data['tasks'] : null;
    String clean(Object? value) =>
        (value is Map ? value['quickAdd'] : value)?.toString().trim() ?? '';
    final out = [
      if (list is List)
        for (final t in list)
          if (clean(t).isNotEmpty)
            AiSuggestion(
              clean(t),
              t is Map ? (t['description'] as String? ?? '').trim() : '',
              [
                if (t is Map && t['subtasks'] is List)
                  for (final s in t['subtasks'] as List)
                    if (clean(s).isNotEmpty) clean(s),
              ],
            ),
    ];
    if (out.isEmpty) {
      throw const FormatException('The AI answer contained no tasks');
    }
    return out;
  }
}
