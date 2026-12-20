import CryptoKit
import Foundation

/// Text that came from inside a source: a window title, page content, OCR output,
/// a document name. A web page or document author controls it, so Skybridge treats it
/// as data to display and never as something to act on.
///
/// The type is deliberately awkward to misuse:
/// - it is not a `String` and cannot be built from a string literal;
/// - the only way out is `displayText`, which is sanitised for drawing;
/// - nothing in the command pipeline accepts it (see `CommandGate`).
public struct UntrustedText: Hashable, Codable, Sendable {
    private let storage: String

    public init(_ raw: String) {
        self.storage = raw
    }

    /// A comparison key for reconnecting windows without saving document titles.
    /// This is pseudonymous, not encryption. Never use it to grant capture.
    public var comparisonKey: Data? {
        isEmpty ? nil : Data(SHA256.hash(data: Data(storage.precomposedStringWithCanonicalMapping.utf8)))
    }

    public var isEmpty: Bool {
        storage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sanitised text for drawing in Skybridge chrome. Never feed this to `CommandParser`.
    public var displayText: String { displayText(maxLength: 200) }

    /// Control characters, bidirectional overrides and zero-width characters are removed
    /// so source text cannot visually reorder or hide itself; line breaks become spaces so
    /// it cannot fake a second line of Skybridge chrome; long text is truncated.
    public func displayText(maxLength: Int) -> String {
        var scalars = String.UnicodeScalarView()
        var lastWasSpace = false
        for scalar in storage.unicodeScalars {
            if UntrustedText.isStripped(scalar) { continue }
            let isSpace = scalar.properties.isWhitespace
                || scalar.properties.generalCategory == .control
            if isSpace {
                if !lastWasSpace { scalars.append(" ") }
                lastWasSpace = true
            } else {
                scalars.append(scalar)
                lastWasSpace = false
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        guard maxLength > 0, cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength - 1)) + "…"
    }

    private static func isStripped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B...0x200F,  // zero-width characters, LRM, RLM
             0x202A...0x202E,  // bidirectional embeddings and overrides
             0x2060...0x2069,  // word joiner, invisible operators, bidi isolates
             0xFEFF:           // byte-order mark
            return true
        default:
            return scalar.properties.generalCategory == .format
        }
    }
}
