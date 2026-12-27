# CLAUDE.md

Notes for Claude Code working in this repo.

## What this is

Pancham is a native macOS SwiftUI app for writing Hindustani classical notations in the Bhatkhande system. Each notation is a `.pancham` file (JSON under the hood). macOS 15 Sequoia minimum. Notations live on kamaji (Postgres, with full revision history) and are cached as files on each Mac; people sign in with an email and a one-time code. See `server/README.md`.

## Build

```
xcodegen generate
xcodebuild -project Pancham.xcodeproj -scheme Pancham -destination 'platform=macOS' build
```

`xcodegen` is required to regenerate the project from `project.yml`. Install it with `brew install xcodegen`. `Pancham.xcodeproj` is checked in, so a fresh clone can be opened in Xcode without running xcodegen first.

That is a Debug build, which is **Pancham Dev**, not the app Harsh uses. `Edition` (`Sync/ServerConfig.swift`) and the target's `configs` in `project.yml` hold every difference:

| | Pancham (Release) | Pancham Dev (Debug) |
|---|---|---|
| Bundle ID | `com.harshagrawal.pancham` | `com.harshagrawal.pancham.dev` |
| Data | `~/Library/Application Support/Pancham` | `~/Library/Application Support/Pancham Dev` |
| Server | kamaji | `server/dev_server.py` on this Mac, ports 18005 and 13004 |
| Access token | from `Config/Local.xcconfig` | none |
| `.pancham` files in the Finder | opens them | leaves them alone |

- Try a change with `scripts/dev` (build, start its server, open). It signs in as `me@pancham.test` with the code `123456` and keeps its songs; `scripts/dev reset` goes back to the samples, which is needed after a branch whose migrations this one doesn't have. Only open it on Harsh's Mac when asked.
- Versions come from `scripts/release` (read its header). Run it only when Harsh asks for a release. The version is set once for every target, at the project level, and the git tag is the record of it, so no file changes at a release. Going back installs an older app only: the server and its database stay as they are.
- The app for everyday use is always `-configuration Release`. A Debug build must never be renamed or installed as Pancham.
- Nothing of kamaji may get into a Debug build. `scripts/check_editions` checks that on every pull request.

## Architecture

The Mac app is the target `Pancham`, built from source under `Pancham/`:

- `App/PanchamApp.swift` — `@main`, one `WindowGroup` showing `RootView`. `App/Library.swift` scans a folder of `.pancham` files (and reports renames/deletes to sync); `App/Preferences.swift` holds the pending-open URL.
- `Document/`
  - `PanchamDocument.swift` — `FileDocument` conforming to `.panchamNotation` UTType. Wraps a `Composition`.
  - `Composition.swift` — `Composition`, `CompositionSection`, `Line`, `LineType`. All `Codable`. `CompositionSection` is named to avoid collision with `SwiftUI.Section`. `Line.init(from:)` accepts both the `{ type, cells }` shape and the legacy bare-array shape from old web-app exports (see `migrateLine` in the pre-refactor `app.js`).
  - `Taal.swift` — `TaalID` enum with `matras`, `markers`, `vibhags`, `vibhagEndIndices`.
- `Sync/` — Foundation-only, so it is compiled into both the app and `PanchamTests`. `AuthSession` (email-code sign-in, session in `session.json`), `PanchamAPI` (PostgREST calls), `SyncEngine` (push/pull between the local cache and the server), `SyncState` (`AccountStorage`: where the cache lives, and the manifest), `ServerConfig`.
- `Audio/` — `PlaybackEngine` plays a `Composition` on the sitar (the only melody voice) with tabla and tanpura. `compile` turns it into timed events, `EventCursor` walks them, and each sound is handed to its sampler slightly early, stamped with the sample it falls on; playing it on the spot would land it up to an audio buffer off the beat. `Alankar.all` lists the riyaz patterns by their aaroh; `AlankarSession` turns them into passes and one ordinary `Composition`, and the matra being played tells `RiyazView` which pass to show.
- `Audio/RiyazListener.swift` — records a riyaz session: the microphone (its own `AVCaptureSession`, never a Bluetooth headset's mic when the Mac has one) and a tap of what `PlaybackEngine` played. Memory only, nothing is written to disk.
- `Grading/` — turns that recording into a `Breakdown`. No UI and no devices, so it is compiled into `PanchamTests` too. `SessionRecording` lines the two sounds up by host time, `EchoCanceller` subtracts the app's own sound (the sitar plays the notes being sung, so it must never reach the grader), `PitchTrack` finds the pitch every 10 ms, `NoteJudge` judges each note's arrival, hold and landing, and `Breakdown` scores them and words the advice. A note that wasn't heard clearly is `.unheard` and never counts against the singer. The arrival is measured against where the singer settled, and only then is that compared with the written pitch. While the singing goes on, `LiveJudge` hears the last ten seconds again a few times a second with the same parts, and `LiveMarks` keeps the green and red shown on the stage, for pitch only. The sitar alone must never colour a note, so a mark also needs the singer to be heard in the notes around it.
- `DSL/SwaraParser.swift` — direct port of the `parseToken` / `parseCell` functions from the old `app.js`. Returns `[SwaraToken]`.
- `Document/Writer.swift` — the caret on the page and what each key does there. Foundation-only, so it is tested.
- `Audio/RiyazSession.swift` — what the Tanpura and Riyaz modes share with the sound bar (`Page.isTanpura` tells them apart). The tanpura alone or with a voice comes from `TunerEngine`; with the tabla it comes from `PlaybackEngine`. Only the voice page opens the microphone. Each session of a minute or more goes to its account's `PracticeLog` (`Grading/PracticeLog.swift`), one JSON file in `riyaz/` in the account's cache folder, which `PracticeView` shows as a calendar and a chart. The files are not synced. Fields added to `PracticeSession` or `Breakdown` must be optional, or old sessions stop being readable.
- `Views/` — one window (`RootView.swift`, `LibraryEditor`): `ModeBar` along the top, the page of the chosen `Mode`, and `SoundBar` along the bottom. Tanpura is `TanpuraStage` (the strings, `ThekaView` or `VoiceView`), with no sidebar. Riyaz is `AlankarList` beside `RiyazStage` (the alankar under `PastSessions`, or `PracticeView` and `BreakdownView`). Songs is `LibrarySidebar` beside `SongPage`, which holds one `NotationTable` per section. Songs play and are written on the same page. `KeyMonitor` hears the keys that no text field has taken.
- `Theme/Theme.swift` — colour and font tokens, each colour with a day and a night value, and the small shared controls. Titles go through `Theme.serif(for:)`, which picks Devanagari or New York by script. Text has six sizes (`Theme.TextSize`) and no others: San Francisco (`Theme.ui`) for everything that is read or pressed, New York (`Theme.serif`) for titles and scores. Only the notation and the bols scale with their page.
- `Resources/Fonts/` — one variable-font TTF, Noto Serif Devanagari. Registered via `ATSApplicationFontsPath=Fonts` in `Info.plist`, referenced in `Theme` by family name. The Latin faces are the system's own.

## Pancham for iPhone

Target and scheme `PanchamPhone` (iOS 18, iPhone only, portrait). It compiles `Pancham/` without the Mac's own windows (the `excludes` in `project.yml`) and puts `PanchamPhone/` in their place, so a change to a shared file reaches both apps: build both.

- `Sync/Device.swift` says which of the two this is, for wording and small layout differences (`Device.isPhone`, `Theme.margin`, `Columns`). Screens that work differently on a phone have their own view in `PanchamPhone/`.
- `App/PhoneLibrary.swift` is what `LibraryEditor` is on the Mac: the modes as tabs over one `PlaybackEngine` and one `RiyazSession`. `Sound/Dock.swift` takes the place of `SoundBar`. `App/SoundGuard.swift` handles calls, headphones, the lock screen and the idle timer.
- `Audio/SoundSession.swift` owns the `AVAudioSession`. The microphone is always an engine of its own (`PhoneMicrophone`): an engine that has touched its `inputNode` won't start again once the session only plays.
- Riyaz shows a pass in rows (`StageRow`): at most eight notes, short phrases together. A song's line is broken at a vibhag (`TaalID.parts`). Writing uses `WritingKeys`, which gives `Writer` whole swaras.
- `CI=1 scripts/phone_tests FOLDER` goes through every mode in a simulator and leaves a picture of each screen in FOLDER. With `PANCHAM_TEST_SINGER` set, a debug build sings the alankars itself in place of the microphone.
- The Release build carries the same access token as the Mac's. It must come out before the app goes to anyone else.

## Accounts, sync and history

`RootView` shows `LoginView` until `AuthSession.account` is set (a stored session counts, offline too), then `LibraryEditor`. Each account has a cache folder, `~/Library/Application Support/Pancham/accounts/<id>/` (`Pancham Dev` in a debug build; override the base with `PANCHAM_DATA_DIR`): `library/` (private notations as `folder/name.pancham`), `global/` (shared ones; read-only unless the account is an admin), `sync.json`. The editor only ever reads and writes those files, so it is as fast as before and works offline.

`SyncEngine` runs every 30 s and shortly after any save: it pushes files whose bytes/name/folder differ from what was last synced (each push is a new revision on the server) and pulls the server's change feed. A rename, move or delete must go through `Library` (it reports `LibraryEvent`s) so the notation keeps its identity and history; a file merely missing from the cache is fetched again, never treated as a delete. If both sides changed one notation, the local version is kept as a "(conflicted copy …)" notation. The server keeps every revision and never deletes: History and Recently deleted in the app read it back.

Point the app at another server with `PANCHAM_AUTH_URL` / `PANCHAM_REST_URL` (environment variables only; give such a run its own `PANCHAM_DATA_DIR` too); the Cloudflare Access service token comes from `Config/Local.xcconfig` (gitignored). `server/dev_server.py` is Pancham Dev's own backend; `server/dev_stack.py` is the throwaway one for tests. The server, the schema and the kamaji deployment are documented in `server/README.md`.

## Tests

```
python3 -I -m unittest discover -s server/tests
xcodebuild test -project Pancham.xcodeproj -scheme Pancham -destination 'platform=macOS' -only-testing:PanchamTests
```

The Swift tests drive `Sync/` against a real throwaway Postgres + PostgREST + sign-in server (`server/dev_stack.py`); they skip if `brew install postgresql@18 postgrest dbmate` hasn't been run. Never point tests at kamaji.

## State flow

`Composition` is `@Observable`, down to a `CellBox` per matra. The page follows two more observables: `PlaybackEngine` (`currentRow` changes once a line, `current` every matra) and `Writer` (`row`, `cell`). A row reads the fast one only while it is the current row, so a beat or a keystroke redraws one line. `PanchamDocument.composition.normalize()` runs on load to pad or truncate every line's `cells` array to the current taal's matra count; call it again if you ever change the taal programmatically mid-session.

## File format

Same JSON shape as the original web app's Export JSON output. The `.pancham` UTType conforms to `public.json` so macOS treats these as editable text files. Legacy web-app JSON (with the old `[string,…]` line shape) opens via the fallback path in `Line.init(from:)`.

## DSL

`S R G M P D N` shudh · lowercase `r g d n` komal · `M'` tivra · `.S` mandra · `^S` taar · `-`/`s` sustain (ऽ). Several tokens separated by spaces share one matra and are drawn smaller (`MatraView`). While writing, letters add to the matra and Space moves to the next one.

## Gotchas

- `Section` is `SwiftUI.Section`. Our model type is **`CompositionSection`**. Don't rename it back.
- A rename or a move changes `ws.selectedURL` too. `LibraryWorkspace.isSelectionLoaded` tells it apart from opening another song.
- xcodegen, if given an `info:` block on a target, will stomp any custom `Info.plist`. The current `project.yml` omits `info:` and only sets `INFOPLIST_FILE` via target settings, so the checked-in `Pancham/Info.plist` is preserved.
- Hardened runtime is disabled in Debug (ad-hoc codesigning note during build). That's expected locally and doesn't affect release builds.
