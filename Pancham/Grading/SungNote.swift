import Foundation

/// One note of the session as the singer meets it: what to land on, and what it is reached from.
struct SungNote: Sendable, Equatable {
    let alankar: Int
    /// Its place in `AlankarSession.passes`.
    let pass: Int
    let voice: AlankarPass.Voice
    let direction: AlankarPass.Direction
    /// Semitones above Sa.
    let swar: Int
    /// The note sung just before it. Nil after a rest.
    let previous: Int?
    /// Counted in matras from the start of the session.
    let start: Int
    let matras: Int
}

extension AlankarSession {
    static let notes: [SungNote] = {
        var notes: [SungNote] = []
        for (index, pass) in passes.enumerated() {
            var previous: Int?
            var matra = pass.start
            for text in pass.phrases.joined() {
                if let swar = semitones[text] {
                    notes.append(SungNote(alankar: pass.alankar, pass: index, voice: pass.voice, direction: pass.direction,
                                          swar: swar, previous: previous, start: matra, matras: 1))
                    previous = swar
                } else if let held = notes.popLast() {
                    notes.append(SungNote(alankar: held.alankar, pass: held.pass, voice: held.voice, direction: held.direction,
                                          swar: held.swar, previous: held.previous, start: held.start, matras: held.matras + 1))
                }
                matra += 1
            }
        }
        return notes
    }()

    private static let semitones = [".N": -1, "S": 0, "R": 2, "G": 4, "M": 5, "P": 7, "D": 9, "N": 11, "^S": 12, "^R": 14]
}

/// A swar as it is said.
enum SwarName {
    static func of(_ swar: Int) -> String {
        let name = ["Sa", "komal Re", "Re", "komal Ga", "Ga", "Ma", "tivra Ma", "Pa", "komal Dha", "Dha", "komal Ni", "Ni"][((swar % 12) + 12) % 12]
        return swar < 0 ? "low \(name)" : swar >= 12 ? "high \(name)" : name
    }
}
