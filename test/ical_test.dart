import 'package:cadence/core/date_parser.dart';
import 'package:cadence/core/ical.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dates = DateParser(now: DateTime(2026, 12, 22, 9));

  group('repeat rules', () {
    // Wording typed by the user, and the rule other apps get.
    const rules = {
      'every day': 'FREQ=DAILY',
      'every 3 days': 'FREQ=DAILY;INTERVAL=3',
      'every week': 'FREQ=WEEKLY',
      'every monday, friday': 'FREQ=WEEKLY;BYDAY=MO,FR',
      'every weekday': 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
      'every other tuesday': 'FREQ=WEEKLY;INTERVAL=2;BYDAY=TU',
      'every 2 months': 'FREQ=MONTHLY;INTERVAL=2',
      'every 15th': 'FREQ=MONTHLY;BYMONTHDAY=15',
      'every last day': 'FREQ=MONTHLY;BYMONTHDAY=-1',
      'every 3rd friday': 'FREQ=MONTHLY;BYDAY=3FR',
      'every last monday': 'FREQ=MONTHLY;BYDAY=-1MO',
      'every jan 27': 'FREQ=YEARLY;BYMONTH=1;BYMONTHDAY=27',
      'every year': 'FREQ=YEARLY',
      'every 2 hours': 'FREQ=HOURLY;INTERVAL=2',
      'every first workday': 'FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=1',
      'every day until 5 mar 2027': 'FREQ=DAILY;UNTIL=20270305',
    };
    for (final e in rules.entries) {
      test(e.key, () {
        expect(RepeatRule.of(dates.parseExact(e.key)!.recurrence!), e.value);
        final back = RepeatRule.phrase(e.value, dates);
        expect(back, isNotNull);
        expect(RepeatRule.of(dates.parseExact(back!)!.recurrence!), e.value);
      });
    }

    test('other spellings of a rule are recognised', () {
      expect(
        RepeatRule.normal('byday=FR,MO;freq=WEEKLY;INTERVAL=1;WKST=SU'),
        'FREQ=WEEKLY;BYDAY=MO,FR',
      );
      expect(
        RepeatRule.phrase(
          'FREQ=DAILY',
          dates,
          time: DateTime(2027, 1, 1, 9, 5),
        ),
        'every day at 09:05',
      );
    });

    test('rules without Todoist wording are left alone', () {
      for (final rule in [
        'FREQ=DAILY;COUNT=5',
        'FREQ=MONTHLY;INTERVAL=2;BYDAY=2TU',
        'FREQ=YEARLY;BYWEEKNO=20',
        'nonsense',
      ]) {
        expect(RepeatRule.phrase(rule, dates), isNull, reason: rule);
      }
    });
  });

  test('a task is written back with everything other apps put in', () {
    const source =
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\nUID:1\r\n'
        'SUMMARY:Buy milk\\, eggs\\; and\r\n  bread\r\n'
        'X-APPLE-SORT-ORDER:12\r\n'
        'ATTENDEE;CN="Doe: Sam";ROLE=X:mailto:sam@example.com\r\n'
        'BEGIN:VALARM\r\nTRIGGER:-PT15M\r\nEND:VALARM\r\n'
        'END:VTODO\r\nEND:VCALENDAR\r\n';
    final file = ICal.parse(source);
    final todo = file.todo!;
    expect(todo['SUMMARY']!.text, 'Buy milk, eggs; and bread');
    expect(todo['ATTENDEE']!.param('CN'), 'Doe: Sam');
    todo.set('SUMMARY', ICalProp.escape('Wäsche 🧺 ' * 20));
    final again = ICal.parse('$file');
    expect(again.todo!['SUMMARY']!.text, 'Wäsche 🧺 ' * 20);
    expect(again.todo!['X-APPLE-SORT-ORDER']!.value, '12');
    expect(again.todo!.children.single.name, 'VALARM');
    expect('$file'.split('\r\n').every((l) => l.length <= 75), isTrue);
  });

  test('due dates in every form', () {
    ICalTime? at(String line) =>
        icalTime(ICal.parse('BEGIN:VTODO\n$line\nEND:VTODO')['DUE']);
    final day = at('DUE;VALUE=DATE:20270115')!;
    expect((day.at, day.timed), (DateTime(2027, 1, 15), false));
    final time = at('DUE:20270115T093000')!;
    expect((time.at, time.timed), (DateTime(2027, 1, 15, 9, 30), true));
    expect(
      at('DUE:20270115T093000Z')!.at.toUtc(),
      DateTime.utc(2027, 1, 15, 9, 30),
    );
    expect(
      at('DUE;TZID=Asia/Tokyo:20270115T093000')!.at.toUtc(),
      DateTime.utc(2027, 1, 15, 0, 30),
    );
    expect(at('DUE:soon'), isNull);
  });
}
