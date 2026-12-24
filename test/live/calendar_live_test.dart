@Tags(['live'])
library;

import 'dart:io';

import 'package:cadence/core/models.dart';
import 'package:cadence/integrations/calendar_bridge.dart';
import 'package:cadence/integrations/dav_client.dart';
import 'package:cadence/integrations/icloud_calendar.dart';
import 'package:flutter_test/flutter_test.dart';

/// Round trip of events against a real CalDAV server. It works in a calendar
/// of its own, which is not removed.
///
///   CALDAV_URL=https://caldav.icloud.com CALDAV_USER=you@icloud.com \
///     CALDAV_PASSWORD=app-specific-password \
///     flutter test test/live/calendar_live_test.dart
void main() {
  final env = Platform.environment;
  final url = env['CALDAV_URL'];

  test(
    'events travel both ways',
    () async {
      HttpOverrides.global = null;
      ICloudCalendar open() => ICloudCalendar(
        CalDavAccount(
          url: url!,
          user: env['CALDAV_USER']!,
          password: env['CALDAV_PASSWORD']!,
        ),
      );
      final now = DateTime.now();
      final day = addDays(dateOnly(now), 1);
      final phone = open();
      final mac = open();
      final calendar = await phone.createCalendar('Cadence test');
      expect((await mac.calendars()).map((c) => c.id), contains(calendar));
      var pull = await mac.pull(calendar, null, now);
      expect(pull.events, isEmpty);
      expect(pull.cursor, isNotNull);

      final id = await phone.create(calendar, (
        title: 'Lunch, with Sam; maybe',
        start: day.add(const Duration(hours: 12)),
        end: day.add(const Duration(hours: 13)),
        allDay: false,
        notes: 'Two\nlines 🧺',
      ));
      await phone.create(calendar, (
        title: 'Days off',
        start: day,
        end: addDays(day, 2),
        allDay: true,
        notes: '',
      ));
      pull = await mac.pull(calendar, pull.cursor, now);
      expect(pull.isFull, isFalse);
      final lunch = pull.events.firstWhere((e) => e.id == id);
      expect(lunch.title, 'Lunch, with Sam; maybe');
      expect(lunch.notes, 'Two\nlines 🧺');
      expect(lunch.start, day.add(const Duration(hours: 12)));
      final off = pull.events.firstWhere((e) => e.allDay);
      expect((off.start, off.end), (day, addDays(day, 2)));

      await mac.update(
        lunch,
        (
          title: 'Dinner',
          start: lunch.start.add(const Duration(hours: 7)),
          end: lunch.end.add(const Duration(hours: 8)),
          allDay: false,
          notes: 'not sent',
        ),
        only: {'title', 'time'},
      );
      final shown = await phone.events(day, addDays(day, 1), [calendar]);
      final dinner = shown.firstWhere((e) => e.id == id);
      expect(dinner.title, 'Dinner');
      expect(dinner.notes, lunch.notes);
      expect(dinner.end.difference(dinner.start).inHours, 2);

      await phone.delete(off);
      // Deleting it again is no error.
      await phone.delete(off);
      pull = await mac.pull(calendar, pull.cursor, now);
      expect(pull.gone, contains(off.id));
      expect(pull.events.map((e) => e.title), ['Dinner']);
      await expectLater(mac.update(off, off.draft), throwsA(isA<EventGone>()));

      // A token the server does not know leads to a full read.
      final again = await mac.pull(
        calendar,
        '${isoDate(addDays(now, 700))} http://radicale.org/ns/sync/nonsense',
        now,
      );
      expect(again.isFull, isTrue);
      expect(again.events, hasLength(1));

      // A repeating event, with one repeat changed and one deleted.
      final series = '$id-series.ics';
      final dav = DavClient(
        CalDavAccount(
          url: url!,
          user: env['CALDAV_USER']!,
          password: env['CALDAV_PASSWORD']!,
        ),
      );
      final first = isoDate(day).replaceAll('-', '');
      await dav.write(
        (await dav.home()).resolve(calendar).resolve(series),
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Cadence//Test//EN\r\n'
        'BEGIN:VEVENT\r\nUID:$id-series\r\nDTSTAMP:${first}T000000Z\r\n'
        'SUMMARY:Run\r\nDTSTART:${first}T060000Z\r\nDTEND:${first}T063000Z\r\n'
        'RRULE:FREQ=DAILY;COUNT=4\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n',
      );
      pull = await mac.pull(calendar, pull.cursor, now);
      final runs = pull.events..sort((a, b) => a.start.compareTo(b.start));
      expect(runs, hasLength(4));
      await phone.delete(runs[1]);
      await phone.update(runs[2], (
        title: 'Swim',
        start: runs[2].start,
        end: runs[2].end,
        allDay: false,
        notes: '',
      ));
      pull = await mac.pull(calendar, pull.cursor, now);
      expect(
        {for (final e in pull.events) e.start: e.title},
        {runs[0].start: 'Run', runs[2].start: 'Swim', runs[3].start: 'Run'},
      );
      for (final e in [runs[0], runs[2], runs[3]]) {
        await phone.delete(e);
      }
      pull = await mac.pull(calendar, pull.cursor, now);
      expect(pull.events, isEmpty);
      expect(pull.gone, contains(series));
      for (final d in [phone, mac]) {
        d.close();
      }
      dav.close();
    },
    skip: url == null ? 'Set CALDAV_URL to run this' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
