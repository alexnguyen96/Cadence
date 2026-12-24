/// Fractional ordering keys as Todoist's `order_key` wants them, compared
/// letter by letter.
///
/// A key is a whole number and, where something was put in between, a fraction.
/// The first letter says how long the number is: `a0` to `az`, then `b00`, and
/// downwards `Zz`, then `Yzz`. Todoist refuses everything else as an invalid
/// value, also keys that are in the right order.
library;

import 'dart:math';

const _digits =
    '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
final _smallest = 'A${'0' * 26}';

/// The length of the whole number, or null when [key] begins with a digit.
int? _wholeLength(String key) => switch (key.codeUnitAt(0)) {
  final c && >= 97 && <= 122 => c - 97 + 2,
  final c && >= 65 && <= 90 => 90 - c + 2,
  _ => null,
};

String _whole(String key) => key.substring(0, _wholeLength(key));

/// Whether [key] is one Todoist accepts and [orderKeyBetween] can work with.
bool isOrderKey(String? key) {
  if (key == null || !RegExp(r'^[0-9A-Za-z]+$').hasMatch(key)) return false;
  final length = _wholeLength(key);
  if (length == null || length > key.length || key == _smallest) return false;
  // A fraction that ends in zero has a shorter spelling.
  return length == key.length || !key.endsWith('0');
}

/// A key strictly between [before] and [after]; null means an open end. Both
/// must be valid and in order.
String orderKeyBetween(String? before, String? after) {
  assert(before == null || isOrderKey(before), before);
  assert(after == null || isOrderKey(after), after);
  assert(before == null || after == null || before.compareTo(after) < 0);
  if (before == null && after == null) return 'a0';
  if (before == null) {
    final whole = _whole(after!);
    if (whole == _smallest) return whole + _middle('', after.substring(27));
    return whole.compareTo(after) < 0 ? whole : _step(whole, -1)!;
  }
  final whole = _whole(before);
  final part = before.substring(whole.length);
  if (after != null && _whole(after) == whole) {
    return whole + _middle(part, after.substring(whole.length));
  }
  final next = _step(whole, 1);
  return next != null && (after == null || next.compareTo(after) < 0)
      ? next
      : whole + _middle(part, null);
}

/// The next or previous whole number. Null after the largest.
String? _step(String whole, int by) {
  final digits = whole.split('');
  for (var i = digits.length - 1; i > 0; i--) {
    final value = _digits.indexOf(digits[i]) + by;
    if (value >= 0 && value < 62) {
      digits[i] = _digits[value];
      return digits.join();
    }
    digits[i] = by > 0 ? '0' : 'z';
  }
  // Every digit wrapped around, so the number changes its length.
  final head = whole[0];
  if (by > 0 && head == 'Z') return 'a0';
  if (by < 0 && head == 'a') return 'Zz';
  if (head == (by > 0 ? 'z' : 'A')) return null;
  final next = String.fromCharCode(head.codeUnitAt(0) + by);
  return next + (by > 0 ? '0' : 'z') * (_wholeLength(next)! - 1);
}

/// A fraction between two others, where null means one.
String _middle(String low, String? high) {
  if (high != null) {
    var same = 0;
    while ((same < low.length ? low[same] : '0') == high[same]) {
      same++;
    }
    if (same > 0) {
      return high.substring(0, same) +
          _middle(low.substring(min(same, low.length)), high.substring(same));
    }
  }
  final a = low.isEmpty ? 0 : _digits.indexOf(low[0]);
  final b = high == null ? 62 : _digits.indexOf(high[0]);
  if (b - a > 1) return _digits[(a + b + 1) ~/ 2];
  if (high != null && high.length > 1) return high[0];
  return _digits[a] + _middle(low.isEmpty ? '' : low.substring(1), null);
}

/// The keys to change so that a list with [keys] keeps its present order, in
/// which only the entry at [moved] has a new place. Usually that one is enough.
/// When its neighbours have no usable key, the whole list gets new ones.
Map<int, String> orderKeysFor(List<String?> keys, int moved) {
  final before = moved == 0 ? null : keys[moved - 1];
  final after = moved == keys.length - 1 ? null : keys[moved + 1];
  if ((moved == 0 || isOrderKey(before)) &&
      (moved == keys.length - 1 || isOrderKey(after)) &&
      (before == null || after == null || before.compareTo(after) < 0)) {
    return {moved: orderKeyBetween(before, after)};
  }
  String? last;
  return {
    for (var i = 0; i < keys.length; i++) i: last = orderKeyBetween(last, null),
  };
}
