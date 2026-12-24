import 'package:cadence/core/models.dart';
import 'package:cadence/core/quick_add.dart';
import 'package:cadence/data/storage_base.dart';
import 'package:cadence/data/store.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/calendar_hub.dart';
import 'package:cadence/integrations/event_file.dart';
import 'package:cadence/integrations/event_store.dart';
import 'package:cadence/integrations/integration_exception.dart';
import 'package:cadence/integrations/notion.dart';
import 'package:cadence/services/secrets.dart';
import 'package:cadence/services/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_google.dart' show MemorySecrets;
import 'support/fake_icloud.dart';
import 'support/fake_notion.dart';

/// The iPhone's own calendars, with iCloud among its accounts.
class FakeDevice implements ImportBackend {
  final calendarList = <CalendarInfo>[];
  final stored = <CalendarEvent>[];
  var _next = 0;

  void add(String calendar, String title, DateTime start, DateTime end) =>
      stored.add(
        CalendarEvent(
          id: 'E${_next++}',
          calendarId: calendar,
          title: title,
          start: start,
          end: end,
        ),
      );

  @override
  String get id => 'apple';
  @override
  Future<List<CalendarInfo>> calendars() async => calendarList;
  @override
  Future<List<CalendarEvent>> events(
    DateTime from,
    DateTime to,
    Iterable<String> calendarIds,
  ) async => [
    for (final e in stored)
      if (calendarIds.contains(e.calendarId) && e.start.isBefore(to)) e,
  ];
  @override
  Future<EventPull> pull(String calendar, String? cursor, DateTime now) async =>
      (
        events: await events(now, DateTime(2100), [calendar]),
        gone: const <String>{},
        isFull: true,
        from: null,
        to: null,
        cursor: 'x',
      );
  @override
  Future<String> createCalendar(String name) async =>
      throw UnimplementedError();
  @override
  Future<String> create(String calendarId, EventDraft d) async {
    stored.add(
      CalendarEvent(
        id: 'E${_next++}',
        calendarId: calendarId,
        title: d.title,
        start: d.start,
        end: d.end,
        allDay: d.allDay,
        notes: d.notes,
      ),
    );
    return stored.last.id;
  }

  @override
  Future<void> update(
    CalendarEvent event,
    EventDraft draft, {
    Set<String>? only,
  }) async {}
  @override
  Future<void> delete(CalendarEvent event) async =>
      stored.removeWhere((e) => e.id == event.id);
}

void main() {
  final now = DateTime(2026, 12, 22, 9);
  late FakeICloud icloud;
  late AppStore store;
  late EventStore events;
  late MemorySecrets secrets;
  late CalendarHub hub;
  late FakeDevice device;

  CalendarHub open() => CalendarHub(
    store,
    secrets,
    events: events,
    device: device,
    client: icloud.client,
  );

  setUp(() async {
    icloud = FakeICloud()
      ..put('call.ics', [
        'UID:call\nSUMMARY:Call\\, Sam\nDTSTART:20261222T100000\n'
            'DTEND:20261222T103000\nX-OTHER:kept',
      ])
      ..put('trip.ics', [
        'UID:trip\nSUMMARY:Trip\nDTSTART;VALUE=DATE:20240501\n'
            'DTEND;VALUE=DATE:20240504',
      ])
      ..put('team.ics', [
        'UID:team\nSUMMARY:Team\nDTSTART:20261201T090000\nDURATION:PT45M\n'
            'RRULE:FREQ=WEEKLY;COUNT=4\nEXDATE:20261208T090000\n'
            'BEGIN:VALARM\nTRIGGER:-PT10M\nEND:VALARM',
        'UID:team\nSUMMARY:Team lunch\nRECURRENCE-ID:20261215T090000\n'
            'DTSTART:20261215T120000\nDTEND:20261215T130000',
      ]);
    final storage = MemoryStorage();
    store = AppStore(
      storage: storage,
      clock: () => now,
      autoSync: false,
      saveDelay: Duration.zero,
    );
    await store.load();
    store.startLocal();
    events = EventStore(storage, saveDelay: Duration.zero);
    secrets = MemorySecrets();
    device = FakeDevice();
    hub = open();
  });

  Future<void> connect() async {
    await hub.connectICloud(' ${FakeICloud.user} ', FakeICloud.password);
    await hub.sync();
    expect(hub.errorOf('icloud'), isNull);
  }

  Iterable<CalendarEvent> named(String title) =>
      events.all.where((e) => e.title == title);
  void edit(
    CalendarEvent e, {
    String? title,
    DateTime? start,
    Duration? length,
    bool? allDay,
  }) {
    final at = start ?? e.start;
    events.edit(e.key!, (
      title: title ?? e.title,
      start: at,
      end: at.add(length ?? e.end.difference(e.start)),
      allDay: allDay ?? e.allDay,
      notes: e.notes,
    ));
  }

  group('signing in', () {
    test('brings in every event, old and repeating ones included', () async {
      await connect();
      expect(hub.calendarsOf('icloud').single.name, 'Home');
      expect(hub.calendarsOf('icloud').single.color, 0xFFFF2968);
      final call = named('Call, Sam').single;
      expect(call.start, DateTime(2026, 12, 22, 10));
      expect(call.end, DateTime(2026, 12, 22, 10, 30));
      final trip = named('Trip').single;
      expect(trip.allDay, isTrue);
      expect(trip.end, DateTime(2024, 5, 3));
      // One is left out and one was moved.
      expect(named('Team').map((e) => e.start).toSet(), {
        DateTime(2026, 12, 1, 9),
        DateTime(2026, 12, 22, 9),
      });
      expect(named('Team').first.end, DateTime(2026, 12, 1, 9, 45));
      expect(named('Team lunch').single.start, DateTime(2026, 12, 15, 12));
      expect(named('Team lunch').single.isRepeating, isTrue);

      // The next launch reads nothing twice.
      final read = icloud.read;
      hub = open();
      await hub.start();
      await hub.sync();
      expect(hub.isConnected('icloud'), isTrue);
      expect(icloud.read, read);
      expect(events.all, hasLength(5));
    });

    test('a wrong password is explained and nothing is kept', () async {
      await expectLater(
        hub.connectICloud(FakeICloud.user, 'my normal password'),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.message,
            'message',
            contains('app-specific password'),
          ),
        ),
      );
      expect(hub.isConnected('icloud'), isFalse);
      expect(secrets.values[Secret.icloud], isNull);
    });
  });

  group('while connected', () {
    test('changes in iCloud arrive, and only those are read', () async {
      await connect();
      final read = icloud.read;
      icloud
        ..remove('trip.ics')
        ..put('new.ics', ['UID:new\nSUMMARY:New\nDTSTART;VALUE=DATE:20261224'])
        ..put('team.ics', [
          'UID:team\nSUMMARY:Team\nDTSTART:20261201T100000\nDURATION:PT45M\n'
              'RRULE:FREQ=WEEKLY;COUNT=2',
        ]);
      await hub.sync();
      expect(icloud.read, read + 2);
      expect(events.all.map((e) => e.title).toSet(), {
        'Call, Sam',
        'New',
        'Team',
      });
      expect(named('New').single.end, DateTime(2026, 12, 24));
      expect(named('Team').map((e) => e.start).toSet(), {
        DateTime(2026, 12, 1, 10),
        DateTime(2026, 12, 8, 10),
      });
    });

    test('an edit keeps everything Cadence does not know', () async {
      await connect();
      edit(named('Call, Sam').single, title: 'Call; Alex');
      await hub.sync();
      final text = icloud.text('call.ics');
      expect(text, contains(r'SUMMARY:Call\; Alex'));
      expect(text, contains('X-OTHER:kept'));
      expect(text, contains('DTSTART:20261222T100000'));

      edit(
        named('Call; Alex').single,
        start: DateTime(2026, 12, 23),
        length: Duration.zero,
        allDay: true,
      );
      await hub.sync();
      expect(icloud.text('call.ics'), contains('DTSTART;VALUE=DATE:20261223'));
      expect(icloud.text('call.ics'), contains('DTEND;VALUE=DATE:20261224'));
      expect(hub.eventsOn(DateTime(2026, 12, 23)).single.title, 'Call; Alex');
      expect(named('Call; Alex'), hasLength(1));
    });

    test('one repeat can be changed or deleted, the others stay', () async {
      await connect();
      CalendarEvent team(int day) =>
          named('Team').firstWhere((e) => e.start.day == day);
      edit(team(22), start: DateTime(2026, 12, 23, 14));
      events.remove(team(1).key!);
      await hub.sync();
      await hub.sync();
      expect(hub.errorOf('icloud'), isNull);
      final text = icloud.text('team.ics');
      expect(text, contains('RECURRENCE-ID:20261222T090000'));
      expect(text, contains('EXDATE:20261201T090000'));
      expect('BEGIN:VALARM'.allMatches(text), hasLength(2));
      expect(events.all.where((e) => e.isRepeating).map((e) => e.start), {
        DateTime(2026, 12, 23, 14),
        DateTime(2026, 12, 15, 12),
      });

      // Without its last repeats nothing is left of the event.
      for (final e in events.all.where((e) => e.isRepeating).toList()) {
        events.remove(e.key!);
      }
      await hub.sync();
      expect(icloud.files.keys, isNot(contains(FakeICloud.path('team.ics'))));
      expect(named('Team'), isEmpty);
    });

    test('someone else being faster loses neither change', () async {
      await connect();
      edit(named('Call, Sam').single, title: 'Call Alex');
      icloud.onWrite = () => icloud.put('call.ics', [
        'UID:call\nSUMMARY:Call\nLOCATION:Office\nDTSTART:20261222T110000\n'
            'DTEND:20261222T113000',
      ]);
      await hub.sync();
      await hub.sync();
      final call = named('Call Alex').single;
      expect(call.start, DateTime(2026, 12, 22, 11));
      expect(call.place, 'Office');
    });

    test('new events and deletions reach iCloud', () async {
      await connect();
      final key = await hub.addEvent((
        title: 'Dentist',
        start: DateTime(2026, 12, 29, 15),
        end: DateTime(2026, 12, 29, 16),
        allDay: false,
        notes: 'Bring\nthe card',
      ));
      await hub.sync();
      expect(named('Dentist').single.key, key);
      expect(named('Dentist').single.start, DateTime(2026, 12, 29, 15));
      expect(named('Dentist').single.notes, 'Bring\nthe card');
      events
        ..remove(key)
        ..remove(named('Trip').single.key!);
      await hub.sync();
      expect(icloud.files, hasLength(2));
      expect(events.all, hasLength(4));
    });

    test('an edit of an event that is gone is dropped', () async {
      await connect();
      edit(named('Trip').single, title: 'Holiday');
      icloud.remove('trip.ics');
      await hub.sync();
      expect(hub.errorOf('icloud'), isNull);
      expect(events.all, hasLength(4));
      expect(icloud.count('PUT'), 0);
    });

    test('a forgotten token reads everything again', () async {
      await connect();
      icloud
        ..remove('trip.ics')
        ..remembers = 99;
      await hub.sync();
      expect(hub.errorOf('icloud'), isNull);
      expect(events.all, hasLength(4));
    });

    test('an invitation can only be changed by who sent it', () async {
      icloud
        ..put('mine.ics', [
          'UID:m\nSUMMARY:Mine\nDTSTART:20261226T100000\n'
              'ORGANIZER;EMAIL=${FakeICloud.user}:/123/principal/',
        ])
        ..put('theirs.ics', [
          'UID:t\nSUMMARY:Theirs\nDTSTART:20261226T100000\n'
              'ORGANIZER:mailto:alex@example.com',
        ]);
      await connect();
      expect(named('Mine').single.writable, isTrue);
      expect(named('Theirs').single.writable, isFalse);
    });

    test('only shown, repeating events and changes are there too', () async {
      await connect();
      await hub.setImport('icloud', false);
      expect(events.all, isEmpty);
      expect(hub.eventsOn(DateTime(2026, 12, 22)).map((e) => e.title), [
        'Team',
        'Call, Sam',
      ]);
      final read = icloud.read;
      icloud.remove('call.ics');
      await hub.reload();
      expect(hub.eventsOn(DateTime(2026, 12, 22)).single.title, 'Team');
      expect(icloud.read, read);
    });

    test('tasks go into a calendar of their own and back', () async {
      await connect();
      final id = store.addTask(content: 'Report');
      store.reschedule(id, DateTime(2026, 12, 24, 11), withTime: true);
      await hub.setMirror('icloud', true);
      expect(hub.errorOf('icloud'), isNull);
      expect(icloud.calendars.values.last.name, 'Cadence');
      final path = icloud.files.keys.last;
      final file = path.split('/').last;
      final calendar = path.split('/').reversed.elementAt(1);
      expect(icloud.text(file, calendar), contains('SUMMARY:Report'));
      // The entry is no event of its own.
      expect(named('Report'), isEmpty);
      await hub.sync();
      expect(icloud.count('PUT'), 1);

      icloud.replace(path, 'SUMMARY:Report', 'SUMMARY:Final report');
      await hub.sync();
      expect(store.task(id)!.title, 'Final report');
      store.completeTask(id);
      await hub.sync();
      expect(icloud.files.keys, isNot(contains(path)));
    });
  });

  group('with the iPhone connected too', () {
    setUp(() async {
      device
        ..calendarList.addAll(const [
          CalendarInfo(id: 'H', name: 'Home', color: 1, account: 'iCloud'),
          CalendarInfo(id: 'Q', name: 'Quiet', color: 1, account: 'iCloud'),
          CalendarInfo(id: 'C', name: 'Cadence', color: 1, account: 'iCloud'),
          CalendarInfo(id: 'S', name: 'Holidays', color: 1, account: 'iCloud'),
          CalendarInfo(id: 'O', name: 'Home', color: 1, account: 'Outlook'),
        ])
        ..add(
          'H',
          'Call, Sam',
          DateTime(2026, 12, 22, 10),
          DateTime(2026, 12, 22, 10, 30),
        )
        // As the iPhone words it, and gone from iCloud since.
        ..add('H', 'Old', DateTime(2026, 12, 20), DateTime(2026, 12, 20, 1))
        ..add('S', 'Christmas', DateTime(2026, 12, 25), DateTime(2026, 12, 26))
        ..add('O', 'Review', DateTime(2026, 12, 23), DateTime(2026, 12, 24));
      icloud
        ..addCalendar('quiet', 'Quiet')
        ..addCalendar('cadence', 'Cadence')
        ..put('q.ics', [
          'UID:q\nSUMMARY:Quiet thing\nDTSTART:20261222T100000',
        ], calendar: 'quiet');
      await hub.connectDevice();
      await hub.setImport('apple', true);
      await hub.setShown('apple', 'Q', false);
      expect(events.all, hasLength(4));
    });

    test('nothing shows up twice, and reminders stay', () async {
      final old = named('Call, Sam').single;
      events.addReminder(old.key!, old, const ReminderSpec.before(10));
      await connect();
      expect(named('Call, Sam'), hasLength(1));
      final call = named('Call, Sam').single;
      expect(events.sourceOf(call.key!), 'icloud');
      expect(events.remindersOf(call.key!), hasLength(1));
      expect(named('Old'), isEmpty);
      // What was switched off stays off, and other accounts stay.
      expect(named('Quiet thing'), isEmpty);
      expect(hub.calendarsOf('apple').map((c) => c.id), ['S', 'O']);
      expect(named('Christmas'), hasLength(1));
      expect(named('Review'), hasLength(1));

      // Also after the next launch without a connection.
      hub = open();
      await hub.start();
      await hub.sync();
      expect(named('Call, Sam'), hasLength(1));

      // Without the direct way the iPhone has them all again.
      await hub.disconnect('icloud');
      await hub.sync();
      expect(hub.calendarsOf('apple'), hasLength(5));
      expect(named('Call, Sam'), hasLength(1));
      expect(events.sourceOf(named('Call, Sam').single.key!), 'apple');
      expect(events.remindersOf(named('Call, Sam').single.key!), hasLength(1));
      expect(secrets.values[Secret.icloud], isNull);
    });

    test('the same goes for events that are only shown', () async {
      await hub.setImport('apple', false);
      device.add(
        'H',
        'Gym ',
        DateTime(2026, 12, 23, 7),
        DateTime(2026, 12, 23, 8),
      );
      icloud.put('g.ics', [
        'UID:g\nSUMMARY:Gym \nDTSTART:20261223T070000\nDTEND:20261223T080000',
      ]);
      await hub.reload();
      CalendarEvent gym() => hub
          .eventsOn(DateTime(2026, 12, 23))
          .singleWhere((e) => e.title == 'Gym ');
      events.addReminder(
        hub.keyOf(gym())!,
        gym(),
        const ReminderSpec.before(10),
      );
      await connect();
      expect(hub.keyOf(gym()), startsWith('icloud/'));
      expect(events.remindersOf(hub.keyOf(gym())!), hasLength(1));
      expect(events.reminded, hasLength(1));
      expect(
        events.all.where((e) => events.sourceOf(e.key!) == 'apple'),
        isEmpty,
      );
    });

    test('new events go to the same calendar as before', () async {
      await hub.setShown('apple', 'Q', true);
      hub.setHome(hub.homes.firstWhere((h) => h.calendar.id == 'Q'));
      await connect();
      expect(hub.home!.source, 'icloud');
      expect(hub.home!.calendar.name, 'Quiet');
    });

    test('the calendar with the tasks goes along', () async {
      final id = store.addTask(content: 'Report');
      store.reschedule(id, DateTime(2026, 12, 24, 11), withTime: true);
      await hub.setMirror('apple', true);
      expect(device.stored.last.title, 'Report');
      // The same entry, as iCloud has it.
      icloud.put('r.ics', [
        'UID:r\nSUMMARY:Report\nDTSTART:20261224T110000\n'
            'DTEND:20261224T113000\nDESCRIPTION:${device.stored.last.notes}',
      ], calendar: 'cadence');
      await connect();
      expect(hub.mirrors('apple'), isFalse);
      expect(hub.mirrors('icloud'), isTrue);
      expect(store.tasks, hasLength(1));
      expect(icloud.count('PUT'), 0);
      store.updateTask(id, {'content': 'Final report'});
      await hub.sync();
      expect(icloud.text('r.ics', 'cadence'), contains('SUMMARY:Final report'));
    });

    test('one-way sync stays one way', () async {
      hub.setOneWay('apple', true);
      edit(named('Call, Sam').single, title: 'Call Alex');
      await hub.sync();
      await connect();
      expect(hub.oneWay('icloud'), isTrue);
      events.remove(named('Trip').single.key!);
      await hub.sync();
      expect(icloud.count('PUT') + icloud.count('DELETE'), 0);
      // The user's own version is not lost.
      expect(named('Call Alex'), hasLength(1));
    });

    test('Notion keeps one row for each event', () async {
      final fake = FakeNotion();
      final notion = NotionLink(
        store,
        MemorySecrets(),
        events,
        hub,
        open: (token) =>
            NotionApi(token, client: fake.client, pause: Duration.zero),
      );
      await notion.connect('t');
      await notion.choose(const NotionSource('ds', 'Tasks'));
      await notion.sync();
      while (notion.isBusy) {
        await Future<void>.delayed(Duration.zero);
      }
      final row = fake.named('Call, Sam');
      expect(fake.pages, hasLength(4));
      await connect();
      await notion.sync();
      expect(notion.error, isNull);
      expect(identical(fake.named('Call, Sam'), row), isTrue);
      expect(
        fake.pages.keys.where((id) => fake.title(id) == 'Call, Sam'),
        hasLength(1),
      );
      // An edit still reaches the same row.
      edit(named('Call, Sam').single, title: 'Call Alex');
      await notion.sync();
      expect(identical(fake.named('Call Alex'), row), isTrue);
    });
  });

  group('event files', () {
    const outlook =
        'BEGIN:VTIMEZONE\nTZID:Eastern Standard Time\nBEGIN:STANDARD\n'
        'DTSTART:16010101T020000\nTZOFFSETFROM:-0400\nTZOFFSETTO:-0500\n'
        'RRULE:FREQ=YEARLY;BYDAY=1SU;BYMONTH=11\nEND:STANDARD\n'
        'BEGIN:DAYLIGHT\nDTSTART:16010101T020000\nTZOFFSETFROM:-0500\n'
        'TZOFFSETTO:-0400\nRRULE:FREQ=YEARLY;BYDAY=2SU;BYMONTH=3\n'
        'END:DAYLIGHT\nEND:VTIMEZONE\n';
    EventFile file(String event, [String zones = '']) => EventFile.parse(
      'BEGIN:VCALENDAR\n${zones}BEGIN:VEVENT\nUID:a\n$event\nEND:VEVENT\n'
      'END:VCALENDAR',
    )!;
    List<String> starts(EventFile f) => [
      for (final o in f.until(DateTime(2027, 6)))
        o.allDay ? isoDate(o.start) : o.start.toUtc().toIso8601String(),
    ];

    test('a repeat keeps its hour when the clocks change', () {
      for (final (zone, described) in [
        ('America/New_York', ''),
        ('Eastern Standard Time', outlook),
      ]) {
        final f = file(
          'DTSTART;TZID=$zone:20261025T093000\n'
          'DTEND;TZID=$zone:20261025T103000\n'
          'RRULE:FREQ=WEEKLY;UNTIL=20261108T143000Z\n'
          'EXDATE:20261101T143000Z\nRDATE;TZID=$zone:20270401T093000',
          described,
        );
        expect(starts(f), [
          '2026-10-25T13:30:00.000Z',
          '2027-04-01T13:30:00.000Z',
          '2026-11-08T14:30:00.000Z',
        ], reason: zone);

        // Moving one keeps it in its zone.
        final o = f.until(DateTime(2027)).last;
        final at = DateTime.utc(2026, 11, 9, 20).toLocal();
        f.write((
          title: 'Moved',
          start: at,
          end: at.add(const Duration(hours: 1)),
          allDay: false,
          notes: '',
        ), stamp: o.stamp);
        expect('${f.file}', contains('DTSTART;TZID=$zone:20261109T150000'));
        expect(
          '${f.file}',
          contains('RECURRENCE-ID;TZID=$zone:20261108T093000'),
        );
        expect(starts(f).first, '2026-11-09T20:00:00.000Z');
        expect(starts(f), hasLength(3));
      }
    });

    test('whole days', () {
      final f = file(
        'DTSTART;VALUE=DATE:20270101\nDURATION:P2D\n'
        'RRULE:FREQ=DAILY;INTERVAL=7;UNTIL=20270115\n'
        'EXDATE;VALUE=DATE:20270108',
      );
      expect(starts(f), ['2027-01-01', '2027-01-15']);
      expect(f.until(DateTime(2028)).first.end, DateTime(2027, 1, 2));
      expect(f.removeRepeat('20270101'), isTrue);
      expect(f.isEmpty, isFalse);
      expect(f.removeRepeat('20270101'), isFalse);
      expect(f.removeRepeat('20270115'), isTrue);
      expect(f.isEmpty, isTrue);
    });

    test('called off, unreadable or without a start', () {
      expect(
        starts(file('DTSTART:20270101T100000\nSTATUS:CANCELLED')),
        isEmpty,
      );
      expect(starts(file('SUMMARY:No date')), isEmpty);
      expect(EventFile.parse('<html>'), isNull);
    });
  });
}
