import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'device.dart';

Device createDevice() => _Browser();

/// Browsers show notices while Cadence is open in a tab or as an app.
class _Browser extends Device {
  void Function(String)? _onOpen;

  @override
  bool get canNotify =>
      globalContext.has('Notification') && web.window.isSecureContext;

  @override
  Future<bool> askToNotify() async {
    if (!canNotify) return false;
    final answer = await web.Notification.requestPermission().toDart;
    return answer.toDart == 'granted';
  }

  @override
  Future<void> notify(List<Notice> notices) async {
    if (!canNotify || web.Notification.permission != 'granted') return;
    for (final n in notices) {
      try {
        web.Notification(
          n.title,
          web.NotificationOptions(
            body: n.text,
            tag: n.id,
            icon: 'icons/Icon-192.png',
          ),
        ).onclick = ((web.Event _) {
          web.window.focus();
          _onOpen?.call(n.open);
        }).toJS;
      } catch (_) {
        // Android's browsers only allow it to service workers.
        return;
      }
    }
  }

  @override
  void listen({
    required void Function(String) onOpen,
    required Future<void> Function() onRefresh,
  }) => _onOpen = onOpen;
}
