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

Open `Pancham.xcodeproj` in Xcode 16+ on macOS 15 Sequoia, select the `Pancham` scheme, and hit Run. Or from the CLI:

```
xcodegen generate   # regenerate .xcodeproj from project.yml (only needed if you changed it)
xcodebuild -project Pancham.xcodeproj -scheme Pancham -destination 'platform=macOS' build
open ~/Library/Developer/Xcode/DerivedData/Pancham-*/Build/Products/Debug/Pancham.app
```

Requires Xcode 16+ and `brew install xcodegen` if you want to regenerate the project file from `project.yml`.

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
    Fonts/       Bundled Noto Serif Devanagari, IBM Plex Sans
  Assets.xcassets
  Info.plist     ATSApplicationFontsPath, UTExportedTypeDeclarations for .pancham
Examples/
  aaj-ibaadat.pancham, sakhi-ae-ri.pancham  (sample compositions)
project.yml      xcodegen spec
```

## File format

`.pancham` files are JSON. The schema matches the original web app's Export JSON output, so any JSON exported from the web version opens in the Mac app directly. See `Pancham/Document/Composition.swift` for the Codable types.

## License

The bundled fonts are redistributed under their original licenses (all OFL/SIL): Noto Serif Devanagari (Google), IBM Plex Sans (IBM). See each font's LICENSE on its upstream repository.
