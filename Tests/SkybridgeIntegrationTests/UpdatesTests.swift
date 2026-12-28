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

    @Test func aBuildWithoutAKeyNeverStartsTheUpdater() {
        let updates = Updates(info: [:])
        updates.start()
        #expect(!updates.canCheck && !updates.checksAutomatically)
    }
}
