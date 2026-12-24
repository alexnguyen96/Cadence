import 'package:cadence/core/repeat_dates.dart';
import 'package:flutter_test/flutter_test.dart';

/// The first dates of a rule that starts on 2 September 1997 at 9:00, as in
/// the examples of RFC 5545.
List<String> first(int n, String rule, {DateTime? start, DateTime? until}) => [
  for (final d in repeatDates(
    rule,
    start ?? DateTime.utc(1997, 9, 2, 9),
    DateTime.utc(2060),
    until: until,
  ).take(n))
    d.toIso8601String().substring(0, d.hour == 9 && d.minute == 0 ? 10 : 16),
];

void main() {
  test('the examples of the standard', () {
    expect(first(9, 'FREQ=DAILY;INTERVAL=10;COUNT=3'), [
      '1997-09-02',
      '1997-09-12',
      '1997-09-22',
    ]);
    expect(first(3, 'FREQ=WEEKLY;INTERVAL=2;WKST=SU;BYDAY=TU,TH'), [
      '1997-09-02',
      '1997-09-04',
      '1997-09-16',
    ]);
    expect(first(4, 'FREQ=MONTHLY;BYDAY=1FR'), [
      '1997-09-05',
      '1997-10-03',
      '1997-11-07',
      '1997-12-05',
    ]);
    expect(first(3, 'FREQ=MONTHLY;BYDAY=-2MO'), [
      '1997-09-22',
      '1997-10-20',
      '1997-11-17',
    ]);
    expect(first(4, 'FREQ=MONTHLY;BYMONTHDAY=1,-1'), [
      '1997-09-30',
      '1997-10-01',
      '1997-10-31',
      '1997-11-01',
    ]);
    expect(first(4, 'FREQ=YEARLY;INTERVAL=3;BYYEARDAY=1,100,200'), [
      '2000-01-01',
      '2000-04-09',
      '2000-07-18',
      '2003-01-01',
    ]);
    expect(first(3, 'FREQ=YEARLY;BYDAY=20MO'), [
      '1998-05-18',
      '1999-05-17',
      '2000-05-15',
    ]);
    expect(first(3, 'FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO'), [
      '1998-05-11',
      '1999-05-17',
      '2000-05-15',
    ]);
    expect(first(3, 'FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13'), [
      '1998-02-13',
      '1998-03-13',
      '1998-11-13',
    ]);
    // The day of a presidential election.
    expect(
      first(
        3,
        'FREQ=YEARLY;INTERVAL=4;BYMONTH=11;BYDAY=TU;'
        'BYMONTHDAY=2,3,4,5,6,7,8',
        start: DateTime.utc(1996, 11, 5, 9),
      ),
      ['1996-11-05', '2000-11-07', '2004-11-02'],
    );
    expect(first(3, 'FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-2'), [
      '1997-09-29',
      '1997-10-30',
      '1997-11-27',
    ]);
    expect(first(3, 'FREQ=HOURLY;INTERVAL=3'), [
      '1997-09-02',
      '1997-09-02T12:00',
      '1997-09-02T15:00',
    ]);
    // The start of the week decides which weeks are left out.
    final aug = DateTime.utc(1997, 8, 5, 9);
    expect(first(4, 'FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,SU;WKST=MO', start: aug), [
      '1997-08-05',
      '1997-08-10',
      '1997-08-19',
      '1997-08-24',
    ]);
    expect(first(4, 'FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,SU;WKST=SU', start: aug), [
      '1997-08-05',
      '1997-08-17',
      '1997-08-19',
      '1997-08-31',
    ]);
  });

  test('days that a month or year does not have are left out', () {
    expect(first(4, 'FREQ=MONTHLY', start: DateTime.utc(2027, 1, 31, 9)), [
      '2027-01-31',
      '2027-03-31',
      '2027-05-31',
      '2027-07-31',
    ]);
    expect(first(3, 'FREQ=YEARLY', start: DateTime.utc(2024, 2, 29, 9)), [
      '2024-02-29',
      '2028-02-29',
      '2032-02-29',
    ]);
  });

  test('it always ends', () {
    expect(first(9, 'FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30'), isEmpty);
    expect(first(9, 'FREQ=SOMETIMES'), ['1997-09-02']);
    expect(first(9, 'nonsense'), ['1997-09-02']);
    expect(first(9, 'FREQ=DAILY', until: DateTime.utc(1997, 9, 3, 9)), [
      '1997-09-02',
      '1997-09-03',
    ]);
    expect(first(30000, 'FREQ=MINUTELY').length, 20000);
  });
}
