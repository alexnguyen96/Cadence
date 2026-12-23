import 'package:cadence/ui/calendar/time_grid.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Nothing, one task, three tasks.
  int itemsOn(int page) => const [0, 1, 3][page];

  test('without tasks only the rule of the all-day row is left', () {
    expect(allDayHeight(0), 1.5);
    expect(allDayHeight(1), greaterThan(28));
    expect(allDayHeight(2), greaterThan(allDayHeight(1)));
    expect(allDayHeight(40), allDayHeight(50));
  });

  test('it opens and closes evenly with the swipe', () {
    final none = allDayHeight(0);
    final one = allDayHeight(1);
    expect(allDayHeightAt(0, itemsOn), none);
    expect(allDayHeightAt(.25, itemsOn), none + (one - none) / 4);
    expect(allDayHeightAt(.5, itemsOn), (none + one) / 2);
    expect(allDayHeightAt(1, itemsOn), one);
    expect(allDayHeightAt(1.5, itemsOn), (one + allDayHeight(3)) / 2);
    // Resting on the last page asks for no page after it.
    expect(allDayHeightAt(2, itemsOn), allDayHeight(3));
  });

  test('an event changes length in quarters and stays on its day', () {
    expect(pulledEnd(600, 650, 0), 650);
    expect(pulledEnd(600, 650, 7), 650);
    expect(pulledEnd(600, 650, 8), 665);
    expect(pulledEnd(600, 660, -20), 645);
    expect(pulledEnd(600, 660, -500), 615);
    expect(pulledEnd(600, 605, -30), 605);
    expect(pulledEnd(1380, 1410, 200), 1440);
  });
}
