import Accelerate
import Foundation

/// Takes the app's own sound out of a recording of the singer.
///
/// The sitar plays the very notes being sung, so through speakers a pitch detector would hear it and grade the app.
/// The app knows exactly what it played, however. This finds how that sound reaches the microphone (the speaker, the
/// room and the delay) and subtracts it. Moments when the singer is quiet count most in finding it, because there
/// the microphone hears the app alone.
struct EchoCanceller {
    static let sampleRate = 16_000.0

    struct Result {
        /// The recording without the app's sound.
        var voice: [Float]
        /// What was taken out.
        var echo: [Float]
    }

    private static let size = 4096
    private static let hop = size / 4
    /// Hops of the played sound that can still be heard now: the room rings for longer than one window.
    private static let taps = 4
    /// Room for the filter to begin a little before the delay that was found.
    private static let headroom = 256

    /// Works through a session piece by piece, so that a Mac that is moved, or a volume that is changed, spoils only
    /// the piece it happens in.
    static func cancel(recording: [Float], played: [Float], piece seconds: Double = 30) -> Result {
        let count = min(recording.count, played.count)
        let pieces = max(1, Int((Double(count) / sampleRate / seconds).rounded()))
        let bounds = (0...pieces).map { count * $0 / pieces }
        var results = [Result?](repeating: nil, count: pieces)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: pieces) { i in
            let range = bounds[i]..<bounds[i + 1]
            // What was played just before still rings at the start of a piece.
            let from = max(0, range.lowerBound - Int(sampleRate))
            var result = cancelPiece(recording: Array(recording[from..<range.upperBound]), played: Array(played[from..<range.upperBound]))
            result.voice.removeFirst(range.lowerBound - from)
            result.echo.removeFirst(range.lowerBound - from)
            lock.withLock { results[i] = result }
        }
        return Result(voice: results.flatMap { $0!.voice }, echo: results.flatMap { $0!.echo })
    }

    private static func cancelPiece(recording: [Float], played: [Float]) -> Result {
        let count = recording.count
        guard count >= size * 4, played.contains(where: { abs($0) > 1e-5 }) else {
            return Result(voice: recording, echo: [Float](repeating: 0, count: count))
        }
        let shift = delay(recording: recording, played: played) - headroom
        let aligned = (0..<count).map { i in played.indices.contains(i - shift) ? played[i - shift] : 0 }

        let fft = RealFFT(size)
        let window = (0..<size).map { Float(sin(Double.pi * (Double($0) + 0.5) / Double(size))) }
        let y = spectra(recording, fft, window), x = spectra(aligned, fft, window)
        let filtered = echoSpectra(y: y, x: x)

        var echo = [Float](repeating: 0, count: count)
        for (frame, spectrum) in filtered.enumerated() {
            let block = fft.inverse(spectrum)
            for i in 0..<size {
                let at = (frame - 3) * hop + i
                if at >= 0, at < count { echo[at] += block[i] * window[i] / 2 }
            }
        }
        return Result(voice: vDSP.subtract(recording, echo), echo: echo)
    }

    /// Overlapping windows, beginning early enough for every sample to be covered by four of them.
    private static func spectra(_ signal: [Float], _ fft: RealFFT, _ window: [Float]) -> [Spectrum] {
        let frames = signal.count / hop + 4
        var block = [Float](repeating: 0, count: size)
        return (0..<frames).map { frame in
            for i in 0..<size {
                let at = (frame - 3) * hop + i
                block[i] = at >= 0 && at < signal.count ? signal[at] * window[i] : 0
            }
            return fft.forward(block)
        }
    }

    /// For every frequency, the few gains that best turn the played sound into the recording. Each round trusts a
    /// moment less the more sound the last round left unexplained there, since that is the singer.
    private static func echoSpectra(y: [Spectrum], x: [Spectrum]) -> [Spectrum] {
        let bins = size / 2, k = taps, frames = y.count, n = frames - k + 1
        // One frequency after another, each through time, so that the sums below run over neighbours.
        let yr = byFrequency(y.map(\.re)), yi = byFrequency(y.map(\.im))
        let xr = byFrequency(x.map(\.re)), xi = byFrequency(x.map(\.im))
        var er = [Float](repeating: 0, count: bins * frames), ei = er
        var wr = [Float](repeating: 0, count: n), wi = wr

        for _ in 0..<5 {
            let left = vDSP.add(vDSP.square(vDSP.subtract(yr, er)), vDSP.square(vDSP.subtract(yi, ei)))
            for b in 2..<(bins - 2) {
                // What is left, spread over neighbouring frequencies.
                var spread = [Float](left[(b * frames + k - 1)..<((b + 1) * frames)])
                for other in [b - 2, b - 1, b + 1, b + 2] {
                    spread = vDSP.add(spread, left[(other * frames + k - 1)..<((other + 1) * frames)])
                }
                let weights = vDSP.divide(1, vDSP.add(vDSP.mean(spread) * 1e-3 + 1e-12, spread))

                var a = [Double](repeating: 0, count: k * k * 2), r = [Double](repeating: 0, count: k * 2)
                xr.withUnsafeBufferPointer { xr in xi.withUnsafeBufferPointer { xi in
                    yr.withUnsafeBufferPointer { yr in yi.withUnsafeBufferPointer { yi in
                        /// The frames that `lag` hops before are heard in.
                        func at(_ all: UnsafeBufferPointer<Float>, _ lag: Int) -> UnsafePointer<Float> {
                            all.baseAddress! + b * frames + k - 1 - lag
                        }
                        func dot(_ p: [Float], _ q: UnsafePointer<Float>) -> Double {
                            var sum: Float = 0
                            vDSP_dotpr(p, 1, q, 1, &sum, vDSP_Length(n))
                            return Double(sum)
                        }
                        for i in 0..<k {
                            vDSP_vmul(weights, 1, at(xr, i), 1, &wr, 1, vDSP_Length(n))
                            vDSP_vmul(weights, 1, at(xi, i), 1, &wi, 1, vDSP_Length(n))
                            r[2 * i] = dot(wr, at(yr, 0)) + dot(wi, at(yi, 0))
                            r[2 * i + 1] = dot(wr, at(yi, 0)) - dot(wi, at(yr, 0))
                            for j in 0..<k {
                                a[2 * (i * k + j)] = dot(wr, at(xr, j)) + dot(wi, at(xi, j))
                                a[2 * (i * k + j) + 1] = dot(wr, at(xi, j)) - dot(wi, at(xr, j))
                            }
                        }
                        let trace = (0..<k).reduce(0.0) { $0 + a[2 * ($1 * k + $1)] }
                        guard trace > 0 else { return }
                        for i in 0..<k { a[2 * (i * k + i)] += trace * 1e-3 / Double(k) + 1e-12 }
                        solve(&a, &r, k)

                        er.withUnsafeMutableBufferPointer { er in ei.withUnsafeMutableBufferPointer { ei in
                            let re = er.baseAddress! + b * frames + k - 1, im = ei.baseAddress! + b * frames + k - 1
                            vDSP_vclr(re, 1, vDSP_Length(n))
                            vDSP_vclr(im, 1, vDSP_Length(n))
                            for i in 0..<k {
                                var gr = Float(r[2 * i]), gi = Float(r[2 * i + 1]), minus = -gi
                                vDSP_vsma(at(xr, i), 1, &gr, re, 1, re, 1, vDSP_Length(n))
                                vDSP_vsma(at(xi, i), 1, &minus, re, 1, re, 1, vDSP_Length(n))
                                vDSP_vsma(at(xi, i), 1, &gr, im, 1, im, 1, vDSP_Length(n))
                                vDSP_vsma(at(xr, i), 1, &gi, im, 1, im, 1, vDSP_Length(n))
                            }
                        } }
                    } }
                } }
            }
        }
        let re = byTime(er, frames), im = byTime(ei, frames)
        return (0..<frames).map { t in
            var spectrum = Spectrum(bins)
            spectrum.re = Array(re[(t * bins)..<((t + 1) * bins)])
            spectrum.im = Array(im[(t * bins)..<((t + 1) * bins)])
            return spectrum
        }
    }

    private static func byFrequency(_ rows: [[Float]]) -> [Float] {
        let flat = rows.flatMap { $0 }, bins = rows[0].count
        var out = [Float](repeating: 0, count: flat.count)
        vDSP_mtrans(flat, 1, &out, 1, vDSP_Length(bins), vDSP_Length(rows.count))
        return out
    }

    private static func byTime(_ flat: [Float], _ frames: Int) -> [Float] {
        var out = [Float](repeating: 0, count: flat.count)
        vDSP_mtrans(flat, 1, &out, 1, vDSP_Length(frames), vDSP_Length(flat.count / frames))
        return out
    }

    /// Gaussian elimination for a small complex system; the answer replaces `r`.
    private static func solve(_ a: inout [Double], _ r: inout [Double], _ k: Int) {
        for p in 0..<k {
            let pr = a[2 * (p * k + p)], pi = a[2 * (p * k + p) + 1]
            let norm = pr * pr + pi * pi
            guard norm > 0 else { continue }
            for row in 0..<k where row != p {
                let nr = a[2 * (row * k + p)], ni = a[2 * (row * k + p) + 1]
                let fr = (nr * pr + ni * pi) / norm, fi = (ni * pr - nr * pi) / norm
                for col in p..<k {
                    let cr = a[2 * (p * k + col)], ci = a[2 * (p * k + col) + 1]
                    a[2 * (row * k + col)] -= fr * cr - fi * ci
                    a[2 * (row * k + col) + 1] -= fr * ci + fi * cr
                }
                let cr = r[2 * p], ci = r[2 * p + 1]
                r[2 * row] -= fr * cr - fi * ci
                r[2 * row + 1] -= fr * ci + fi * cr
            }
        }
        for p in 0..<k {
            let pr = a[2 * (p * k + p)], pi = a[2 * (p * k + p) + 1]
            let norm = pr * pr + pi * pi
            guard norm > 0 else { r[2 * p] = 0; r[2 * p + 1] = 0; continue }
            let cr = r[2 * p], ci = r[2 * p + 1]
            r[2 * p] = (cr * pr + ci * pi) / norm
            r[2 * p + 1] = (ci * pr - cr * pi) / norm
        }
    }

    /// Samples from the app handing over a sound to the microphone hearing it, up to about 0.7 s.
    static func delay(recording: [Float], played: [Float]) -> Int {
        let size = 32_768, hop = size / 2, bins = size / 2
        let fft = RealFFT(size)
        var cross = Spectrum(bins), power = [Float](repeating: 0, count: bins)
        var start = 0
        while start + size <= min(recording.count, played.count) {
            let y = fft.forward(Array(recording[start..<(start + size)])), x = fft.forward(Array(played[start..<(start + size)]))
            // Loud moments, which are mostly the singer, would drown the rest.
            var loudness: Float = 0
            for b in 0..<bins { loudness += y.re[b] * y.re[b] + y.im[b] * y.im[b] }
            let w = 1 / (loudness + 1e-9)
            for b in 0..<bins {
                cross.re[b] += w * (x.re[b] * y.re[b] + x.im[b] * y.im[b])
                cross.im[b] += w * (x.re[b] * y.im[b] - x.im[b] * y.re[b])
                power[b] += w * (x.re[b] * x.re[b] + x.im[b] * x.im[b])
            }
            start += hop
        }
        let mean = power.reduce(0, +) / Float(bins)
        guard mean > 0 else { return 0 }
        for b in 0..<bins {
            cross.re[b] /= power[b] + mean * 1e-3
            cross.im[b] /= power[b] + mean * 1e-3
        }
        let response = fft.inverse(cross)
        return (0..<11_000).max { abs(response[$0]) < abs(response[$1]) } ?? 0
    }
}

struct Spectrum {
    var re: [Float]
    var im: [Float]

    init(_ bins: Int) {
        re = [Float](repeating: 0, count: bins)
        im = re
    }
}

/// A Fourier transform of real sound. DC and the highest frequency are dropped: nothing sung is there.
final class RealFFT {
    private let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup

    init(_ size: Int) {
        self.size = size
        log2n = vDSP_Length(size.trailingZeroBitCount)
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func forward(_ signal: [Float]) -> Spectrum {
        var out = Spectrum(size / 2)
        out.re.withUnsafeMutableBufferPointer { re in
            out.im.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                signal.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                re[0] = 0
                im[0] = 0
            }
        }
        return out
    }

    func inverse(_ spectrum: Spectrum) -> [Float] {
        var spectrum = spectrum
        var out = [Float](repeating: 0, count: size)
        spectrum.re.withUnsafeMutableBufferPointer { re in
            spectrum.im.withUnsafeMutableBufferPointer { im in
                re[0] = 0
                im[0] = 0
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                out.withUnsafeMutableBytes {
                    vDSP_ztoc(&split, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(size / 2))
                }
            }
        }
        var scale = 1 / Float(2 * size)
        vDSP_vsmul(out, 1, &scale, &out, 1, vDSP_Length(size))
        return out
    }
}
