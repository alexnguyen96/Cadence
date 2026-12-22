import 'package:cadence/core/day_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<String> layout(List<(String, int, int)> items) => [
    for (final p in layoutDay([
      for (final (name, start, end) in items) DaySpan(name, start, end),
    ]))
      '${p.item} ${p.lane}/${p.lanes}',
  ];

  test('separate items use the full width', () {
    expect(layout([('a', 60, 120), ('b', 120, 180)]), ['a 0/1', 'b 0/1']);
  });

  test('overlapping items share it and free lanes are reused', () {
    expect(layout([('a', 60, 180), ('b', 90, 120), ('c', 130, 170)]), [
      'a 0/2',
      'b 1/2',
      'c 1/2',
    ]);
    expect(
      layout([('a', 0, 60), ('b', 30, 90), ('c', 45, 60), ('d', 90, 99)]),
      ['a 0/3', 'b 1/3', 'c 2/3', 'd 0/1'],
    );
  });

  test('very short items keep a readable height, also at midnight', () {
    final p = layoutDay([const DaySpan('a', 1435, 1436)]).single;
    expect((p.start, p.end), (1420, 1440));
  });

  test('items are clipped to the day they are drawn on', () {
    final from = DateTime(2026, 3, 4, 23);
    final to = DateTime(2026, 3, 5, 1, 30);
    final first = clipToDay('x', from, to, DateTime(2026, 3, 4))!;
    final second = clipToDay('x', from, to, DateTime(2026, 3, 5))!;
    expect((first.start, first.end), (1380, 1440));
    expect((second.start, second.end), (0, 90));
    expect(clipToDay('x', from, to, DateTime(2026, 3, 6)), isNull);
    // Ending exactly at midnight does not spill over.
    expect(
      clipToDay('x', from, DateTime(2026, 3, 5), DateTime(2026, 3, 5)),
      isNull,
    );
  });

  test('dragging snaps and never leaves the day', () {
    expect(snapMinutes(67), 60);
    expect(snapMinutes(68), 75);
    expect(snapMinutes(-40), 0);
    expect(snapMinutes(1439, length: 60), 1380);
    expect(snapMinutes(5000), 1425);
  });

  test('the month grid follows the first day of the week', () {
    // March 2026 starts on a Sunday.
    expect(monthGridStart(DateTime(2026, 3), 7), DateTime(2026, 3));
    expect(monthGridStart(DateTime(2026, 3), 1), DateTime(2026, 2, 23));
    expect(monthGridRows(DateTime(2026, 3), 7), 5);
    expect(monthGridRows(DateTime(2026, 3), 1), 6);
    expect(monthGridRows(DateTime(2027, 2), 1), 4);
    expect(weekStartOf(DateTime(2026, 3, 4), 1), DateTime(2026, 3, 2));
  });
}
