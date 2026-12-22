import 'dart:convert';
import 'dart:io';

import 'package:cadence/core/date_parser.dart';
import 'package:cadence/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Answers recorded from Todoist's own parser.
  final fixture = jsonDecode(
    File('test/fixtures/todoist_dates.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final now = DateTime.parse(fixture['now'] as String);
  final parser = DateParser(now: now, dayFirst: fixture['date_format'] == 0);

  // Todoist ignores a start date that is followed by a time; Cadence honours it.
  const intentional = {'every 3 days starting jan 4 at 10am'};

  group('matches Todoist', () {
    for (final raw in fixture['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      final phrase = c['phrase'] as String;
      if (c['date'] == null || intentional.contains(phrase)) continue;
      test(phrase, () {
        final hit = parser.parseExact(phrase);
        expect(hit, isNotNull, reason: 'not recognised');
        final expected = c['date'] as String;
        final actual = hit!.hasTime
            ? isoDateTime(hit.date!)
            : isoDate(hit.date!);
        expect(
          actual.length > 16 ? actual.substring(0, 16) : actual,
          expected.length > 16 ? expected.substring(0, 16) : expected,
        );
        expect(hit.recurrence != null, c['recurring']);
      });
    }
  });

  group('advances repeats like Todoist', () {
    final data = jsonDecode(
      File('test/fixtures/todoist_advance.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final closedAt = DateTime.parse(data['now'] as String);
    for (final raw in data['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      test('${c['string']} from ${c['due']}', () {
        final rule = DateParser(now: closedAt)
            .parseExact(c['string'] as String)!
            .recurrence!;
        final next = rule.advance(
          DateTime.parse(c['due'] as String),
          closedAt,
        )!;
        final expected = c['next'] as String;
        expect(rule.hasTime ? isoDateTime(next) : isoDate(next), expected);
      });
    }
  });

  test('honours a start date followed by a time', () {
    final hit = parser.parseExact('every 3 days starting jan 4 at 10am')!;
    expect(hit.date, DateTime(2027, 1, 4, 10));
  });

  test('durations are understood but never sent in the due string', () {
    final hit = parser.parseExact('friday at 5pm for 1h 30m')!;
    expect(hit.durationMinutes, 90);
    expect(hit.dueString, 'friday at 5pm');
    expect(parser.parseExact('jan 27 3-5pm')!.durationMinutes, 120);
    expect(
      parser.parseExact('every day at 9am for 45min')!.durationMinutes,
      45,
    );
  });

  test('ignores look-alikes', () {
    for (final text in [
      'read mp3 manual',
      'buy 2 apples',
      'chapter 5',
      'march forward',
      'may I',
      '#monday',
      '@today',
      'monthlyreport',
      'version 1.2',
    ]) {
      expect(parser.parse(text), isNull, reason: text);
    }
  });

  test('finds a phrase inside a sentence', () {
    final hit = parser.parse('Call Sam tomorrow at 5pm about rent')!;
    expect(hit.text, 'tomorrow at 5pm');
  });
}
