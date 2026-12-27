import AVFoundation
import MediaPlayer
import UIKit

/// What a phone expects of anything that plays: it gives way to a call, stops when the headphones come out, can be
/// paused from the lock screen, and keeps the screen awake meanwhile.
@MainActor
final class SoundGuard {
    private let playback: PlaybackEngine
    private let riyaz: RiyazSession
    private var observers: [NSObjectProtocol] = []
    /// It was playing when a call came, and may go on by itself afterwards.
    private var wasSounding = false

    init(playback: PlaybackEngine, riyaz: RiyazSession) {
        self.playback = playback
        self.riyaz = riyaz
        watch(AVAudioSession.interruptionNotification) { [weak self] note in
            guard let raw = note[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: note[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            self?.interrupted(type, mayResume: options.contains(.shouldResume))
        }
        watch(AVAudioSession.routeChangeNotification) { [weak self] note in
            guard let raw = note[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            self?.set(false)
        }
        let center = MPRemoteCommandCenter.shared()
        command(center.playCommand) { true }
        command(center.pauseCommand) { false }
        command(center.togglePlayPauseCommand) { [weak self] in self?.isSounding == false }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        let center = MPRemoteCommandCenter.shared()
        [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand].forEach { $0.removeTarget(nil) }
    }

    private var usesTuner: Bool { riyaz.isOpen && riyaz.page.usesTuner }

    var isSounding: Bool {
        usesTuner ? riyaz.tuner.droneOn : playback.isPlaying || playback.countdown != nil
    }

    /// Tells the phone what is on.
    func update() {
        UIApplication.shared.isIdleTimerDisabled = isSounding
        let center = MPNowPlayingInfoCenter.default()
        if isSounding {
            let title = !riyaz.isOpen ? "Song" : riyaz.page.isTanpura ? "Tanpura" : "Riyaz"
            center.nowPlayingInfo = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: Edition.name,
                                     MPNowPlayingInfoPropertyIsLiveStream: true]
        }
        center.playbackState = isSounding ? .playing : .paused
    }

    private func set(_ on: Bool) {
        guard on != isSounding else { return }
        if usesTuner {
            riyaz.tuner.droneOn = on
        } else if !on {
            playback.pause()
        } else if playback.isPaused {
            playback.resume()
        }
    }

    private func interrupted(_ type: AVAudioSession.InterruptionType, mayResume: Bool) {
        if type == .began {
            wasSounding = isSounding
            set(false)
        } else {
            // A riyaz waits until the singer is ready again.
            if mayResume, wasSounding, !riyaz.isListening { set(true) }
            wasSounding = false
        }
    }

    private func watch(_ name: Notification.Name, _ use: @escaping @MainActor ([AnyHashable: Any]) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { use(info) }
        })
    }

    private func command(_ command: MPRemoteCommand, _ wanted: @escaping @MainActor () -> Bool) {
        command.addTarget { [weak self] _ in
            Task { @MainActor in self?.set(wanted()) }
            return .success
        }
    }
}
