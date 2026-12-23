import 'package:cadence/core/quick_add.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/focus/focus_controller.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/calendar_hub.dart';
import 'package:cadence/integrations/event_store.dart';
import 'package:cadence/services/notice_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_google.dart';

void main() {
  const client = '1-a.apps.googleusercontent.com';
  final now = DateTime(2026, 12, 22, 9);
  late FakeGoogle google;
  late MemoryStorage storage;
  late AppStore store;
  late EventStore events;
  late CalendarHub hub;
  late FocusController focus;

  setUp(() async {
    google = FakeGoogle()
      ..putEvent('call', 'Call', '2026-12-23T10:00:00', '2026-12-23T11:00:00')
      ..putEvent('trip', 'Trip', '2026-12-28', '2026-12-30');
    storage = MemoryStorage();
    store = AppStore(
      storage: storage,
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    events = EventStore(storage, saveDelay: Duration.zero);
    hub = CalendarHub(
      store,
      MemorySecrets(),
      events: events,
      openAuth: google.allow,
      client: google.client,
    );
    focus = FocusController(store);
    await hub.connectGoogle(client);
  });

  CalendarEvent on(int day) => hub.eventsOn(DateTime(2026, 12, day)).single;
  void remind(CalendarEvent e, int minutes) =>
      events.addReminder(hub.keyOf(e)!, e, ReminderSpec.before(minutes));
  List<String> notices([EventStore? from]) => [
    for (final n in planNotices(store, focus, from ?? events))
      '${n.at.day} ${clockText(n.at.hour * 60 + n.at.minute)} '
          '${n.title}: ${n.body}',
  ];

  test('ring before the event, or from nine when it takes all day', () {
    remind(on(23), 0);
    remind(on(23), 30);
    remind(on(23), 30);
    remind(on(28), 0);
    remind(on(28), 1440);
    expect(notices(), [
      '23 9:30 Call: Starts in 30 min',
      '23 10:00 Call: Starts now',
      '27 9:00 Trip: Tomorrow',
      '28 9:00 Trip: Today',
    ]);
    events.removeReminder(on(23).key!, const ReminderSpec.before(30));
    expect(notices().first, '23 10:00 Call: Starts now');
    store.setSetting('hide_notices', true);
    expect(notices().join(), isNot(contains('Call')));
  });

  test('follow an event that moves, and end with it', () async {
    remind(on(23), 60);
    google.putEvent(
      'call',
      'Late call',
      '2026-12-23T15:00:00',
      '2026-12-23T16:00:00',
    );
    await hub.sync();
    expect(notices(), ['23 14:00 Late call: Starts in 60 min']);

    await events.save();
    final again = EventStore(storage);
    await again.load();
    expect(notices(again), ['23 14:00 Late call: Starts in 60 min']);

    google.cancelEvent('call');
    await hub.sync();
    expect(notices(), isEmpty);
    expect(events.remindersOf('google/me/call'), isEmpty);
  });

  test('stay when the calendar gives the event another id', () async {
    remind(on(23), 0);
    google
      ..putEvent('new', 'Call', '2026-12-23T10:00:00', '2026-12-23T11:00:00')
      ..cancelEvent('call');
    await hub.sync();
    expect(notices(), ['23 10:00 Call: Starts now']);
  });

  test('also work for events that are only shown', () async {
    await hub.setImport('google', false);
    expect(on(23).key, isNull);
    remind(on(23), 0);
    google.putEvent(
      'call',
      'Call',
      '2026-12-23T12:00:00',
      '2026-12-23T13:00:00',
    );
    await hub.reload();
    expect(notices(), ['23 12:00 Call: Starts now']);

    // After a restart, before Google was asked again.
    await events.save();
    final again = EventStore(storage);
    await again.load();
    expect(notices(again), ['23 12:00 Call: Starts now']);

    // Hidden with its calendar, back with it, and then brought into the app.
    await hub.setShown('google', 'me', false);
    expect(notices(), isEmpty);
    await hub.setShown('google', 'me', true);
    expect(notices(), hasLength(1));
    await hub.setImport('google', true);
    expect(notices(), hasLength(1));
    google.cancelEvent('call');
    await hub.sync();
    expect(notices(), isEmpty);
  });

  test('say nothing once signed out, and go with deleted data', () async {
    remind(on(23), 0);
    await hub.deleteData('google');
    expect(events.remindersOf('google/me/call'), isEmpty);
    await hub.connectGoogle(client);
    remind(on(23), 0);
    expect(notices(), hasLength(1));
    await store.signOut();
    expect(notices(), isEmpty);
  });
}
