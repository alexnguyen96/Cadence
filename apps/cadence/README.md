# Cadence

An iPhone app that combines Todoist tasks, Pomodoro focus and a calendar. Tasks
live in your own Todoist account, so there is no server to run. Cadence is based
on Pomodoist and licensed under AGPL-3.0-only.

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
- **Connections:** Apple Calendar, Google Calendar and Notion.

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
| Todoist, Google and Notion sign-ins | iOS Keychain |

Use **Settings, Export a backup** before deleting the app or signing out.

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

**Apple Calendar.** Allow full access when asked. This also covers Google and
Outlook accounts added in iOS Settings, which is the simplest way to see them.

**Google Calendar, directly.** Needs your own client ID:

1. Create a project in the [Google Cloud console](https://console.cloud.google.com/)
   and enable the Google Calendar API.
2. Set up the OAuth consent screen and add yourself as a test user. Google ends
   the sign-in of apps in *Testing* after 7 days; publish the app to avoid that.
3. Create an OAuth client of type **iOS** with the bundle ID
   `dev.cadence.cadence`, and paste its client ID into Cadence.

**Notion.** Create an internal integration at
[notion.so/profile/integrations](https://www.notion.so/profile/integrations) with
permission to read, insert and update content. Open the database in Notion, add
the integration under **Connections**, then paste the token into Cadence and
choose the database.

Both calendars get a calendar named Cadence for tasks. Your other calendars are
only read. If the same item changed on both sides, the Todoist version wins.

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

The live test creates and deletes tasks in a real account. It is skipped unless
a file containing a token is given:

```sh
TODOIST_TOKEN_FILE=/path/to/token flutter test test/live
```

| Folder | Contents |
|---|---|
| `lib/core` | Dates, recurrence, Quick Add, filters, models |
| `lib/data` | Todoist sign-in and API, offline store and change queue |
| `lib/focus` | Timer, sessions, habits |
| `lib/integrations` | Apple, Google and Notion sync |
| `lib/services` | Notifications, sounds, CSV, Keychain |
| `lib/ui` | Theme, components, screens |

The [Cadence section](../../docs/design-system.md#cadence) of the design system
holds the interface rules. `tool/illustrations.py` generates the artwork and app
icon.
