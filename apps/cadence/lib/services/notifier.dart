import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data/store.dart';
import '../focus/focus_controller.dart';
import 'notice_plan.dart';

/// Keeps iOS's pending notifications in line with tasks, habits and focus.
class Notifier {
  Notifier(this.store, this.focus, {required this.onOpen});

  final AppStore store;
  final FocusController focus;
  final void Function(String payload) onOpen;

  static const _location = MethodChannel('cadence/location');
  final _plugin = FlutterLocalNotificationsPlugin();
  Timer? _debounce;
  String _last = '';
  bool _ready = false;
  Future<void> _tail = Future.value();

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> start() async {
    if (!supported) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        // Permission is asked for in context, not on first launch.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (r) => onOpen(r.payload ?? ''),
    );
    _ready = true;
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) {
      onOpen(launch?.notificationResponse?.payload ?? '');
    }
    store.addListener(_changed);
    _changed();
  }

  Future<bool> requestPermission() async {
    if (!_ready) return false;
    final granted = await _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
    _last = '';
    _changed();
    return granted ?? false;
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), () {
      _tail = _tail.then((_) => _apply()).catchError((Object e) {
        debugPrint('Notifications: $e');
      });
    });
  }

  Future<void> _apply() async {
    final plan = planNotices(store, focus);
    final hide = store.setting<bool>('hide_notices') == true;
    final places = [
      for (final r in store.reminders)
        if (r.type == 'location')
          if (store.task(r.taskId) case final task?)
            {
              'id': r.id,
              'title': hide ? 'Task reminder' : task.title,
              'body':
                  (hide ? null : r.raw['name'] as String?) ??
                  'You have arrived',
              'task': task.id,
              'latitude': double.tryParse('${r.raw['loc_lat']}') ?? 0,
              'longitude': double.tryParse('${r.raw['loc_long']}') ?? 0,
              'radius': (r.raw['radius'] as num?)?.toDouble() ?? 100,
              'enter': r.raw['loc_trigger'] != 'on_leave',
            },
      // iOS watches at most 20 regions per app.
    ].take(20).toList();
    final print = '$plan$places';
    if (print == _last) return;
    _last = print;

    await _plugin.cancelAllPendingNotifications();
    for (final n in plan) {
      await _plugin.zonedSchedule(
        id: n.id,
        title: n.title,
        body: n.body,
        payload: n.payload,
        // Instants, so no time-zone database is needed.
        scheduledDate: tz.TZDateTime.from(n.at, tz.UTC),
        androidScheduleMode: AndroidScheduleMode.inexact,
        notificationDetails: NotificationDetails(
          iOS: DarwinNotificationDetails(
            presentBanner: n.inForeground,
            presentList: n.inForeground,
            presentSound: n.inForeground,
            interruptionLevel: InterruptionLevel.active,
            threadIdentifier: n.payload.split(':').first,
          ),
        ),
      );
    }
    try {
      await _location.invokeMethod<void>('set', places);
    } on MissingPluginException {
      // The native side is optional; everything else still works.
    }
  }

  // -------------------------------------------------------------- location

  /// Places matching an address or name.
  static Future<List<({String name, double lat, double lon})>> findPlace(
    String query,
  ) async => _places(await _location.invokeListMethod<Map>('find', query));

  static Future<({String name, double lat, double lon})?>
  currentPlace() async =>
      _places(await _location.invokeListMethod<Map>('here')).firstOrNull;

  static List<({String name, double lat, double lon})> _places(
    List<Map>? raw,
  ) => [
    for (final p in raw ?? const <Map>[])
      (
        name: p['name'] as String,
        lat: (p['latitude'] as num).toDouble(),
        lon: (p['longitude'] as num).toDouble(),
      ),
  ];

  void dispose() {
    _debounce?.cancel();
    store.removeListener(_changed);
  }
}
