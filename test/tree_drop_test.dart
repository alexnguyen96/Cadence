import 'package:cadence/core/tree_drop.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Rows as "a", ".b" for one level in, and "a!" for one that holds nothing.
  String drop(String list, String id, int to, [int steps = 0]) {
    final rows = [
      for (final r in list.split(' '))
        TreeRow(
          r.replaceAll(RegExp('[.!]'), ''),
          '.'.allMatches(r).length,
          canHold: !r.endsWith('!'),
        ),
    ];
    final from = rows.indexWhere((r) => r.id == id);
    final (:parent, :after) = dropInTree(rows, from, to, steps: steps);
    return '${parent ?? '-'} ${after ?? '-'}';
  }

  test('a row keeps its level when it only moves up or down', () {
    expect(drop('a b c', 'c', 0), '- -');
    expect(drop('a b c', 'a', 2), '- c');
    expect(drop('a .b .c d', 'c', 1), 'a -');
    // Behind what is inside the row above.
    expect(drop('a .b c d', 'd', 2), '- a');
  });

  test('between a row and what is inside it only one level fits', () {
    expect(drop('a .b c', 'c', 1), 'a -');
    expect(drop('a .b ..c d', 'd', 2), 'b -');
  });

  test('to the side it goes in or out', () {
    expect(drop('a b', 'b', 1, 1), 'a -');
    expect(drop('a .b c', 'c', 2, 1), 'a b');
    expect(drop('a .b c', 'c', 2, 2), 'b -');
    expect(drop('a .b c', 'c', 2, 9), 'b -');
    expect(drop('a .b c', 'b', 1, -1), '- a');
    // Out from between others, behind all of them.
    expect(drop('a .b .c .d e', 'c', 2, -1), '- a');
    expect(drop('a .b ..c ..d e', 'c', 2, -1), 'a b');
    expect(drop('a b', 'a', 0, 5), '- -');
  });

  test('what is inside goes along', () {
    // Dropped among its own rows, it stays.
    expect(drop('a .b .c d', 'a', 1), '- -');
    expect(drop('a .b .c d', 'a', 2), '- -');
    expect(drop('a .b .c d', 'a', 3), '- d');
    expect(drop('d a .b .c', 'a', 2, 1), 'd -');
  });

  test('nothing gets deeper than Todoist allows', () {
    expect(drop('a .b ..c ...d e', 'e', 4, 9), 'c d');
    // Two levels inside leave room for one above.
    expect(drop('a .b c .d ..e', 'c', 2, 9), 'a b');
  });

  test('a row that cannot hold it is passed', () {
    expect(drop('a! b c', 'c', 1, 1), '- a');
    expect(drop('a .b! c', 'c', 2, 2), 'a b');
    expect(drop('a! .b c', 'c', 1), '- a');
  });
}
