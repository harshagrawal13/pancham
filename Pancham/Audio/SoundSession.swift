import AVFoundation

/// The iPhone's one audio session, which the player, the tuner and the riyaz share. A Mac has none, so there this does
/// nothing.
@MainActor
enum SoundSession {
    /// Whether the microphone is wanted. The phone only listens while it is, and otherwise plays at its best.
    static var isListening = false {
        didSet {
            #if os(iOS)
            if isListening != oldValue { try? configure() }
            #endif
        }
    }

    /// Before any sound, so that the phone hands over its speaker.
    static func activate() throws {
        #if os(iOS)
        try configure()
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    #if os(iOS)
    private static func configure() throws {
        let session = AVAudioSession.sharedInstance()
        if isListening {
            // Measurement leaves the voice as it is: the phone's own echo and level control would hide how far a note is
            // off, and would spoil taking the sitar out of it. A headset plays, but its microphone would turn the music
            // into a phone call, so the phone listens itself.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try session.setCategory(.playback)
        }
    }
    #endif
}
