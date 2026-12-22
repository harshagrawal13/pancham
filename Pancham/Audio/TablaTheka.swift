import Foundation

/// One recorded stroke in `tabla.sf2`, on the key `Tools/build_tabla_sf2.py` gives it.
struct TablaStroke: Equatable, Sendable {
    enum Drum: Sendable {
        case dayan   // the right-hand drum, tuned to Sa
        case bayan   // the bass drum, always at its recorded pitch
    }

    let drum: Drum
    let key: UInt8
    let velocity: UInt8
}

/// The bols of the Teentaal theka. Dha and Dhin sound both drums; Tin and Ta leave the bass out, which is
/// how the ear finds khali.
enum TablaBol: Equatable, Sendable {
    case dha, dhin, tin, ta

    /// The strokes that sound this bol, stressed on sam and lighter off the vibhag's first beat. `beat` counts
    /// matras from the start of the piece: it rotates the recorded takes and varies the touch slightly, so that
    /// neighbouring strokes never sound identical.
    func strokes(marker: String, beat: Int) -> [TablaStroke] {
        let stress = switch marker {
        case "X": 112
        case "":  92
        default:  102
        }
        let velocity = UInt8(stress + [0, -4, 3, -2, 4][beat % 5])
        let take = UInt8(beat % 3)
        let dayan = TablaStroke(drum: .dayan, key: self == .dha || self == .ta ? 30 : 32 + take, velocity: velocity)
        let bayan = TablaStroke(drum: .bayan, key: 24 + take, velocity: velocity)
        return self == .dha || self == .dhin ? [bayan, dayan] : [dayan]
    }
}

extension TaalID {
    /// The theka from the first column of the line, or nil if this taal has none.
    var theka: [TablaBol]? {
        switch self {
        case .teentaal:            return Self.teentaalTheka
        case .teentaal_khali:      return Array(Self.teentaalTheka[8...] + Self.teentaalTheka[..<8])
        case .deepchandi, .kaharwa: return nil
        }
    }

    private static let teentaalTheka: [TablaBol] = [
        .dha, .dhin, .dhin, .dha,
        .dha, .dhin, .dhin, .dha,
        .dha, .tin,  .tin,  .ta,
        .ta,  .dhin, .dhin, .dha,
    ]
}
