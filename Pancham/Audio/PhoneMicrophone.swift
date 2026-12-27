#if os(iOS)
import AVFoundation

/// Something that sings to the riyaz until it is stopped.
protocol VoiceSource: AnyObject {
    /// Listens again after a call or another app took the microphone away.
    func wake()
    func stop()
}

/// The phone's microphone on an engine of its own, so that opening and closing it can't disturb the music.
final class PhoneMicrophone: VoiceSource {
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private let bufferSize: AVAudioFrameCount
    private let hear: AVAudioNodeTapBlock

    /// Nil when the microphone can't be had just now.
    init?(bufferSize: AVAudioFrameCount, _ hear: @escaping AVAudioNodeTapBlock) {
        self.bufferSize = bufferSize
        self.hear = hear
        guard start() else { return nil }
    }

    deinit { stop() }

    func wake() {
        if engine?.isRunning != true { _ = start() }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// A new engine each time: one that has seen another microphone keeps that one's rate, and stops the app over it.
    private func start() -> Bool {
        stop()
        try? AVAudioSession.sharedInstance().setActive(true)
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }
        engine.inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: format, block: hear)
        self.engine = engine
        do {
            try engine.start()
        } catch {
            stop()
            return false
        }
        // Headphones came or went.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            _ = self?.start()
        }
        return true
    }
}
#endif
