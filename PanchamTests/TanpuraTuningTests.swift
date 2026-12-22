import XCTest

final class TanpuraTuningTests: XCTestCase {
    /// Every Sa either screen offers must come out as that note, or that note an octave or more below.
    func testEverySaIsInTuneAtANaturalSpeed() {
        for tonic in 45...72 {
            let tuning = TanpuraTuning(tonicMidi: tonic, firstString: .pa)
            let sounding = Double(tuning.recordedSa) + 12 * log2(tuning.rate)
            XCTAssertEqual(sounding, Double(tuning.sa), accuracy: 0.001)
            XCTAssertEqual((tonic - tuning.sa) % 12, 0, "Sa \(tonic)")
            XCTAssertLessThanOrEqual(tuning.sa, tonic)
            XCTAssert((0.78...1.2).contains(tuning.rate), "Sa \(tonic) plays at \(tuning.rate)")
        }
    }

    func testCSharpUsesTheRecordingAsItIs() {
        for tonic in [49, 61] {
            let tuning = TanpuraTuning(tonicMidi: tonic, firstString: .ma)
            XCTAssertEqual(tuning.loopName, "tanpura-ma-49")
            XCTAssertEqual(tuning.rate, 1)
        }
    }
}
