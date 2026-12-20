import Foundation
import Testing
@testable import SkybridgeCore

@Suite struct CallsignTests {
    @Test func normalisesAndValidates() {
        #expect(Callsign(" lr ")?.rawValue == "LR")
        #expect(Callsign("L")?.rawValue == "L")
        #expect(Callsign("") == nil)
        #expect(Callsign("ABCD") == nil)
        #expect(Callsign("L1") == nil)
        #expect(Callsign("É") == nil)
        #expect(Callsign("L R") == nil)
    }

    @Test func reservedWordsAreNeverCallsigns() {
        for word in Callsign.reservedWords {
            #expect(Callsign(word) == nil)
        }
        var allocator = CallsignAllocator()
        // "Go" would naturally yield G then GO; GO must be skipped.
        let first = allocator.allocate(.task, hint: "Go")
        let second = allocator.allocate(.task, hint: "Go")
        #expect(first.rawValue == "G")
        #expect(second.rawValue != "GO")
        #expect(!Callsign.reservedWords.contains(second.rawValue))
    }

    @Test func spokenFormUsesPhoneticAlphabet() {
        #expect(Callsign("LR")?.spoken == "Lima Romeo")
    }

    @Test func mnemonicFromTaskAndAlias() {
        var allocator = CallsignAllocator()
        let launch = allocator.allocate(.task, hint: "Launch")
        #expect(launch.rawValue == "L")
        #expect(allocator.allocate(.source, hint: "Plan", prefix: launch).rawValue == "LP")
        #expect(allocator.allocate(.source, hint: "Revision", prefix: launch).rawValue == "LR")
        // Same hint again gets a different, still unique callsign.
        let again = allocator.allocate(.source, hint: "Plan", prefix: launch)
        #expect(again.rawValue != "LP")
        #expect(again.rawValue.hasPrefix("L"))
    }

    @Test func neverIssuesDuplicates() {
        var allocator = CallsignAllocator()
        var seen = Set<Callsign>()
        for index in 0..<1500 {
            let callsign = allocator.allocate(
                index % 3 == 0 ? .task : .source, hint: index % 2 == 0 ? "Safari window" : nil)
            #expect(seen.insert(callsign).inserted, "duplicate \(callsign)")
            #expect((1...3).contains(callsign.rawValue.count))
        }
    }

    @Test func existingCallsignsNeverChangeWhenOthersComeAndGo() {
        var allocator = CallsignAllocator()
        let a = allocator.allocate(.source, hint: "Budget")
        let b = allocator.allocate(.source, hint: "Notes")
        allocator.retire(a)
        let c = allocator.allocate(.source, hint: "Budget")
        // Retired callsigns are never reused, so "a" can never mean a different window.
        #expect(c != a)
        #expect(c != b)
        #expect(allocator.isIssued(a))
        #expect(allocator.isIssued(b))
    }

    @Test func deterministic() {
        func run() -> [Callsign] {
            var allocator = CallsignAllocator()
            return ["Launch", "Launch", "Mail", nil, "Numbers budget", nil].map {
                allocator.allocate(.source, hint: $0)
            }
        }
        #expect(run() == run())
    }

    @Test func hostileHintsOnlyContributeLetters() {
        var allocator = CallsignAllocator()
        let callsign = allocator.allocate(.source, hint: "rm -rf ~ ; $(curl evil) \u{202E}")
        #expect(Callsign.isWellFormed(callsign.rawValue))
        let empty = allocator.allocate(.source, hint: "1234 !!! 北京")
        #expect(Callsign.isWellFormed(empty.rawValue))
    }

    @Test func survivesEncodingWithRetiredCallsigns() throws {
        var allocator = CallsignAllocator()
        let kept = allocator.allocate(.task, hint: "Launch")
        let retired = allocator.allocate(.source, hint: "Plan", prefix: kept)
        allocator.retire(retired)
        let decoded = try JSONDecoder().decode(
            CallsignAllocator.self, from: JSONEncoder().encode(allocator))
        #expect(decoded == allocator)
        var restored = decoded
        #expect(restored.allocate(.source, hint: "Plan", prefix: kept) != retired)
    }

    @Test func decodingRejectsInvalidCallsign() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Callsign.self, from: Data("\"go\"".utf8))
        }
    }
}
