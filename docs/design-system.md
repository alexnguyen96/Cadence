# Cadence design system

Rules for changes to the interface on iPhone, Android, Mac and the web. When a
shared rule changes, update this document together with the theme and
components.

## Sources in code

| Purpose | Source |
|---|---|
| Palette, accents, typography, motion | [theme.dart](../lib/ui/common/theme.dart) |
| Shared components and sheets | [kit.dart](../lib/ui/common/kit.dart) |
| E-ink mode | [paper.dart](../lib/ui/common/paper.dart) |
| Tab bar and wide layout | [shell.dart](../lib/ui/shell.dart) |
| Task rows and swipe actions | [task_row.dart](../lib/ui/tasks/task_row.dart) |
| Calendar | [calendar/](../lib/ui/calendar) |

Make shared changes there instead of copying values into screens. Start with an
existing component before writing a new one.

## Direction

iPhone portrait and touch come first, except on Android, where the e-ink mode
below does. Near-white or near-black surfaces, one brick accent, thin line
drawings, and large headings carry the design. There are no gradients, glows, or
card shadows.

The look follows the "Todoist Application Redesign" concept by Unflip. The
illustrations are original. [illustrations.py](../tool/illustrations.py) generates
them and the icon.

## Icon

A thick tick on a black tile that runs off the upper right edge, with two copies
behind it that fade like an echo. The idea follows "ToDo - App Icon" by Aura; the
drawing is our own. It is black, white and grey everywhere, in the colors of the
dark theme (`canvas`, `ink`, `faint`, `line`), and in pure greys on Android and
for the tinted iOS version. It has no gradient and no accent. Notifications show
the tick alone. `illustrations.py` draws every size.

## Color, typography and geometry

Outside of e-ink, priority colors are fixed in every theme. The user can change
only the accent. Project colors appear on icons, bars and thin edges, not on
text. Increase Contrast raises `faint` and `line` to `body`.

In light mode every text color has a contrast of at least 4.5:1 on each
background. Make something quieter with `body`, never by making text transparent.

The font is Avenir Next, which ships with iOS and macOS. Android and the web use
Roboto. Headings are two-tone: the first words in `ink`, the last in `faint`,
through `TwoTone`. The light half must never carry meaning that is missing
elsewhere.

Avenir Next is slim, so on Apple devices light and regular text is one weight
heavier in light mode. Every style used in a component theme names the font
itself; otherwise iOS shows its own there. Text is at least 11 px, except inside
the cells of the month.

Content is square, controls are round. Cards are square-cornered with a hairline
outline, and `LineCard` adds a 2.5 px `ink` rule at the bottom; segmented tabs
and the split between calendar and day list use the same rule. Block buttons,
chips and text fields have a 10 px radius (`Corners.large`); icon buttons, text
buttons and icon tiles 8 px (`Corners.small`). A card without the rule is a
control and gets 10 px. Sheets use a 12 px top radius.

## Components

### Buttons and actions

Buttons follow Todoist's own. The main button is filled with `ink`; the second
choice is `BlockButton(quiet: true)`, a grey fill without an outline, which
gains one under Increase Contrast. Chips (`Pick`) keep a hairline outline.

While held, a button changes its fill and shrinks to 97% with a slight spring
back (`PressBox`, or `PressScale` for buttons styled by the theme). With Reduce
Motion only the fill changes.

One filled `BlockButton` per screen or sheet; lesser actions use `PlusAction` in
the accent. Menus are sheets from `showActions`, not popups. Sheets open above
the tab bar, and a page behind one does not make room for the sheet's keyboard
(`Shell`). A swipe only reveals actions, never runs one. Destructive changes
offer Undo, or ask first when Undo is impossible. The message after completing
or deleting a task is set in a regular weight and the task's name in semibold,
like the label of a `PlusAction`. A message with a name stays on one line: a long
name ends in an ellipsis, and what follows it stays readable.

### Lists that can be arranged

Holding a row picks it up. A project takes the ones inside it along, which are
folded away meanwhile, and moving it 24 px to the side puts it one level in or
out (`dropInTree`). What can be folded has a chevron, up while it is open and
down while it is folded, with a spoken label.

### Selecting several

A button in the bar of Today and of every project starts picking tasks, with
none picked yet. The bulk actions at the bottom stay disabled until one is, and
closing a sheet without a choice keeps the tasks selected. Sub-tasks go along
with a selected parent.

### Marks of services

Where a service is chosen or connected, its own mark stands in place of an icon
(`Brand`, [assets/brands](../assets/brands)), in its own color and always beside
its name. A server of the user's own has an ordinary icon.

A sign-in that needs something from the service first says how to get it in
numbered steps, with a button below that opens the page.

### Tab bar

The hairline above the tabs rises over the add button in one smooth curve
(`BarEdge`). Its distance from the button equals the 12 px between the line and
the tab symbols; change both together. The rise lies over the page and takes no
height from it, so nothing at the bottom middle of a page may depend on the last
10 px.

### Wide windows

From 720 px on, the tabs move from the bottom to a column on the left with the
add button on top. Lists stay 760 px wide at most and sheets 600 px; calendars
and boards use all the space. Q adds a task, / searches, and Command or Control
with 1 to 4 changes the tab. Every swipe action is also in the menu a right
click opens.

### Quick Add

The spacing follows Todoist's iPhone sheet: 16 px margins, a 17 px title with
the 14 px description directly below, then one scrolling row of chips with 8 px
between them, a hairline, and the project beside a round send button. Chips here
are `compact`: 34 px high with a radius of 8 px, inside a 44 px touch area. An
empty chip is grey and named after its property. Once typed or picked, it shows
the value with a colored icon and a cross to clear it; dates also color their
text. Do not repeat those values elsewhere in the sheet.

Words that were understood are marked in the title, in a color for what they
mean and on a pale tone of it: dates and lengths green, or `danger` when
overdue, priorities in their own color, projects, sections and labels in theirs,
and reminders, deadlines and people in the colors of `Marks`. The chip has the
same color. This is the one place where a project color appears on text, so it
goes through `readable`, which darkens or lightens it to a contrast of 4.5:1. On
e-ink the words are underlined.

Clearing a typed date leaves its words in the title as plain text. Written again
they count again, until the third time a date was cleared for the same task
(`PlainWords`).

The title in a task's sheet works the same way and shares the code
([words.dart](../lib/ui/tasks/words.dart)). Words the title was saved with stay
plain; only what is typed afterwards counts. Its chips stand in one row below the
title until the field is left, which applies them.

### Calendar

Events from calendars are filled with a pale tone of their color and have a
solid left edge. Tasks have the same edge in their project color and neither a
fill nor an outline: among the hours the edge is as long as the task takes, and
the words float beside the middle of it. Future repeats are faded and cannot be
dragged. Holding picks up a task, which snaps to 15 minutes. Dropping a task in
the all-day row removes its time. Events change length by the handle at their
lower edge, in steps of 15 minutes; tasks have none.

Tasks at the same time stand side by side while each has 36 px. With less they
become one edge with their number, as long as the longest of them (`stackDay`),
and a tap lists them. The edge has the project's color when they share one, that
of priority 1 when one of them has it, and `ink` otherwise. Tasks that only
overlap may be two in a narrow day before this happens. Events never join.

The colored edges are 3 px wide (`barWidth`) and begin exactly where the grey
line of their day begins, among the hours and in the all-day row.

Every view names the days it shows. The day view has one line above the hours
with the date in a circle, filled for today, "Yesterday", "Today" or "Tomorrow"
beside it where that applies, and the full day in two tones at the right, such as
"Wednesday 23 December". It belongs to the page, so it moves with a swipe.

The all-day row is as high as its tasks and events, with 3 px above and below
them. This is an exception to the 44 px minimum for touch targets, because a
taller row leaves a gap over the rule that closes it. Without any on the page
only this rule in `ink` is left, as the line between the days and the hours.
During a swipe the height follows the finger from one page's to the next
(`allDayHeightAt`), so the row slides up behind the days or back down. It lies
over the hours, which must not move with it. With Reduce Motion the height
changes at once. On e-ink it does too, and the hours begin below the row. While a
task is held over a page without the row, an empty one appears to drop it on.

In the list, the strip of days and the days below move together
([agenda.dart](../lib/ui/calendar/agenda.dart)): the strip glides freely, stops
at a whole day, and its first day is the one at the top of the list. While the
list scrolls, the strip moves on only over the last 64 px of a day. When one of
them takes over, the other must not jump. With Reduce Motion and on e-ink the
strip changes by whole days.

### Charts

One series in `ink`, bars at most 24 px wide with a 4 px rounded end and a
square baseline, and hairline grid lines. A tap shows the exact value, and every
bar has a spoken label. Values and labels use text colors.

## States and accessibility

- Touch targets are at least 44 px, also where the visible control is smaller.
- Show pressed, selected, disabled, loading, error and keyboard focus states
  where they apply. Style empty and error screens like filled ones.
- Work that takes minutes shows how far it is and what happens when the user
  leaves. An error disappears as soon as the next attempt starts.
- Never communicate a state by color alone; add text, an icon or semantics.
- Actions that only show an icon need a spoken label.
- Everything a swipe or a long press offers must also be reachable without it.
- Text grows with the system's text size. On narrow screens wrap or scroll; do
  not shrink text or touch targets to make something fit.

## Motion

Use `Motion.curve` (`easeOutCubic`) and always pass durations through
`Motion.of(context, …)`.

| Event | Duration |
|---|---|
| Press | `Motion.press`, 120 ms |
| Selection, menus, changes of state | `Motion.state`, 180 ms |
| Panels, pages and gliding to a day | `Motion.move`, 240 ms |

- During a drag, the element follows the finger without delay. Saving data and
  the timer never wait for an animation.
- Tie effects to events, not to rebuilds or synced data.
- With Reduce Motion, show the final state at once and keep confirmations,
  actions and Undo.

## E-ink

On Android the app starts in a mode for e-ink screens (`Paper.isOn`). **Glass
screen** in the settings returns to the design above; other systems never use
this mode. It changes these rules:

- `Palette.paper` is black on white with three helper greys on levels a 16-level
  panel can show. There is no dark theme and no accent. Colors a user or a
  service chose go through `shade` and become black.
- Nothing may depend on color. The check ring shows the priority as a number,
  overdue dates are heavy with a warning sign, and future repeats are slanted
  instead of faded.
- Nothing moves. `CadenceBinding` ends every framework animation at once,
  `Motion.of` returns zero, the cursor does not blink, and `Busy` shows an
  hourglass instead of a spinner. Use `Busy` for all waiting states.
- Lists do not scroll. A swipe, a page button or, if wanted, a volume key turns
  one page with 12% overlap, and a bar at the edge shows the place.
  `PaperScroll` gives this to every list. Pulling to refresh becomes a button.
- A tap has no pressed state; its result is the answer. Sheets have a black
  outline and no dimmed page behind them.
- The focus timer counts in minutes, so the screen refreshes once in each.
- Text below 16 px is one pixel larger, and every weight below semibold is one
  step heavier.

## Privacy

Everything that hides or locks text is optional, off by default and switched in
[privacy_screen.dart](../lib/ui/settings/privacy_screen.dart). Before something
is locked, say what stays readable and what is lost with the key. Text that
cannot be opened shows a lock and a short explanation, never the encrypted
letters. `LockGate` covers the whole app, including sheets.

## State and dependencies

Screens read the store through `context.store` and services through
`context.app`. They use `ChangeNotifier`, without a state management or
component package. A new dependency needs a concrete missing behavior, not a
styling preference.

## Validation

For styling work, the agent formats changed Dart files, runs static analysis,
and runs targeted unit tests using the Flutter version pinned in `.fvmrc`:

```sh
dart format <changed-files>
flutter analyze --no-pub
flutter test --no-pub <relevant-unit-test-files>
```

Test changed logic, such as snapping, linked scrolling, e-ink paging and Reduce
Motion. Reuse existing tests. Do not add tests that only repeat constants or a
separate architecture solely for testability.

The user performs visual and manual checks. Widget, golden, integration, and
end-to-end tests, builds, app launches, browser checks, emulators, and profiling
are outside the agent's default styling scope unless the user requests them
separately. Passing analysis or unit tests does not establish visual quality.
