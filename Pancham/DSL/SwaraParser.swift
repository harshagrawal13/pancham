import Foundation
import os

struct SwaraToken: Equatable, Hashable, Identifiable, Sendable {
    let id: Int
    let glyph: String
    let isKomal: Bool
    let isTivra: Bool
    let isMandra: Bool
    let isTaar: Bool
    let isSustain: Bool
}

enum SwaraMap {
    static let glyphs: [Character: String] = [
        "S": "सा", "s": "सा",
        "R": "रे", "r": "रे",
        "G": "ग",  "g": "ग",
        "M": "म",  "m": "म",
        "P": "प",  "p": "प",
        "D": "ध",  "d": "ध",
        "N": "नि", "n": "नि",
    ]

    static let komals: Set<Character> = ["r", "g", "d", "n"]
}

enum SwaraParser {
    private static let maxCacheEntries = 2048
    private static let cacheLock = OSAllocatedUnfairLock<[String: [SwaraToken]]>(initialState: [:])

    /// Parses a single notation cell (whitespace-separated swara tokens) with thread-safe caching.
    static func parse(cell: String) -> [SwaraToken] {
        let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if let cached = cacheLock.withLock({ $0[trimmed] }) {
            return cached
        }

        let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
        var tokens: [SwaraToken] = []
        tokens.reserveCapacity(parts.count)
        for part in parts {
            if let token = parseToken(part, id: tokens.count) {
                tokens.append(token)
            }
        }

        let parsed = tokens
        cacheLock.withLock { cache in
            if cache.count >= maxCacheEntries {
                cache.removeAll(keepingCapacity: true)
            }
            cache[trimmed] = parsed
        }
        return tokens
    }

    static func parseToken(_ raw: Substring, id: Int = 0) -> SwaraToken? {
        guard !raw.isEmpty else { return nil }

        // Bare "-" or bare "s" denotes avagraha sustain (ऽ).
        // Modified forms like ".s", "^s", or "sa" are treated as Sa, not sustain.
        if raw == "-" || raw == "s" {
            return SwaraToken(
                id: id,
                glyph: "ऽ",
                isKomal: false,
                isTivra: false,
                isMandra: false,
                isTaar: false,
                isSustain: true
            )
        }

        var slice = raw
        var isMandra = false
        var isTaar = false
        var isTivra = false

        // Parse leading octave modifiers (`.` mandra or `^` taar).
        while let first = slice.first, first == "." || first == "^" {
            if first == "." { isMandra = true }
            if first == "^" { isTaar = true }
            slice = slice.dropFirst()
        }

        // Parse trailing modifiers (`'` tivra, and tolerate swapped order like `M'.` or `M'^`).
        while let last = slice.last, last == "'" || last == "." || last == "^" {
            if last == "'" { isTivra = true }
            else if last == "." { isMandra = true }
            else if last == "^" { isTaar = true }
            slice = slice.dropLast()
        }

        // If the token consisted solely of modifier punctuation, preserve it literally instead of dropping.
        guard let base = slice.first else {
            return SwaraToken(
                id: id,
                glyph: String(raw),
                isKomal: false,
                isTivra: false,
                isMandra: false,
                isTaar: false,
                isSustain: false
            )
        }

        // Known multi-character swara spellings (Sa, Re, Ga, Ma, Pa, Dha, Ni) map cleanly to their glyph.
        // Anything else with extra characters is preserved literally so typos aren't silently truncated.
        let lowerSlice = slice.lowercased()
        let knownSpelling: Bool = slice.count == 1 || [
            "sa", "re", "ri", "ga", "ma", "pa", "dha", "dh", "da", "ni", "ne",
        ].contains(lowerSlice)

        if knownSpelling, let glyph = SwaraMap.glyphs[base] {
            return SwaraToken(
                id: id,
                glyph: glyph,
                isKomal: SwaraMap.komals.contains(base),
                isTivra: isTivra,
                isMandra: isMandra,
                isTaar: isTaar,
                isSustain: false
            )
        }

        // Fallback: preserve unknown text literally.
        return SwaraToken(
            id: id,
            glyph: String(slice),
            isKomal: false,
            isTivra: isTivra,
            isMandra: isMandra,
            isTaar: isTaar,
            isSustain: false
        )
    }

    static func clearCache() {
        cacheLock.withLock { $0.removeAll() }
    }
}
