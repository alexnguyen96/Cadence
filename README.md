# Cadence

<img src="web/icons/Icon-512.png" alt="Two waves, one light and one dark, black where they meet" width="112">

Books, audiobooks and podcasts in one quiet app for iPhone, iPad, Android, Mac
and the browser. It looks and works like Apple's Books on iOS 15, and gets its
books from your own [BookOrbit](https://github.com/bookorbit/bookorbit) and
[Audiobookshelf](https://github.com/advplyr/audiobookshelf) servers. Licensed
under [AGPL-3.0-only](LICENSE).

## What it does

- **Everything your servers have.** Continue, up next in series, want to read,
  recently added, discover, read again and more, in **Home**, **Books** and
  **Audiobooks**. **Home** starts with the next episode, audiobook and book
  to go on with. Choose what each page shows, and in which order, under
  **Settings, Sections**. Your smart scopes and playlists are there too. **Show
  All** has every book, sorted as you like, with a series as one if you want that.
  Look at all servers together, at one, or at one of its libraries.
- **Your own tabs.** Put them in order, hide those you do not need, and leave out
  the names below the icons, under **Settings, Tabs**.
- **Search.** Books, audiobooks, podcasts and each of your servers have a section
  of their own. Open one to look only at titles, authors, narrators, series,
  genres, episodes and so on.
- **Player in one colour.** White, black, the colour of the cover, or whichever
  suits the light or dark appearance. A blurred cover is there too. Change it
  under **Settings, Player Colour**. Text stays easy to read on every cover. Scroll
  up in the player for the chapters. Tap a name to go to the episode, the podcast,
  the book or its author.
- **Reading.** Pages that curl under your finger, as in Books. Two pages side by
  side on wide screens, scrolling if you prefer, highlights and notes, bookmarks
  and search. Seven fonts come with the app, OpenDyslexic among them, next to those
  of your iPhone or Mac. Opens EPUB, PDF and CBZ, also from your device.
- **Listening.** Chapters, bookmarks, speed, a sleep timer for any time or until
  the end of a chapter, a history of places to get back to, skips from 5 to 60
  seconds, and controls on the lock screen and headphones.
- **Podcasts.** Any RSS feed, shows from Audiobookshelf, or your Pocket Casts
  account, with Up Next, transcripts and downloads. A transcript with several
  speakers looks like a chat, with what is said now in bold. Swipe an episode to
  put it at the top of Up Next. There, drag episodes into order, swipe them to the
  top or away, tap one for its details, or hold it to play it. **Choose** over the chapters says which of them play. Ads and
  sponsors can be passed over while playing; see [Podcasts](#podcasts).
- **Offline.** Downloads read and play without a connection, and places are sent
  when it is back. Clear podcasts, audiobooks or covers under **Settings,
  Downloads and Caches**.
- **Paper Mode.** Plain black on white without movement, for e-ink screens. Lists
  turn page by page, with the volume buttons too if you like. It is on from the
  start on Android; switch it off under **Settings, Paper Mode**.
- **Computers.** The web and Mac apps have a sidebar, a player along the bottom and
  keyboard shortcuts.

## Get the apps

The [Cadence workflow](.github/workflows/canto.yml) builds all of them on GitHub's
computers, so you need neither a Mac nor any tools.

1. Push this repository to a GitHub repository you own, with Actions enabled.
2. Open **Actions, Cadence** and wait for the run, or choose **Run workflow**.
3. Download the artifact you need and unzip it.

| Artifact | Contents |
|---|---|
| `Cadence-iPhone` | `Cadence-unsigned.ipa`, iOS 15 or later, and `Cadence.tipa` for TrollStore |
| `Cadence-Android` | `Cadence.apk`, Android 7 or later |
| `Cadence-Mac` | `Cadence-Mac.zip`, macOS 12 or later, Apple and Intel chips |
| `Cadence-web` | The files of the web app; see [Web](#web) for running it |

### iPhone and iPad

**With updates.** Every run on the default branch also publishes a
[release](https://github.com/alexnguyen96/Cadence/releases/latest) with all the
apps, and an app repository for the iPhone. Add its address once in FlareStore, under
**Repos, Add Repository**, and new versions show up there:

```
https://github.com/alexnguyen96/Cadence/releases/latest/download/apps.json
```

AltStore, SideStore, Feather and similar apps read the same address. In your own
copy, replace the owner and the name of the repository, which must be public.
Sign updates with the certificate and bundle ID of the installed app; otherwise
iOS refuses them or installs a second, empty Cadence.

**By hand.** Install the IPA with Sideloadly or AltStore, which sign it with your
Apple ID.

**With TrollStore.** [TrollStore](https://github.com/opa334/TrollStore) installs
Cadence for good: no certificate, no Apple ID, no Developer Mode and nothing that
runs out after 7 days. It exists for iOS 14 to 16.6.1 and for 17.0, and Cadence
needs 15 or later. Open this address in Safari on the phone, once for every
update:

```
apple-magnifier://install?url=https://github.com/alexnguyen96/Cadence/releases/latest/download/Cadence.tipa
```

If nothing but the Magnifier opens, turn on **URL Scheme Enabled** in TrollStore's
settings, or download `Cadence.tipa` from the
[release](https://github.com/alexnguyen96/Cadence/releases/latest) and share it to
TrollStore. A Cadence that was installed another way has to be deleted first, with
its downloads.

With the other two ways, trust the certificate under **Settings, General, VPN & Device
Management**, and turn on **Developer Mode** under **Privacy & Security**. With a
free Apple ID the app stops opening after 7 days until it is installed again.
Installing over the existing app keeps its data.

### Android

Open the APK on the phone and allow the installation. Android only installs an
update signed with the same key as the installed app. Without your own key every
build gets a new one, and you would have to uninstall the app first. One command
on Linux or a Mac, in your copy of the repository, takes care of it:

```sh
tool/android_key.sh
```

It makes a key, asks you to confirm in the browser that it may use your GitHub
account, stores the key as the secrets `ANDROID_KEYSTORE_BASE64` and
`ANDROID_KEYSTORE_PASSWORD`, and starts a build. Uninstall the Cadence on your phone
one last time and install that build; from then on updates install over each
other. The key stays in `~/canto-signing`. GitHub cannot give it back, so keep a
copy of that folder somewhere safe, and out of the repository.

### Mac

Move **Cadence** into **Applications** and open it. macOS blocks it the first time,
because it is not signed with a paid Apple account. Choose **Open Anyway** under
**System Settings, Privacy & Security**. Playback goes on when the window is
closed; click the Dock icon to bring it back.

Your sign-ins are in a file only your user account can open, in
`~/Library/Application Support/dev.canto.canto`. Cadence does not use the keychain,
because without a paid Apple signature macOS would ask for your password after every
update. Other apps you run could read that file, and a copy of your disk or a Time
Machine backup contains it, so keep FileVault on. If you used 1.0.33 or older on
this Mac, sign in to your servers and Pocket Casts once more, and enter the keys for
YouTube and Spotify again if you use them. Everything else is still there. The old
entries stay in the keychain unused.

### Web

Browsers only let a page talk to servers that allow it. BookOrbit and most
podcasts do not, and Audiobookshelf only after you set `ALLOW_CORS=1`. So Cadence
comes with a small server of its own, which serves the web app and takes its
requests to the others. It runs in a container, on a PC or a Raspberry Pi with a
64-bit system. Copy [server/compose.yaml](server/compose.yaml), change the
password and the addresses in it, and start it:

```sh
docker compose up -d
```

Then open `http://<its address>:8080`. In Cadence, sign in to your servers with the
same addresses as in the apps.

| Setting | Meaning |
|---|---|
| `CADENCE_PASSWORD` | Asked for once in every browser. Set one if others can reach the server, or they can send requests through it. |
| `CADENCE_SERVERS` | Servers on your own network that Cadence may reach, divided by commas. Other private addresses are refused. |
| `CADENCE_PORT` | 8080 if left out |

The app was called Canto before. Settings that begin with `CANTO_` still work, but
new versions of the image only come as `ghcr.io/alexnguyen96/cadence`.

For use outside your home, put it behind something that adds HTTPS, such as
[Caddy](https://caddyserver.com) or Tailscale. Browsers also need HTTPS to install
Cadence as an app and to start it without a connection.

The image comes from the workflow. In your own copy, replace the owner in
`compose.yaml` and make the package public under **Packages** on GitHub, or sign
in with `docker login ghcr.io` first. Without a container, Dart is enough:
`CADENCE_FILES=<files of Cadence-web> dart server/cadence_server.dart`.

`Cadence-web` also works on any other web server, but then only with servers that
allow it.

Windows of every size have a layout of their own, with a player along the bottom.
Press `?` for the keyboard shortcuts.

Emoji and scripts the app's fonts lack, such as Chinese, are loaded from Google's
font server in a browser. The apps do not do that.

## Servers

Choose **Settings, Add a Server** and enter its address, name and password. For
Audiobookshelf an API key works too. Several servers can be used at once, and a
book that is on two of them appears once.

| | BookOrbit | Audiobookshelf |
|---|---|---|
| Books, audiobooks, series, authors | ✓ | ✓ |
| Reading and listening place | ✓ | ✓ |
| Separate places for a book and its audiobook | ✓ | ✓ |
| Status | All eight | Finished and put aside, the rest on the device |
| Ratings and notes on a book | ✓ | On the device |
| Audio bookmarks | ✓ | ✓ |
| Highlights and notes | ✓ | On the device |
| Smart scopes | ✓ | |
| Playlists | | ✓ |
| Podcasts | | ✓ |

If your account there may do it, a book's menu also corrects its details, cover and
chapters, looks them up, and sends the book to an e-reader. Cadence never deletes a
book from a server.

The sign beside the title is green when all servers are connected, yellow when one
or more are not or would not take a change, and red when none is. Press it to see
which. In Podcasts it stands for Pocket Casts and the servers with podcasts. Cadence
asks a server that did not answer again by itself, and changes made meanwhile are
sent then.

Cadence uses the interface BookOrbit's own web page uses. Its makers welcome other
apps but do not promise to keep it the same, so an update of BookOrbit can break
something here.

Sign-ins are kept in the keychain (iPhone), the Keystore (Android), a file only you
can open ([Mac](#mac)) or the browser's storage. Cadence has no analytics, statistics or ads of its own. Your
servers are told your place, not how long you read or listen.

## Podcasts

**Ads.** Cadence never changes an episode. It finds ads and passes over them while
playing; tap **Hear it** to go back. It looks for them by comparing two downloads
of an episode, because inserted ads differ between them, by comparing episodes of
a show with each other, and by reading transcripts, chapters and show notes for
sponsor messages. It also takes what listeners marked in
[SponsorBlock](https://sponsor.ajay.app). It can miss ads or, more rarely, skip
something else. Every skip is listed on the episode's page.

| | Streaming | Downloaded |
|---|---|---|
| Sponsors, promotions, intros and the like, from SponsorBlock, chapters and transcripts | ✓ | ✓ |
| Inserted ads, which are different every time | | ✓ |

Inserted ads can only be told apart in the full episode, so it has to be downloaded
first: tap **Download to Skip Ads** on its page or in the player. If it is playing
already, it goes on in the file as soon as that is ready.

Under **Settings, Ads and Sponsors** you choose for each kind whether to skip it, to
be asked, to only see it on the bar, or to play it. SponsorBlock knows episodes by
their video. Cadence finds it through the show notes, and for more episodes with your
own YouTube or Spotify key, which stays on the device.

**Pocket Casts.** Cadence can take the place of the Pocket Casts app. Sign in under
**Settings, Pocket Casts**, with a password or, for Google and Apple accounts, with
a browser. From then on your shows, folders, Up Next, places, stars, archive,
history, files and the settings of each show are kept the same on both sides.
Folders travel with Pocket Casts Plus only; in Cadence they work without it. Cadence has
no playlists or bookmarks for podcasts, and leaves those in your account alone.
Without an account everything stays on the device.

Pocket Casts offers no official interface for other apps, so this can stop working.

**Silence and volume.** Trimming silence and boosting voices work on downloaded MP3
files, and on Android also while streaming.

## Development

Uses the Flutter version pinned in [.fvmrc](.fvmrc):

```sh
flutter pub get
flutter analyze
flutter test
```

| Folder | Contents |
|---|---|
| `lib/core` | Books, places and text |
| `lib/data` | The library, storage, downloads and covers |
| `lib/servers` | BookOrbit and Audiobookshelf |
| `lib/podcasts` | Feeds, Pocket Casts; `ads` finds ads and sponsors |
| `lib/player` | Playback and the system's controls |
| `lib/reader` | EPUB layout, pages and the curl |
| `lib/ui` | Screens |
| `server` | The server for the web app, in one file |

The tests save pictures of the screens to the folder named in `SCREENS`. `tool/icon.py` draws the icons and `tool/app_repo.py` writes the app
repository.

Parts come from [Absorb](https://github.com/pounat/absorb) (the page curl) and
[q2-pocket](https://github.com/group-a-study/q2-pocket) (finding ads). See
[NOTICE.md](NOTICE.md). Cadence is not made or supported by Apple, BookOrbit,
Audiobookshelf or Pocket Casts.
