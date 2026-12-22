import AVFoundation

/// The tanpura behind both the riyaz screen and notation playback.
@MainActor
final class TanpuraDrone {
    /// Seconds in each file's loop. The rest is a margin either side, which hides what the codec does to a file's ends.
    private nonisolated static let loopSeconds = 21.92

    private let player = AVAudioPlayerNode()
    private let speed = AVAudioUnitVarispeed()
    private var loops: [String: AVAudioPCMBuffer] = [:]
    private var connected = false
    private var playingLoop: String?

    var tuning: TanpuraTuning {
        didSet {
            guard tuning != oldValue, playingLoop != nil else { return }
            play()
        }
    }

    init(tuning: TanpuraTuning) {
        self.tuning = tuning
    }

    /// Reads the current loop off the main thread, so that `start` needn't.
    func preload() async {
        let name = tuning.loopName
        guard loops[name] == nil else { return }
        loops[name] = await Task.detached(priority: .userInitiated) { Self.readLoop(name) }.value
    }

    func connect(in engine: AVAudioEngine, to mixer: AVAudioMixerNode) {
        guard !connected, let format = loop()?.format else { return }
        engine.attach(player)
        engine.attach(speed)
        engine.connect(player, to: speed, format: format)
        engine.connect(speed, to: mixer, format: format)
        connected = true
    }

    /// Starts the drone if it isn't already playing. The engine must be running.
    /// False when the Mac runs no audio on the output.
    func start() -> Bool {
        guard connected, !player.isPlaying else { return true }
        playingLoop = nil
        return play()
    }

    func stop() {
        playingLoop = nil
        if player.isPlaying { player.stop() }
    }

    @discardableResult
    private func play() -> Bool {
        guard let loop = loop() else { return true }
        speed.rate = Float(tuning.rate)
        if playingLoop != tuning.loopName {
            player.scheduleBuffer(loop, at: nil, options: [.loops, .interrupts], completionHandler: nil)
            playingLoop = tuning.loopName
        }
        guard !player.isPlaying else { return true }
        if PanchamStartPlayer(player) { return true }
        playingLoop = nil
        return false
    }

    private func loop() -> AVAudioPCMBuffer? {
        let name = tuning.loopName
        if loops[name] == nil { loops[name] = Self.readLoop(name) }
        return loops[name]
    }

    private nonisolated static func readLoop(_ name: String) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "m4a"),
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let frames = AVAudioFrameCount(loopSeconds * file.processingFormat.sampleRate)
        file.framePosition = (file.length - AVAudioFramePosition(frames)) / 2
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              (try? file.read(into: buffer, frameCount: frames)) != nil,
              buffer.frameLength == frames else { return nil }
        return buffer
    }
}
