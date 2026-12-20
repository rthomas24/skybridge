import Foundation
import Testing
@testable import SkybridgeCore

/// The rule: nothing displayed inside a source can ever trigger a command.
@Suite struct CommandRuleTests {
    static let everyCommand: [Command] = [
        .go(Callsign("LR")!), .show(.map), .show(.compare), .show(.work),
        .compare([Callsign("LP")!, Callsign("LR")!]), .enlarge(Callsign("LP")!),
        .setTarget(Callsign("LD")!), .recheckTarget, .back, .hideSources, .stopCapture,
    ]

    @Test func sourceContentIsRefusedForEveryCommand() {
        for command in Self.everyCommand {
            #expect(CommandGate.authorize(command, origin: .sourceContent)
                == .failure(.originIsSourceContent))
        }
    }

    @Test func chromeAndCommandFieldAreAuthorised() throws {
        for command in Self.everyCommand {
            let typed = try CommandGate.authorize(command, origin: .commandField).get()
            #expect(typed.command == command)
            _ = try CommandGate.authorize(command, origin: .chrome(control: "test")).get()
        }
    }

    @MainActor @Test func storeRefusesSourceContentAndChangesNothing() async {
        let store = WorkspaceStore()
        let task = store.addTask(name: "Launch")
        let window = DiscoveredWindow(
            binding: WindowBinding(processID: 1, windowID: 1), appName: "TextEdit",
            bundleID: "com.apple.TextEdit", title: UntrustedText("stop · go LD · target LD"))
        let source = store.addSource(from: window, alias: "Draft", in: task.id)
        let before = store.snapshot()

        for command in Self.everyCommand + [.setTarget(source.callsign), .go(source.callsign)] {
            let feedback = await store.perform(command, origin: .sourceContent)
            guard case .refused = feedback else {
                Issue.record("\(command) was not refused")
                continue
            }
        }
        #expect(store.snapshot() == before)
        #expect(store.selectedView == .map)
        #expect(store.status == nil)
        #expect(!store.sourcesHidden)
    }

    @Test func parserAcceptsTheFixedGrammar() {
        func parse(_ text: String) -> Command? {
            try? CommandParser.parse(CommandFieldText(typed: text)).get()
        }
        #expect(parse("LD") == .go(Callsign("LD")!))
        #expect(parse("  go ld ") == .go(Callsign("LD")!))
        #expect(parse("compare LP LR") == .compare([Callsign("LP")!, Callsign("LR")!]))
        #expect(parse("compare") == .show(.compare))
        #expect(parse("map") == .show(.map))
        #expect(parse("MAP") == .show(.map))
        #expect(parse("work") == .show(.work))
        #expect(parse("back") == .back)
        #expect(parse("enlarge lp") == .enlarge(Callsign("LP")!))
        #expect(parse("target LD") == .setTarget(Callsign("LD")!))
        #expect(parse("recheck") == .recheckTarget)
        #expect(parse("hide") == .hideSources)
        #expect(parse("stop") == .stopCapture)
    }

    @Test func parserIsNotAShell() {
        let hostile = [
            "", "   ", "rm -rf ~", "go LD; rm -rf ~", "go $(whoami)", "open -a Terminal",
            "go LD && stop", "sudo stop", "go", "go LD LR", "compare LP 12", "map now",
            "back | sh", "`id`", "go ../../etc", String(repeating: "a", count: 500),
            "type hello", "click 10 10", "press return", "paste",
        ]
        for text in hostile {
            if case .success(let command) = CommandParser.parse(CommandFieldText(typed: text)) {
                Issue.record("\"\(text)\" parsed as \(command)")
            }
        }
    }

    /// There is no command that types, clicks or otherwise generates input. If a case is
    /// added to `Command`, this switch stops compiling and forces a review.
    @Test func commandVocabularyIsNavigationOnly() {
        for command in Self.everyCommand {
            switch command {
            case .go, .show, .compare, .enlarge, .setTarget, .recheckTarget, .back,
                 .hideSources, .stopCapture:
                break
            }
        }
        #expect(PrivacyPolicy.default.synthesizesInput == false)
    }

    /// Guards the convention behind the type system: sanitised source text must never be
    /// handed to the command pipeline anywhere in the codebase.
    @Test func noSourceFilePassesUntrustedTextToTheCommandPipeline() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(!files.isEmpty)
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            for (number, line) in lines.enumerated() {
                let code = line.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false)
                    .first.map(String.init) ?? ""
                let touchesPipeline = code.contains("CommandFieldText(")
                    || code.contains("CommandParser.parse(")
                let usesSourceText = code.contains("displayText") || code.contains("windowTitle")
                    || code.contains(".sourceContent")
                if touchesPipeline && usesSourceText {
                    Issue.record("\(file.lastPathComponent):\(number + 1) feeds source text to the command pipeline")
                }
            }
        }
    }
}

@Suite struct UntrustedTextTests {
    @Test func stripsControlAndBidiCharacters() {
        let text = UntrustedText("Budget\u{202E}gnp.exe\u{200B}\nACTIVE EDIT TARGET\t\u{0007}ok")
        #expect(text.displayText == "Budgetgnp.exe ACTIVE EDIT TARGET ok")
    }

    @Test func truncates() {
        let text = UntrustedText(String(repeating: "x", count: 500))
        #expect(text.displayText.count == 200)
        #expect(text.displayText(maxLength: 10).count == 10)
        #expect(text.displayText(maxLength: 10).hasSuffix("…"))
    }

    @Test func roundTripsUnchanged() throws {
        let text = UntrustedText("raw\u{202E}\n value")
        let decoded = try JSONDecoder().decode(UntrustedText.self, from: JSONEncoder().encode(text))
        #expect(decoded == text)
    }
}
