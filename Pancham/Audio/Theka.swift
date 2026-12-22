import AVFoundation
import Foundation

/// Accent class for each matra of a taal cycle in the metronome.
enum MetronomeBeat: Sendable {
    case sam     // X (beat 1)
    case tali    // 2, 3 (clap)
    case khali   // 0 (wave)
    case matra   // regular beat

    static func classify(marker: String) -> MetronomeBeat {
        switch marker {
        case "X": return .sam
        case "0": return .khali
        case "":  return .matra
        default:  return .tali
        }
    }
}

/// Pre-rendered woodblock click buffers played via Apple's native AVAudioPlayerNode.
/// CoreAudio handles sample-rate conversion automatically for any output device
/// (16 kHz Bluetooth HFP, 44.1 kHz, 48 kHz, 96 kHz) with zero Swift audio-thread callbacks.
final class MetronomeBuffers: @unchecked Sendable {
    let format: AVAudioFormat
    let sam: AVAudioPCMBuffer
    let tali: AVAudioPCMBuffer
    let khali: AVAudioPCMBuffer
    let matra: AVAudioPCMBuffer

    init() {
        let sr: Double = 44100
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        self.format = fmt
        self.sam   = Self.makeClick(format: fmt, freq1: 1140, freq2: 2280, amp: 0.90, decay: 75,  dur: 0.055)
        self.tali  = Self.makeClick(format: fmt, freq1: 840,  freq2: 1680, amp: 0.70, decay: 95,  dur: 0.042)
        self.khali = Self.makeClick(format: fmt, freq1: 620,  freq2: 1240, amp: 0.65, decay: 85,  dur: 0.045)
        self.matra = Self.makeClick(format: fmt, freq1: 480,  freq2: 960,  amp: 0.35, decay: 125, dur: 0.030)
    }

    func buffer(for beat: MetronomeBeat) -> AVAudioPCMBuffer {
        switch beat {
        case .sam:   return sam
        case .tali:  return tali
        case .khali: return khali
        case .matra: return matra
        }
    }

    private static func makeClick(
        format: AVAudioFormat,
        freq1: Double,
        freq2: Double,
        amp: Double,
        decay: Double,
        dur: Double
    ) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let count = AVAudioFrameCount(max(64, Int(sr * dur)))
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buf.frameLength = count
        guard let chData = buf.floatChannelData else { return buf }

        let dt = 1.0 / sr
        let twoPi = 2.0 * Double.pi
        let fadeOutStart = Int(Double(count) * 0.85)
        for i in 0..<Int(count) {
            let t = Double(i) * dt
            let attack = min(1.0, t / 0.0015)
            let env = exp(-t * decay)
            let tail = i >= fadeOutStart
                ? max(0.0, 1.0 - Double(i - fadeOutStart) / Double(max(1, Int(count) - fadeOutStart)))
                : 1.0
            let wave = sin(twoPi * freq1 * t) * 0.75 + sin(twoPi * freq2 * t) * 0.25
            let s = Float(wave * env * attack * tail * amp)
            chData[0][i] = s
            chData[1][i] = s
        }
        return buf
    }
}
