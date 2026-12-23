import 'dart:convert';
import 'dart:io';

import 'package:cadence/core/date_parser.dart';
import 'package:cadence/core/filter_query.dart';
import 'package:cadence/core/models.dart';
import 'package:cadence/core/order_key.dart';
import 'package:cadence/core/quick_add.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _load(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group('filters select what Todoist selects', () {
    final data = _load('todoist_filters.json');
    final now = DateTime.parse(data['now'] as String);
    final dates = DateParser(now: now);
    final tasks = [
      for (final raw in data['tasks'] as List)
        () {
          final json = Map<String, dynamic>.from(raw as Map);
          final due = json['due'] as Map?;
          if (due != null && due['date'] == null) {
            json['due'] = dates
                .parseExact(due['string'] as String)!
                .toDue()
                .toJson();
          }
          return Task({
            'project_id': 'inbox',
            'added_at': now.toUtc().toIso8601String(),
            if (json['content'] == 'child') 'parent_id': '0',
            ...json,
          });
        }(),
    ];
    final context = FilterContext(
      now: now,
      dates: dates,
      projects: {
        'inbox': Project({'id': 'inbox', 'inbox_project': true}),
      },
      sections: const {},
    );
    for (final raw in data['queries'] as List) {
      final query = (raw as Map)['query'] as String;
      test(query, () {
        final filter = FilterQuery.parse(query, context);
        final ids = [
          for (final t in tasks)
            if (filter.parts.any((p) => p.test(t))) int.parse(t.id),
        ]..sort();
        expect(ids, raw['ids']);
      });
    }

    test('explains what it cannot read', () {
      expect(
        () => FilterQuery.parse('p1 & banana', context),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('banana'),
          ),
        ),
      );
      expect(() => FilterQuery.parse('(p1', context), throwsFormatException);
    });

    test('a comma makes separate lists', () {
      final filter = FilterQuery.parse(r'today, p1, search: a\, b', context);
      expect(filter.parts.map((p) => p.title), [
        'today',
        'p1',
        r'search: a\, b',
      ]);
    });
  });

  group('quick add reads what Todoist reads', () {
    final data = _load('todoist_quick_add.json');
    final parser = QuickAddParser(
      dates: DateParser(now: DateTime.parse(data['now'] as String)),
    );
    // Todoist turns "may" into 1 May and, on a free plan, leaves durations.
    const intentional = {
      'Review the may budget',
      'Gym every mon, wed at 7am for 45min',
    };
    for (final raw in data['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      final text = c['text'] as String;
      if (intentional.contains(text)) continue;
      test(text, () {
        final result = parser.parse(text);
        expect(result.content, c['content']);
        expect(result.description ?? '', c['description'] ?? '');
        expect(5 - (result.priority ?? 4), c['priority']);
        expect(result.date == null, c['due'] == null);
        expect(result.date?.recurrence != null, c['recurring']);
        final due = c['due'] as String?;
        if (due != null && due.length == 10) {
          expect(isoDate(result.date!.date!), due);
        }
      });
    }
  });

  group('quick add', () {
    final parser = QuickAddParser(
      dates: DateParser(now: DateTime(2026, 12, 22, 10)),
      projects: [
        Project({'id': 'w', 'name': 'Work'}),
        Project({'id': 'wt', 'name': 'Work Trips'}),
      ],
      sections: [
        Section({'id': 's', 'name': 'Next Up', 'project_id': 'wt'}),
      ],
      people: const {'Ana Lee': '42'},
    );

    test('reads every token at once', () {
      final r = parser.parse(
        'Book flights #Work Trips /Next Up @travel @"long haul" p2 3p '
        'tomorrow at 9am for 1h 30m {dec 30} !45 min before +Ana Lee // aisle',
      );
      expect(r.content, 'Book flights');
      expect(r.projectId, 'wt');
      expect(r.sectionId, 's');
      expect(r.labels, ['travel', 'long haul']);
      expect(r.priority, 2);
      expect(r.estimate, 3);
      expect(r.date!.date, DateTime(2026, 12, 23, 9));
      expect(r.date!.dueString, 'tomorrow at 9am');
      expect(r.durationMinutes, 90);
      expect(r.deadline, DateTime(2026, 12, 30));
      expect(r.reminders.single.minutes, 45);
      expect(r.assigneeId, '42');
      expect(r.description, 'aisle');
    });

    test('joins a day and a time that are apart', () {
      final r = parser.parse('Lunch tomorrow with Ana at 1pm');
      expect(r.content, 'Lunch with Ana');
      expect(r.date!.date, DateTime(2026, 12, 23, 13));
    });

    test('offers to create unknown projects', () {
      final r = parser.parse('Sketch #Garden');
      expect((r.projectId, r.newProject), (null, 'Garden'));
    });

    test('a dismissed token becomes text again', () {
      final r = parser.parse('Watch friday movie', ignored: {'friday': 1});
      expect((r.content, r.date), ('Watch friday movie', null));
    });

    test('a dismissed date counts when it is written again', () {
      final plain = PlainWords();
      QuickAddResult read(String text) {
        plain.follow(text);
        return parser.parse(
          text,
          ignored: plain.counts,
          onlyDates: plain.keepsDatesPlain ? const {'every fri'} : null,
        );
      }

      void dismiss(QuickAddResult r) {
        for (final t in r.tokens) {
          plain.add(t.text);
        }
        plain.dateRemoved();
      }

      const text = 'Call Mum tomorrow 5pm for 45min';
      dismiss(read(text));
      expect(read(text).date, isNull);
      expect(read(text).durationMinutes, isNull);
      // Next to the words that stayed.
      final again = read('$text tomorrow 5pm');
      expect((again.content, again.date?.hasTime), (text, true));
      // In place of them.
      expect(read('Call Mum tomorrow 5p').date, isNotNull);
      expect(read(text).date, isNotNull);
      dismiss(read(text));
      read('Call Mum');
      dismiss(read(text));

      // The third time is enough, except for what a button inserts.
      read('Call Mum');
      expect(read(text).tokens, isEmpty);
      expect(read('Call Mum friday').date, isNull);
      expect(read('Call Mum friday every fri').date?.recurrence, isNotNull);
      plain.clear();
      expect(read(text).date, isNotNull);
    });

    test('what a button inserts is read back and can be cut out', () {
      for (final (text, kind) in [
        ('2026-12-25 17:00 for 45min', TokenKind.date),
        ('every fri', TokenKind.date),
        ('p1', TokenKind.priority),
        ('3p', TokenKind.estimate),
        ('{2026-12-30}', TokenKind.deadline),
        ('!10 min before', TokenKind.reminder),
        (labelToken('travel'), TokenKind.label),
        (labelToken('long haul'), TokenKind.label),
        ('#Work Trips', TokenKind.project),
      ]) {
        final input = 'Write $text notes';
        final token = parser.parse(input).tokens.single;
        expect((token.kind, token.text), (kind, text));
        expect(cutTokens(input, [token]), 'Write notes');
      }
      const all = 'p1 Write every fri';
      expect(cutTokens(all, parser.parse(all).tokens), 'Write ');
    });

    test('leaves web links and fractions of words alone', () {
      const text = 'Read https://a.co/b#c and C++ p5 notes';
      expect(parser.parse(text).content, text);
    });
  });

  test('order keys always fit between their neighbours', () {
    final keys = [orderKeyBetween(null, null)];
    for (var i = 0; i < 400; i++) {
      final at = (i * 7919) % (keys.length + 1);
      final before = at == 0 ? null : keys[at - 1];
      final after = at == keys.length ? null : keys[at];
      final key = orderKeyBetween(before, after);
      if (before != null) expect(before.compareTo(key), lessThan(0));
      if (after != null) expect(key.compareTo(after), lessThan(0));
      keys.insert(at, key);
    }
  });
}
