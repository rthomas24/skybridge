import Foundation
import Testing
@testable import Skybridge

@MainActor @Suite struct UpdatesTests {
    private let feed = "https://github.com/rthomas24/skybridge/releases/latest/download/appcast.xml"
    private let key = Data(repeating: 7, count: 32).base64EncodedString()

    @Test func updatesNeedASecureFeedAndAPublicKey() {
        #expect(Updates.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": key]))
        #expect(!Updates.isConfigured([:]))
        #expect(!Updates.isConfigured(["SUFeedURL": feed]))
        #expect(!Updates.isConfigured(["SUPublicEDKey": key]))
        #expect(!Updates.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": ""]))
        #expect(!Updates.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": "not a key"]))
        #expect(!Updates.isConfigured(["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key]))
    }

    @Test func anUpdateFoundInTheBackgroundWaitsUntilItIsSeen() {
        let updates = Updates(info: [:])
        var changes = 0
        updates.waitingChanged = { changes += 1 }
        updates.found("0.2.0")
        updates.found("0.2.0")
        #expect(updates.waiting == "0.2.0" && changes == 1)
        updates.seen()
        #expect(updates.waiting == nil && changes == 2)
    }

    @Test func aBuildWithoutAKeyNeverStartsTheUpdater() {
        let updates = Updates(info: [:])
        updates.start()
        #expect(!updates.canCheck && !updates.checksAutomatically)
    }
}
