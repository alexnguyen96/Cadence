/// Fractional ordering keys, compared lexicographically like Todoist's
/// `order_key`. Only `0-9A-Za-z` is used, as newer API versions require.
library;

const _digits =
    '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

/// A key strictly between [before] and [after]; null means an open end.
String orderKeyBetween(String? before, String? after) {
  final low = before ?? '';
  final high = after == null || after.isEmpty ? null : after;
  assert(high == null || low.compareTo(high) < 0, '$low !< $high');
  final out = StringBuffer();
  var bounded = high != null;
  for (var i = 0; ; i++) {
    final a = i < low.length ? _digits.indexOf(low[i]) : 0;
    final b = bounded && i < high!.length ? _digits.indexOf(high[i]) : 62;
    if (b - a > 1) {
      out.write(_digits[a + (b - a) ~/ 2]);
      return out.toString();
    }
    out.write(_digits[a < 0 ? 0 : a]);
    // Once a digit is lower than the upper bound's, that bound is satisfied.
    if (a < b) bounded = false;
  }
}
