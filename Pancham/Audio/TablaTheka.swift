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

/// The bols of the thekas. Dha and Dhin sound both drums; Tin and Na leave the bass out, which is how the ear
/// finds khali. Ge is the bass alone, open; Ke is the bass closed with the flat hand.
enum TablaBol: Equatable, Sendable {
    case dha, dhin, tin, na, ge, ke
    /// A matra the hands leave empty, so the last bol rings on.
    case rest

    /// As it is said.
    var name: String {
        switch self {
        case .dha:  "Dha"
        case .dhin: "Dhin"
        case .tin:  "Tin"
        case .na:   "Na"
        case .ge:   "Ge"
        case .ke:   "Ke"
        case .rest: ""
        }
    }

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
        let ge = TablaStroke(drum: .bayan, key: 24 + take, velocity: velocity)
        let ke = TablaStroke(drum: .bayan, key: 27 + take, velocity: velocity)
        let na = TablaStroke(drum: .dayan, key: 30, velocity: velocity)
        let tin = TablaStroke(drum: .dayan, key: 32 + take, velocity: velocity)
        switch self {
        case .dha:  return [ge, na]
        case .dhin: return [ge, tin]
        case .tin:  return [tin]
        case .na:   return [na]
        case .ge:   return [ge]
        case .ke:   return [ke]
        case .rest: return []
        }
    }
}

extension TaalID {
    /// The theka from the first column of the line, one bol per matra.
    var theka: [TablaBol] {
        switch self {
        case .teentaal:       return Self.teentaalTheka
        case .teentaal_khali: return Array(Self.teentaalTheka[8...] + Self.teentaalTheka[..<8])
        case .deepchandi:     return Self.deepchandiTheka
        case .kaharwa:        return Self.kaharwaTheka
        }
    }

    /// The theka with no melody over it, as a notation of empty lines.
    func thekaAlone(cycles: Int, bpm: Int) -> Composition {
        let lines = (0..<cycles).map { _ in Line(cells: Array(repeating: "", count: matras)) }
        return Composition(title: name, taal: self, bpm: "\(bpm)", sections: [CompositionSection(name: "", lines: lines)])
    }

    private static let teentaalTheka: [TablaBol] = [
        .dha, .dhin, .dhin, .dha,
        .dha, .dhin, .dhin, .dha,
        .dha, .tin,  .tin,  .na,
        .na,  .dhin, .dhin, .dha,
    ]
    private static let deepchandiTheka: [TablaBol] = [
        .dha, .dhin, .rest,
        .dha, .dha,  .tin,  .rest,
        .na,  .tin,  .rest,
        .dha, .dha,  .dhin, .rest,
    ]
    private static let kaharwaTheka: [TablaBol] = [
        .dha, .ge, .na,   .tin,
        .na,  .ke, .dhin, .na,
    ]
}
