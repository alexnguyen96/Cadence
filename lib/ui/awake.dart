import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps the screen on for as long as something on it asks for that.
abstract final class Awake {
  static final _for = <Object>{};

  @visibleForTesting
  static bool get isKept => _for.isNotEmpty;

  static void keep(Object who, {required bool on}) {
    final was = _for.isNotEmpty;
    on ? _for.add(who) : _for.remove(who);
    if (_for.isNotEmpty == was) return;
    unawaited(WakelockPlus.toggle(enable: !was).catchError((Object _) {}));
  }
}
