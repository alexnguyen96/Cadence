# Cadence

An iPhone app that combines Todoist tasks, Pomodoro focus and a calendar. Tasks
live in your own Todoist account, on a CalDAV server you choose, or only on the
phone. Cadence is based on Pomodoist and licensed under AGPL-3.0-only.

Not created by, affiliated with, or supported by Doist.

## What it does

- **Tasks:** projects, sub-projects, sections, sub-tasks, labels, filters,
  priorities, deadlines, durations, reminders, comments, files, sharing, list,
  board and calendar layouts, bulk edits, undo and CSV templates.
- **Quick Add:** Todoist's typed syntax, understood on the phone.
- **Calendar:** month, week, three-day, day and list views, with drag to
  reschedule and resize, and a tray of unscheduled tasks.
- **Focus:** presets, strict sessions, estimates, distractions, sounds, reports,
  goals and achievements.
- **More:** habits, status board, priority matrix, timeline and history.
- **Connections:** Nextcloud, Tasks.org and other CalDAV services, Google
  Calendar and Google Tasks, Apple Calendar, and Notion.
- **Privacy:** optional encryption with your own key, app lock, hidden
  notifications, and no analytics.

### Quick Add

| Type | Meaning |
|---|---|
| `tomorrow 5pm`, `every other fri`, `every! 3 days` | Date, time and repeats |
| `for 45min` | Duration |
| `{march 3}` | Deadline |
| `p1` to `p4` | Priority |
| `#Work /Admin` | Project and section |
| `@email` | Label |
| `+Sam` | Person in a shared project |
| `!30 min before` | Reminder |
| `3p` | Focus estimate, three rounds |

Buttons below the text show what was understood, and set the same things by
hand. Their cross clears a value; a date or name you typed stays in the title as
plain text. Several lines become several tasks.

## Where data is stored

Changes are saved on the phone first and sent to Todoist when it is reachable.
Anything your Todoist plan does not store stays on the phone and is marked
"On this iPhone". It does not appear in other Todoist apps.

| Data | Location |
|---|---|
| Tasks, projects, sections, labels, filters, comments | Todoist |
| Deadlines, durations and timed reminders the plan rejects | iPhone |
| Projects and filters above the plan limit | iPhone; their tasks go to the Todoist Inbox |
| Focus sessions, estimates, habits, status, blockers, view options | iPhone |
| Events brought in from calendars | iPhone and their calendar |
| Sign-ins and your privacy key | iOS Keychain |

Without an account, everything is on the iPhone. Use **Settings, Export a
backup** before deleting the app or signing out.

## Privacy

Cadence has no server, analytics or ads. It only contacts the services you
connect. Everything below is optional and off at first, under **Settings,
Privacy**.

**Lock with your key.** Cadence creates a key on the phone and shows it once as a
recovery code. With it, text is encrypted (AES-256-GCM) before it is sent, and
only devices with the code can read it. Todoist, Notion, CalDAV servers and
exported backups are switched separately.

| Service | Hidden | Still readable |
|---|---|---|
| Todoist | Task titles, descriptions, comments, project and section names | Dates, repeats, priorities, labels, filters, files, shared projects, when you did what |
| Notion | Titles, projects, labels, calendar names | Dates, priority, Done, task or event |
| CalDAV | Titles, notes, labels, list names | Dates, repeats, priority, done |
| Google and Apple Calendar | Titles, with **Only write "Busy"** | Times |

- **Losing the recovery code loses the text.** Nobody can restore it.
- Other apps on the same account, including Todoist's own, only show 🔒. Their
  search, emails and integrations cannot use the text.
- Todoist may keep older readable copies in its activity log and backups. Locking
  protects best in a new account.
- Todoist itself offers no end-to-end encryption, so this works around it: labels
  and dates must stay readable for Todoist's filters and repeats.

**On the iPhone.** Face ID or passcode before tasks are shown, a cover in the app
switcher, notifications without titles, and keeping the data out of iCloud and
computer backups.

**Without Todoist.** Choose **Use without an account** on the first screen. Quick
Add works the same, because it runs on the phone. Connect a CalDAV server to have
the tasks on other devices. Signing in to Todoist later moves them there.

## Get an IPA without a Mac

iOS apps can only be compiled with Xcode on macOS. The
[Cadence iOS workflow](../../.github/workflows/cadence-ios.yml) does this on a
GitHub-hosted Mac.

1. Push this repository to a GitHub repository you own, with Actions enabled.
2. Open **Actions, Cadence iOS** and wait for the run, or choose
   **Run workflow**.
3. Download the `Cadence-unsigned-ipa` artifact and unzip it.
4. Install `Cadence-unsigned.ipa` with Sideloadly or AltStore, which sign it with
   your Apple ID.
5. On the iPhone, trust the certificate under **Settings, General, VPN & Device
   Management**, and turn on **Developer Mode** under **Privacy & Security**.

With a free Apple ID the app stops opening after 7 days until it is installed
again. Installing over the existing app keeps its data. The build needs no
signing secrets and uses no paid entitlements.

With a Mac, open `ios/Runner.xcworkspace`, choose your team under **Signing &
Capabilities**, and run.

## Connect services

**Todoist.** Choose **Continue with Todoist**, sign in on Todoist's page and
allow **Full access**. Read-only access is not enough. Cadence never sees your
password. To end its access, sign out and remove Cadence under **Settings,
Integrations** in Todoist.

If that page does not work, choose **Use an API token instead** and paste the
token from [Todoist, Settings, Integrations,
Developer](https://app.todoist.com/app/settings/integrations/developer). It gives
full access to the account, so treat it like a password.

**Nextcloud, Tasks.org and other CalDAV services.** Under **Settings, Connected
apps**, choose a service. Each project becomes a task list and each list a
project.

| Service | Sign in with |
|---|---|
| Nextcloud (needs its Tasks app or any calendar) | Your server's own login page |
| Tasks.org | An app password from [tasks.org](https://tasks.org/docs/app_passwords/); needs their subscription |
| mailbox.org, Posteo | Address and password |
| Fastmail, Infomaniak | An app password |
| Vikunja | A CalDAV token |
| Radicale, Baïkal, Synology and others | Server address, name and password |

Titles, notes, dates, repeats, priority, labels, sub-tasks and completion sync
both ways. Comments, files and deadlines do not. Cadence can use Todoist and one
CalDAV service at once, which keeps a full copy of your tasks on that server.
Proton and Tuta offer no way to sync tasks.

**Google Calendar.** Two ways:

- *Account from Settings.* Add the account under iOS **Settings, Apps, Calendar,
  Calendar Accounts**, then choose it in Cadence. Nothing to set up, but without
  Google Tasks.
- *Sign in with Google.* Also brings in Google Tasks. Google only allows this for
  registered apps, so the build needs a client ID once:

  1. Create a project in the [Google Cloud
     console](https://console.cloud.google.com/) and enable the **Google Calendar
     API** and the **Google Tasks API**.
  2. Set up the consent screen for **External** users, then choose **Publish
     app**. While it is in *Testing*, Google ends every sign-in after 7 days.
     Without a review by Google, its page shows a warning first; choose
     **Advanced** to continue.
  3. Create an OAuth client of type **iOS** with the bundle ID
     `dev.cadence.cadence`.
  4. Add it to your GitHub repository under **Settings, Secrets and variables,
     Actions, Variables** as `GOOGLE_CLIENT_ID` and run the workflow again. Or
     paste it into Cadence under **Use my client ID**. It is not a secret.

After connecting, Cadence brings in all past events, those of the next two years,
and open Google Tasks, and syncs changes both ways. Your own tasks go to a calendar named Cadence. After
disconnecting, everything stays in Cadence and can still be edited there. **Delete
Google Calendar data** removes it from Cadence at any time and leaves Google's
copy alone.

**Apple Calendar.** Allow full access when asked. This covers every account added
in iOS Settings, such as iCloud and Outlook, and works like Google Calendar.

**Notion.** Create an internal integration at
[notion.so/profile/integrations](https://www.notion.so/profile/integrations) with
permission to read, insert and update content. Open the database in Notion, add
the integration under **Connections**, then paste the token into Cadence and
choose the database. Tasks and the events kept in Cadence become rows, told apart
by the **Kind** column. Repeating events get rows from 30 days back to 60 days
ahead.

If both sides changed the same item, the version in Cadence wins. CalDAV and
Google Tasks combine changes to different details, such as a new date here and a
new title there.

## Development

Uses the Flutter version pinned in [.fvmrc](../../.fvmrc). Run in `apps/cadence`:

```sh
flutter pub get
flutter analyze
flutter test
```

Each installation registers itself with Todoist (OAuth dynamic client
registration with PKCE), so there is no client ID or secret to configure. Todoist
returns to `cadence://callback`. Its documentation asks for an HTTPS address, but
its server accepts this one (checked in December 2026).

The live tests create and delete tasks in real accounts. They are skipped unless
an account is given:

```sh
TODOIST_TOKEN_FILE=/path/to/token flutter test test/live
CALDAV_URL=http://localhost:5232 CALDAV_USER=test CALDAV_PASSWORD=test \
  flutter test test/live
```

| Folder | Contents |
|---|---|
| `lib/core` | Dates, recurrence, Quick Add, filters, models, encryption |
| `lib/data` | Todoist sign-in and API, offline store and change queue |
| `lib/focus` | Timer, sessions, habits |
| `lib/integrations` | CalDAV, Google, Apple and Notion sync |
| `lib/services` | Notifications, sounds, CSV, Keychain, app lock |
| `lib/ui` | Theme, components, screens |

The [Cadence section](../../docs/design-system.md#cadence) of the design system
holds the interface rules. `tool/illustrations.py` generates the artwork and app
icon.
