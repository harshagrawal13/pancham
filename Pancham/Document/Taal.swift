import Foundation

/// Supported Hindustani classical taals with zero-allocation static lookup tables.
enum TaalID: String, CaseIterable, Codable, Identifiable, Sendable {
    case teentaal
    case teentaal_khali
    case deepchandi
    case kaharwa

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .teentaal:       return "Teentaal (16)"
        case .teentaal_khali: return "Teentaal — from Khali (16)"
        case .deepchandi:     return "Deepchandi (14)"
        case .kaharwa:        return "Keherwa (8)"
        }
    }

    var name: String {
        switch self {
        case .teentaal, .teentaal_khali: return "Teentaal"
        case .deepchandi:                return "Deepchandi"
        case .kaharwa:                   return "Keherwa"
        }
    }

    var matras: Int {
        switch self {
        case .teentaal, .teentaal_khali: return 16
        case .deepchandi:                return 14
        case .kaharwa:                   return 8
        }
    }

    var vibhags: [Int] {
        switch self {
        case .teentaal, .teentaal_khali: return Self.teentaalVibhags
        case .deepchandi:                return Self.deepchandiVibhags
        case .kaharwa:                   return Self.kaharwaVibhags
        }
    }

    /// 0-based matra indices that end a vibhag (excluding the final matra of the cycle).
    var vibhagEndIndices: Set<Int> {
        switch self {
        case .teentaal, .teentaal_khali: return Self.teentaalVibhagEnds
        case .deepchandi:                return Self.deepchandiVibhagEnds
        case .kaharwa:                   return Self.kaharwaVibhagEnds
        }
    }

    /// Sam (`X`), tali (`2`, `3`), and khali (`0`) markers per matra.
    var markers: [String] {
        switch self {
        case .teentaal:       return Self.teentaalMarkers
        case .teentaal_khali: return Self.teentaalKhaliMarkers
        case .deepchandi:     return Self.deepchandiMarkers
        case .kaharwa:        return Self.kaharwaMarkers
        }
    }

    /// Display beat numbers per column (starts at 9 for Teentaal from Khali).
    var beatNumbers: [Int] {
        switch self {
        case .teentaal:       return Self.teentaalBeats
        case .teentaal_khali: return Self.teentaalKhaliBeats
        case .deepchandi:     return Self.deepchandiBeats
        case .kaharwa:        return Self.kaharwaBeats
        }
    }

    /// True if a metronome/theka cycle is defined for this taal.
    var hasTheka: Bool { true }

    // MARK: - Precomputed Static Tables

    private static let teentaalBeats = Array(1...16)
    private static let teentaalKhaliBeats = Array(1...16)
    private static let deepchandiBeats = Array(1...14)
    private static let kaharwaBeats = Array(1...8)

    private static let teentaalVibhags = [4, 4, 4, 4]
    private static let deepchandiVibhags = [3, 4, 3, 4]
    private static let kaharwaVibhags = [4, 4]

    private static let teentaalVibhagEnds: Set<Int> = [3, 7, 11]
    private static let deepchandiVibhagEnds: Set<Int> = [2, 6, 9]
    private static let kaharwaVibhagEnds: Set<Int> = [3]

    private static let teentaalMarkers = [
        "X", "", "", "", "2", "", "", "", "0", "", "", "", "3", "", "", "",
    ]
    private static let teentaalKhaliMarkers = [
        "0", "", "", "", "3", "", "", "", "X", "", "", "", "2", "", "", "",
    ]
    private static let deepchandiMarkers = [
        "X", "", "", "2", "", "", "", "0", "", "", "3", "", "", "",
    ]
    private static let kaharwaMarkers = [
        "X", "", "", "", "0", "", "", "",
    ]
}
