import AppKit
import SwiftUI

// Draws the practice page with made-up sessions. Not part of the app.
let fonts = URL(fileURLWithPath: CommandLine.arguments[1]), out = URL(fileURLWithPath: CommandLine.arguments[2])
for font in try! FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil) {
    CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
}

func breakdown(_ score: Int, _ bpm: Int, _ date: Date, faster: Int?) -> Breakdown {
    let next = #"["Ma to Dha: Hear Dha in your head before you leave, then place it. Alankar 11 is good practice for it."]"#
    func aspect(_ s: Int) -> String { #"{"score":\#(s),"remark":"Mostly steady, with a slight waver."}"# }
    let json = """
    {"date":\(date.timeIntervalSinceReferenceDate),"bpm":\(bpm),"score":\(score),"headline":"Your holding was good. The work is in the arrivals.",
    "arrival":\(aspect(score - 4)),"hold":\(aspect(score + 5)),"consistency":\(aspect(score + 1)),"good":["Re was your most dependable swar."],
    "next":\(next),"weakMoves":[{"from":5,"to":9,"count":4,"score":60,"fault":"slide","faulty":3}],
    "swaras":[{"swar":0,"count":40,"off":0,"spread":6,"score":97},{"swar":2,"count":40,"off":-12,"spread":16,"score":80}]\(faster.map { ",\"suggestedBPM\":\($0)" } ?? "")}
    """
    return try! JSONDecoder().decode(Breakdown.self, from: Data(json.utf8))
}

@MainActor func log(_ sessions: [PracticeSession]) -> PracticeLog {
    let log = PracticeLog(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    sessions.forEach(log.keep)
    return log
}

@MainActor func draw(_ name: String, _ view: some View, _ size: NSSize, night: Bool = false) {
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: night ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Theme.bg))
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: .now + 1.5)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let morning = Calendar.current.startOfDay(for: .now)
    var many = (0..<40).map { i -> PracticeSession in
        let date = morning - Double((39 - i) * 9 / 4 + 1) * 86_400 + 64_800
        let score = 60 + i * 5 / 8 + [0, 5, -4, 3, -2][i % 5], bpm = 70 + i / 13 * 5
        return PracticeSession(start: date, seconds: 600 + i % 7 * 180, bpm: bpm,
                               breakdown: i == 30 ? nil : breakdown(score, bpm, date, faster: i == 39 ? bpm + 5 : nil))
    }
    let early = morning - 86_400 + 27_600
    many.append(PracticeSession(start: early, seconds: 840, bpm: 80, breakdown: breakdown(76, 80, early, faster: nil)))
    let window = NSSize(width: 1156, height: 780), narrow = NSSize(width: 816, height: 780)
    draw("many-day", PracticeView(log: log(many)) { _ in }, window)
    draw("many-night", PracticeView(log: log(many)) { _ in }, window, night: true)
    draw("many-narrow", PracticeView(log: log(many)) { _ in }, narrow)
    draw("none", PracticeView(log: log([])) { _ in }, window)
    draw("two", PracticeView(log: log(Array(many[38...39]))) { _ in }, window)
    draw("breakdown", BreakdownView(breakdown: many[39].breakdown!, tempo: 80, isLatest: true, onBack: {}) { _ in }, window)
}
