/// Where an entry lands that was dragged through an indented list.
library;

import 'dart:math';

class TreeRow {
  const TreeRow(this.id, this.depth, {this.canHold = true});
  final String id;
  final int depth;

  /// Whether the moved entry may go inside this one.
  final bool canHold;
}

/// The indented list after its row at [from] was dropped at [to], a place
/// counted without that row, and moved [steps] levels to the right.
///
/// What is inside the moved entry goes along, so its rows are looked past. It
/// gets no deeper than the row above allows, nor than [deepest], and stays on
/// the level of the row below, unless it is moved to the left: then it leaves
/// what it is in and comes behind it. Returns the entry it is now in, null at the top level, and the one
/// it comes after in there, null when it is first.
({String? parent, String? after}) dropInTree(
  List<TreeRow> rows,
  int from,
  int to, {
  int steps = 0,
  int deepest = 3,
}) {
  final moved = rows[from];
  var end = from + 1;
  while (end < rows.length && rows[end].depth > moved.depth) {
    end++;
  }
  final height =
      rows.sublist(from, end).map((r) => r.depth).reduce(max) - moved.depth;
  final rest = [...rows.take(from), ...rows.skip(end)];
  final at = to <= from ? to : max(from, to - (end - from - 1));

  final above = rest.take(at).toList();
  final lowest = steps < 0 || at >= rest.length ? 0 : rest[at].depth;
  final highest = above.isEmpty
      ? 0
      : max(lowest, min(above.last.depth + 1, deepest - height));
  var depth = (moved.depth + steps).clamp(lowest, max(lowest, highest));

  String? after;
  for (final row in above.reversed) {
    if (row.depth == depth) after ??= row.id;
    if (row.depth >= depth) continue;
    if (row.canHold) return (parent: row.id, after: after);
    // Not inside this one, so right behind it.
    depth = row.depth;
    after = row.id;
  }
  return (parent: null, after: after);
}
