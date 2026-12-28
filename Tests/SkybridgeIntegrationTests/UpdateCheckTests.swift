import Foundation
import Testing
@testable import Skybridge

@MainActor @Suite struct UpdateCheckTests {
    private func body(_ tag: String) -> Data { Data(#"{"tag_name":"\#(tag)","html_url":"https://example.com/x"}"#.utf8) }

    @Test func comparesVersionsAsNumbers() {
        func outcome(_ tag: String, _ installed: String) -> UpdateCheck.Outcome {
            UpdateCheck.outcome(status: 200, body: body(tag), installed: installed)
        }
        #expect(outcome("v0.2.0", "0.1.0") == .newer("0.2.0"))
        #expect(outcome("v0.10.0", "0.9.0") == .newer("0.10.0"))
        #expect(outcome("v0.1.0", "0.1.0") == .current)
        #expect(outcome("v0.1", "0.1.0") == .current)
        #expect(outcome("v0.1.0", "0.2.0") == .current)
    }

    @Test func anythingUnexpectedIsAFailureNotAnUpdate() {
        for tag in ["", "v", "latest", "v1.x", "v1.2.3.4", "v1..2", "v2.0.0-beta", "v-1"] {
            #expect(UpdateCheck.outcome(status: 200, body: body(tag), installed: "0.1.0") == .failed, "\(tag)")
        }
        #expect(UpdateCheck.outcome(status: 200, body: Data("<html>".utf8), installed: "0.1.0") == .failed)
        #expect(UpdateCheck.outcome(status: 403, body: body("v9.0.0"), installed: "0.1.0") == .failed)
        #expect(UpdateCheck.outcome(status: 404, body: Data(), installed: "0.1.0") == .unpublished)
    }

    @Test func nothingIsRequestedUntilTheDailyCheckIsSwitchedOn() async throws {
        let name = "UpdateCheckTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var asked: [URL] = []
        let answer = body("v0.2.0")
        let updates = UpdateCheck(installed: "0.1.0", defaults: defaults) { asked.append($0); return (200, answer) }
        let start = Date(timeIntervalSince1970: 1_000_000)

        #expect(await updates.checkIfDue(now: start) == nil)
        #expect(asked.isEmpty)

        defaults.set(true, forKey: UpdateCheck.automaticKey)
        #expect(await updates.checkIfDue(now: start) == "0.2.0")
        #expect(updates.title == "Update to 0.2.0…")
        #expect(await updates.checkIfDue(now: start + 3600) == nil)
        #expect(asked == [UpdateCheck.latest])

        // The next day it looks again, but does not repeat itself about the same version.
        #expect(await updates.checkIfDue(now: start + 90_000) == nil)
        #expect(asked.count == 2)
    }

    @Test func aFailedCheckKeepsAnUpdateItAlreadyFound() async {
        var answers: [(status: Int, body: Data)] = [(200, body("v0.2.0")), (500, Data())]
        let updates = UpdateCheck(installed: "0.1.0") { _ in answers.removeFirst() }
        #expect(await updates.check() == .newer("0.2.0"))
        #expect(await updates.check() == .failed)
        #expect(updates.available == "0.2.0")
    }
}
