# Pancham · पंचम

A native macOS app for writing Hindustani classical music notations in the Bhatkhande system. Type swaras with a simple keyboard DSL; they render as Devanagari with proper komal/tivra/mandra/taar markings, in a ruled table on a quiet page, by day or by night.

## Features

- Three modes along the top: Tanpura (⌘1), Riyaz (⌘2) and Songs (⌘3). Pancham opens in the one you used last.
- Tanpura plays the tanpura alone, with teentaal on the tabla and its bols on the page, or with your voice, where it shows which swara you are holding and how true it sits.
- Songs has a sidebar with your songs in folders, such as one per raag. Drag a song to a folder, or let the "..." menu sort loose songs by raag.
- Each song is a ruled table: the taal and its matras along the top, swaras over their words, dark lines between vibhags. Teentaal, Deepchandi and Keherwa.
- Click a matra to write there. Letters write swaras, Space goes to the next matra, Tab to the words, Return to the next line, Esc finishes. You hear each swara as you type it.
- Space plays the song on the same page, with sitar, tabla and tanpura. Click a matra to play from there, or a line's number to stay on that line.
- Riyaz runs twelve alankars, each in swar and then aakar, in Teentaal. The notes rise and fall on the page as they sound.
- Every riyaz session is graded: when it ends, or you press Finish, you get a breakdown of your arrivals (going straight to a swar, not sliding or searching), holding and consistency, the moves to clean up and what to practise next. A session opens at the last one's tempo, and a good grade offers a slightly faster one. Your singing is never saved.
- Your past sessions stand over the alankars with their scores. Click one for its breakdown. See all opens a calendar of the days you did riyaz. Choose a day to open its sessions, or see how your grade, arrivals, holding, consistency and tempo have moved over time. Each account has its own. It is kept on this Mac and doesn't sync yet.

## Running it

There are two apps, which can be open side by side:

- **Pancham** is the everyday app, with your songs. It is the Release build.
- **Pancham Dev** is for trying changes. It is the Debug build, with its own icon, data and server on this Mac, and sample songs that stay between runs.

```
brew install postgresql@18 postgrest dbmate    # once
scripts/dev
```

builds Pancham Dev from this checkout, puts it in `~/Applications`, starts its server and opens it. Sign in as `me@pancham.test` with the code `123456`. `scripts/dev start` starts the server again after a restart, `stop` stops it, and `reset` goes back to the samples.

The everyday app comes in versions. Each is a tag on main and a built app, kept in `~/Applications/Pancham Releases`:

```
scripts/release 1.1            # build main as 1.1, check it, keep it and tag it
scripts/release install 1.1    # install it, or go back to an older one
scripts/release list
```

It needs `Config/Local.xcconfig` to reach the server. The built app holds that token, so don't put it anywhere public. The version is in the About window; build number 0 means it was built by hand.

Requires Xcode 16+ on macOS 15 Sequoia. After changing `project.yml`, run `xcodegen generate` (`brew install xcodegen`).

## Pancham for iPhone

The same three modes and the same account, laid out for one hand: the modes are tabs, and play, Sa and the tempo sit under the thumb. Songs sync with the Mac. Riyaz sessions stay on the device they were sung on.

To put it on your own iPhone, from a Mac with Xcode:

1. In Xcode's settings, under Accounts, add your Apple Account.
2. Open `Pancham.xcodeproj`, choose the PanchamPhone scheme and target, and under Signing & Capabilities choose your team for Release. A team in `Config/Local.xcconfig` as `PANCHAM_TEAM = <its id>` stays chosen.
3. Connect the iPhone, and turn on Developer Mode when it asks (Settings, Privacy & Security).
4. In Product, Scheme, Edit Scheme, set Run to Release, then run it. The first time, trust yourself on the phone under Settings, General, VPN & Device Management.

Without a paid Apple Developer membership this lasts 7 days, and then has to be run from Xcode again. The songs are safe on the server meanwhile.

A Debug build is Pancham Dev for the simulator. It uses the server of `scripts/dev start`, which a real phone can't reach.

## Input DSL

Typed onto each matra:

- `S R G M P D N` — shudh swaras
- `r g d n` — komal (lowercase, renders underlined)
- `M'` — tivra (vertical tick above)
- `.S` — mandra (dot below)
- `^S` — taar (dot above)
- `-` — sustain (ऽ)
- Several letters in a row — swaras that share the matra (drawn smaller)

## Project layout

```
Pancham.xcodeproj
Pancham/
  App/           @main, the library and the open song
  Audio/         Playback, tanpura, tuner and the riyaz session
  Document/      Composition / Section / Line / Taal, and the caret (Writer)
  DSL/           SwaraParser
  Grading/       From a riyaz recording to the breakdown
  Sync/          Sign-in and sync with the server
  Views/         Sidebar, song page, riyaz stage, sound bar
  Theme/         Colours and fonts
  Resources/
    Fonts/       Bundled Noto Serif Devanagari
  Assets.xcassets
  Info.plist     ATSApplicationFontsPath, UTExportedTypeDeclarations for .pancham
PanchamPhone/      The iPhone app's own screens. Everything else it takes from Pancham/
Examples/
  aaj-ibaadat.pancham, sakhi-ae-ri.pancham  (sample compositions)
project.yml      xcodegen spec
```

## File format

`.pancham` files are JSON. The schema matches the original web app's Export JSON output, so any JSON exported from the web version opens in the Mac app directly. See `Pancham/Document/Composition.swift` for the Codable types.

## License

The bundled font, Noto Serif Devanagari (Google), is redistributed under its original license (OFL/SIL). See the LICENSE on its upstream repository.
