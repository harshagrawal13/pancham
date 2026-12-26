import AppKit
import SwiftUI

// Draws the theka page and plays it for a moment. Not part of the app.
let fonts = URL(fileURLWithPath: CommandLine.arguments[1]), out = URL(fileURLWithPath: CommandLine.arguments[2])
for font in try! FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil) {
    CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
}

@MainActor func draw(_ name: String, _ view: some View, _ size: NSSize, night: Bool = false) {
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: night ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Theme.bg))
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: .now + 0.4)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

func check(_ what: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", what) }

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let playback = PlaybackEngine()
    playback.beat = .click
    playback.droneEnabled = false
    let session = RiyazSession(playback: playback, tuner: TunerEngine(), log: PracticeLog(folder: tmp))
    let page = VStack(spacing: 0) {
        RiyazStage(session: session)
        SoundBar(source: .riyaz(session), playback: playback, writer: Writer(), onPlay: {}, onDone: {})
    }
    let size = NSSize(width: 1156, height: 884)

    session.open()
    session.showTheka()
    check("tabla and tanpura come on", playback.beat == .tabla && playback.droneEnabled)
    draw("still", page, size)
    session.togglePlay()
    print("playing \(playback.isPlaying), error \(playback.audioError ?? "none")")
    var seen: [Int] = []
    let end = Date.now + 14
    while Date.now < end {
        RunLoop.main.run(until: .now + 0.05)
        if let cell = playback.current?.cell, seen.last != cell { seen.append(cell) }
    }
    print("matras seen \(seen), listening \(session.isListening), pass \(session.pass)")
    draw("playing", page, size)
    draw("playing-night", page, size, night: true)
    session.togglePlay()
    check("pauses", playback.isPaused || playback.audioError != nil)
    session.go(toAlankar: 2)
    check("alankar gets its own sounds back", playback.beat == .click && !playback.droneEnabled && !playback.isPaused && AlankarSession.passes[session.pass].alankar == 2)
    session.showTheka()
    session.close()
    check("songs get their sounds back", playback.beat == .click && !playback.droneEnabled)
    session.open()
    check("opens on the theka again", session.page == .theka && playback.beat == .tabla)
    session.close()

    let made = PlaybackEngine.compile(composition: TaalID.teentaal.thekaAlone(cycles: 500, bpm: 80), bpm: 80, tonic: 61, beat: .tabla, loopedStep: nil)
    let strokes = made.events.filter { if case .tabla = $0.action { true } else { false } }.count
    check("8000 matras of tabla and no sitar", strokes == 8000 && made.spans.isEmpty && abs(made.totalDuration - 6000) < 0.01)

    draw("first", ThekaView(taal: .teentaal, matra: 1), NSSize(width: 1156, height: 780))
    draw("small", ThekaView(taal: .teentaal, matra: 9), NSSize(width: 616, height: 480))
}
