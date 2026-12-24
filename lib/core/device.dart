import 'package:flutter/foundation.dart';

/// Where the app runs and what that system offers.
abstract final class Device {
  static const isWeb = kIsWeb;

  static bool _is(TargetPlatform platform) =>
      !kIsWeb && defaultTargetPlatform == platform;

  static bool get isIPhone => _is(TargetPlatform.iOS);
  static bool get isAndroid => _is(TargetPlatform.android);
  static bool get isMac => _is(TargetPlatform.macOS);

  /// The system's own calendars, with every account signed in there.
  static bool get hasCalendars => isIPhone || isAndroid;
  static bool get hasNotices => isIPhone || isAndroid || isMac;
  static bool get hasPlaceReminders => isIPhone;

  /// Can hide the app's content in the list of open apps.
  static bool get hasCover => isIPhone || isAndroid;

  /// Android never copies the app's data into a backup.
  static bool get asksAboutBackups => isIPhone;

  /// Google can return to an address the user's own client ID decides. Android
  /// must know that address when the app is built, and browsers have none.
  static bool get takesGoogleClient => isIPhone || isMac;
  static bool get hasGoogle => hasCalendars || takesGoogleClient;

  /// iCloud refuses connections from web pages.
  static bool get hasICloud => !isWeb;

  static String get calendars =>
      isAndroid ? 'Calendars on this phone' : 'Apple Calendar';

  /// Where the system keeps its own calendar accounts.
  static String get accountSettings => isAndroid
      ? 'Open the Settings app, then Passwords & accounts, Add account, Google.'
      : 'Open the Settings app, then Apps, Calendar, Calendar Accounts, Add '
            'Account, Google.';
}

/// What to call the thing in the user's hands.
final deviceName = kIsWeb
    ? 'browser'
    : switch (defaultTargetPlatform) {
        TargetPlatform.iOS => 'iPhone',
        TargetPlatform.macOS => 'Mac',
        TargetPlatform.android => 'phone',
        _ => 'device',
      };
