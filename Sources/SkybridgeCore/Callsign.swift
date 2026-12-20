import Foundation

/// A short, stable token on every task and source that a person or an agent can click,
/// type or say: "go LR". One to three letters, A to Z, always upper case.
///
/// Callsigns are never renumbered and never reused. See `CallsignAllocator`.
public struct Callsign: Hashable, Codable, Sendable, CustomStringConvertible, Comparable {
    public let rawValue: String

    /// Accepts any casing and surrounding whitespace. Returns nil unless the result is
    /// one to three ASCII letters and is not a reserved command word.
    public init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard Callsign.isWellFormed(trimmed), !Callsign.reservedWords.contains(trimmed) else {
            return nil
        }
        self.rawValue = trimmed
    }

    init(unchecked rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    /// How to say it aloud without ambiguity: "LR" is "Lima Romeo".
    public var spoken: String {
        rawValue.compactMap { Callsign.phonetic[$0] }.joined(separator: " ")
    }

    public static func < (lhs: Callsign, rhs: Callsign) -> Bool {
        (lhs.rawValue.count, lhs.rawValue) < (rhs.rawValue.count, rhs.rawValue)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Callsign(raw) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Not a valid callsign: \(raw)")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static let maxLength = 3
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    /// Words the command line gives another meaning to, plus short words that would be
    /// misheard as an answer. These are never issued as callsigns.
    public static let reservedWords: Set<String> = [
        "GO", "MAP", "NO", "OK", "YES", "ON", "OFF", "UP", "TO", "IN", "IT", "IS", "IF",
        "OR", "AND", "NOT", "ALL", "END", "RUN", "CUT",
    ]

    static func isWellFormed(_ candidate: String) -> Bool {
        (1...maxLength).contains(candidate.count)
            && candidate.allSatisfy { $0.isASCII && $0.isLetter && $0.isUppercase }
    }

    static let phonetic: [Character: String] = [
        "A": "Alfa", "B": "Bravo", "C": "Charlie", "D": "Delta", "E": "Echo",
        "F": "Foxtrot", "G": "Golf", "H": "Hotel", "I": "India", "J": "Juliett",
        "K": "Kilo", "L": "Lima", "M": "Mike", "N": "November", "O": "Oscar",
        "P": "Papa", "Q": "Quebec", "R": "Romeo", "S": "Sierra", "T": "Tango",
        "U": "Uniform", "V": "Victor", "W": "Whiskey", "X": "X-ray", "Y": "Yankee",
        "Z": "Zulu",
    ]
}

/// Issues callsigns and remembers every one it has ever issued.
///
/// Guarantees, all covered by tests:
/// - **Stable.** Allocating or retiring one callsign never changes another.
/// - **Never renumbered, never reused.** A retired callsign stays reserved, so "LR" can
///   never come to mean a different window later in the same workspace.
/// - **Deterministic.** The same sequence of requests yields the same callsigns.
/// - **Pronounceable.** Letters only, spoken with the NATO alphabet (`Callsign.spoken`).
///
/// Tasks get one letter where possible ("L" for Launch); sources get two, starting with
/// their task's letter where there is one ("LP" for the Launch plan).
public struct CallsignAllocator: Codable, Sendable, Equatable {
    public enum Kind: Sendable { case task, source }

    private var issued: Set<String> = []

    public init() {}

    /// Rebuilds an allocator that already knows these callsigns, for restoring a workspace.
    public init(reserving existing: some Sequence<Callsign>) {
        issued = Set(existing.map(\.rawValue))
    }

    public var allIssued: [Callsign] {
        issued.map(Callsign.init(unchecked:)).sorted()
    }

    public func isIssued(_ callsign: Callsign) -> Bool {
        issued.contains(callsign.rawValue)
    }

    /// - Parameters:
    ///   - hint: A label to draw mnemonic letters from, such as the user's alias or the app
    ///     name. Only its ASCII letters are ever used, so an untrusted title is harmless
    ///     here, but prefer a trusted label so a page cannot choose its own callsign.
    ///   - prefix: The owning task's callsign, for sources.
    public mutating func allocate(
        _ kind: Kind, hint: String? = nil, prefix: Callsign? = nil
    ) -> Callsign {
        for candidate in candidates(kind, hint: hint, prefix: prefix)
        where isAvailable(candidate) {
            issued.insert(candidate)
            return Callsign(unchecked: candidate)
        }
        // 26 + 676 + 17,576 tokens minus a few reserved words. Unreachable in practice.
        preconditionFailure("Callsign space exhausted")
    }

    /// Marks a callsign as no longer in use. It stays reserved for good.
    public mutating func retire(_ callsign: Callsign) {
        issued.insert(callsign.rawValue)
    }

    private func isAvailable(_ candidate: String) -> Bool {
        Callsign.isWellFormed(candidate)
            && !Callsign.reservedWords.contains(candidate)
            && !issued.contains(candidate)
    }

    private func candidates(_ kind: Kind, hint: String?, prefix: Callsign?) -> [String] {
        let words = CallsignAllocator.words(in: hint ?? "")
        let letters = words.joined()
        var result: [String] = []

        switch kind {
        case .task:
            // "Launch" → L, then A, U, N…, then LA, LU…
            result += letters.map { String($0) }
            if let first = letters.first {
                result += letters.dropFirst().map { "\(first)\($0)" }
            }
            result += Callsign.alphabet.map { String($0) }
        case .source:
            if let lead = prefix?.rawValue.first {
                // Task L + "Signed plan" → LS, LP, then LI, LG…
                result += words.compactMap(\.first).map { "\(lead)\($0)" }
                result += letters.map { "\(lead)\($0)" }
                result += Callsign.alphabet.map { "\(lead)\($0)" }
            }
            if words.count >= 2, let a = words[0].first, let b = words[1].first {
                result.append("\(a)\(b)")
            }
            if let first = letters.first {
                result += letters.dropFirst().map { "\(first)\($0)" }
            }
        }

        // Deterministic fallback: every two-letter token, then every three-letter token.
        for a in Callsign.alphabet {
            for b in Callsign.alphabet { result.append("\(a)\(b)") }
        }
        for a in Callsign.alphabet {
            for b in Callsign.alphabet {
                for c in Callsign.alphabet { result.append("\(a)\(b)\(c)") }
            }
        }
        return result
    }

    private static func words(in hint: String) -> [String] {
        hint.uppercased()
            .split(whereSeparator: { !($0.isASCII && $0.isLetter) })
            .map(String.init)
    }

    // Encoded as a sorted array so saved workspaces are stable across runs.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        issued = Set(try container.decode([String].self).filter(Callsign.isWellFormed))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(issued.sorted())
    }
}
