import CoreGraphics
import Foundation
import SkybridgeCore
@testable import SkybridgeNavigation

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A deterministic generator (SplitMix64), so a failing sequence can be replayed by seed.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Fixture {
    static let ownPID: Int32 = 1
    static let targetPID: Int32 = 100
    static let otherPID: Int32 = 200
    static let windowID: UInt32 = 7
    static let frame = CGRect(x: 40, y: 60, width: 800, height: 600)
    static let otherFrame = CGRect(x: 300, y: 200, width: 640, height: 480)

    static func window(
        frame: CGRect = Fixture.frame, title: String? = "Launch — Internal",
        document: String? = "file:///launch-internal.rtf", role: String = "AXWindow",
        subrole: String? = "AXStandardWindow", isModal: Bool? = false, hasSheet: Bool? = false
    ) -> AXWindowReading {
        AXWindowReading(
            frame: frame, title: title.map(UntrustedText.init),
            document: document.map(UntrustedText.init), role: role, subrole: subrole,
            isModal: isModal, hasSheet: hasSheet, isMinimized: false)
    }

    static func body(
        frame: CGRect = Fixture.frame, role: String = "AXTextArea", subrole: String? = nil,
        selected: String? = "240 seats"
    ) -> AXElementReading {
        AXElementReading(
            role: role, subrole: subrole, label: UntrustedText("Body"), isEnabled: true,
            isValueSettable: true, windowFrame: frame, topLevelRole: "AXWindow",
            selectedRangeLocation: 10, selectedRangeLength: selected?.count ?? 0,
            selectedText: selected.map(UntrustedText.init))
    }

    /// Everything agrees: the target app is in front with the caret in the document body.
    static func goodAccessibility() -> AccessibilityReading {
        let window = window()
        return AccessibilityReading(
            focusedApplicationPID: targetPID, windows: [window], focusedWindow: window,
            focusedElement: body())
    }

    static func goodList(front: Int32? = Fixture.targetPID) -> WindowListReading {
        WindowListReading(
            ownPID: ownPID, targetPID: targetPID, frontmostPID: front, targetProcessRunning: true,
            targetWindowExists: true, targetWindowOnScreen: true, targetWindowFrame: frame,
            targetWindowIsTopmostOfApp: true)
    }

    static func reading(
        list: WindowListReading = goodList(), state: AccessibilityState = .available,
        accessibility: AccessibilityReading? = goodAccessibility()
    ) -> FocusReading {
        FocusReading(windowList: list, accessibilityState: state, accessibility: accessibility)
    }

    static let fullFacts = Set(CheckedFact.allCases)

    static func target(_ id: SourceID = SourceID()) -> TargetDescriptor {
        TargetDescriptor(sourceID: id, appName: "TextEdit", alias: "Launch — Internal")
    }

    static func evidence(
        _ facts: Set<CheckedFact> = fullFacts, _ method: EvidenceMethod = .accessibility, at: Date
    ) -> FocusEvidence {
        FocusEvidence(facts: facts, method: method, checkedAt: at)
    }
}

/// A scripted Mac: every seam the Navigation feature has to the outside world, in memory.
/// Nothing here touches the real window server, Accessibility or any other app.
@MainActor
final class FakeDesktop: WindowListQuerying, AccessibilityQuerying, ApplicationActivating,
    WorkspaceEventObserving
{
    enum ActivationBehaviour { case obeys, ignores, refuses, appOnlyNotWindow }

    var clock = t0
    var frontPID: Int32? = Fixture.ownPID
    var running: Set<Int32> = [Fixture.targetPID, Fixture.otherPID]
    var windowExists = true
    var windowOnScreen = true
    var windowTopmost = true
    var windowFrame = Fixture.frame

    var trusted = false
    var promptCount = 0
    var accessibility: AccessibilityReading? = Fixture.goodAccessibility()
    var readCount = 0
    var raiseCount = 0
    var raiseSucceeds = true
    /// Raises the app undoes before one finally holds. Nil: raising changes nothing.
    var raisesUndone: Int?
    var observedPID: Int32?
    private var axHandler: (@MainActor (AXSignal) -> Void)?
    private var workspaceHandler: (@MainActor (WorkspaceSignal) -> Void)?

    var activationBehaviour = ActivationBehaviour.obeys
    var settleAfter: Date?
    var activationRequests: [Int32] = []

    var environment: NavigationEnvironment {
        NavigationEnvironment(
            windowList: self, accessibility: self, applications: self, workspaceEvents: self,
            now: { [unowned self] in self.clock },
            sleep: { [unowned self] seconds in self.clock = self.clock.addingTimeInterval(seconds) },
            runsTimers: false)
    }

    func advance(_ seconds: TimeInterval) { clock = clock.addingTimeInterval(seconds) }

    // WindowListQuerying
    func reading(for binding: WindowBinding) -> WindowListReading {
        if let settleAfter, clock >= settleAfter {
            frontPID = binding.processID
            windowTopmost = true
        }
        return WindowListReading(
            ownPID: Fixture.ownPID, targetPID: binding.processID, frontmostPID: frontPID,
            targetProcessRunning: running.contains(binding.processID),
            targetWindowExists: windowExists && binding.windowID == Fixture.windowID,
            targetWindowOnScreen: windowOnScreen, targetWindowFrame: windowFrame,
            targetWindowIsTopmostOfApp: windowTopmost)
    }

    // AccessibilityQuerying
    var isTrusted: Bool { trusted }
    func promptForTrust() { promptCount += 1 }
    func read(pid: Int32) -> AccessibilityReading? {
        readCount += 1
        return trusted ? accessibility : nil
    }
    func focusedWindowMatches(pid: Int32, frame: CGRect) -> Bool { windowTopmost == true }
    func raiseWindow(pid: Int32, frame: CGRect) -> Bool {
        raiseCount += 1
        if let raisesUndone, raiseCount > raisesUndone { windowTopmost = true }
        return raiseSucceeds
    }
    func startObserving(
        pid: Int32, windowFrame: CGRect?, handler: @escaping @MainActor (AXSignal) -> Void
    ) -> Bool {
        guard trusted else { return false }
        observedPID = pid
        axHandler = handler
        return true
    }
    func stopObserving() {
        observedPID = nil
        axHandler = nil
    }
    func send(_ signal: AXSignal) { axHandler?(signal) }

    // ApplicationActivating
    func requestActivation(pid: Int32) -> Bool {
        activationRequests.append(pid)
        switch activationBehaviour {
        case .obeys:
            frontPID = pid
            windowTopmost = true
            windowOnScreen = true
            return true
        case .appOnlyNotWindow:
            frontPID = pid
            windowTopmost = false
            return true
        case .ignores:
            return true
        case .refuses:
            return false
        }
    }

    // WorkspaceEventObserving
    func start(handler: @escaping @MainActor (WorkspaceSignal) -> Void) { workspaceHandler = handler }
    func stop() { workspaceHandler = nil }
    func send(_ signal: WorkspaceSignal) { workspaceHandler?(signal) }

    /// The person (or the agent) clicks into the target document.
    func bringTargetToFront() {
        frontPID = Fixture.targetPID
        send(.appActivated(pid: Fixture.targetPID, name: "TextEdit", bundleID: "com.apple.TextEdit"))
    }

    func switchToOtherApp(name: String = "Finder", bundleID: String = "com.apple.finder") {
        frontPID = Fixture.otherPID
        send(.appActivated(pid: Fixture.otherPID, name: name, bundleID: bundleID))
    }
}

/// A store with one task and one bound source, with the Navigation feature installed
/// against a `FakeDesktop`.
@MainActor
struct Rig {
    let desktop = FakeDesktop()
    let store = WorkspaceStore()
    let controller: LiveStatusController
    let task: WorkTask
    let source: Source

    init(accessibility: Bool = false, bundleID: String = "com.apple.TextEdit") {
        desktop.trusted = accessibility
        store.privacy.usesAccessibilityForFocusEvidence = accessibility
        task = store.addTask(name: "Launch")
        let window = DiscoveredWindow(
            binding: WindowBinding(processID: Fixture.targetPID, windowID: Fixture.windowID),
            appName: "TextEdit", bundleID: bundleID, title: UntrustedText("Launch — Internal"))
        source = store.addSource(from: window, alias: "Launch — Internal", in: task.id)
        controller = NavigationFeature.install(into: store, environment: desktop.environment)
    }

    /// Lets queued events reach the controller, and any held recheck finish.
    func settle() async {
        for _ in 0..<40 { await Task.yield() }
        await controller.armedCheck?.value
        for _ in 0..<40 { await Task.yield() }
    }

    @discardableResult
    func chooseTarget() async -> CommandFeedback {
        let feedback = await store.perform(
            .setTarget(source.callsign), origin: .chrome(control: "test"))
        desktop.advance(0.1)
        return feedback
    }

    @discardableResult
    func recheck() async -> CommandFeedback {
        await store.perform(.recheckTarget, origin: .chrome(control: "strip.recheck"))
    }

    /// Target app in front, then an explicit recheck, as if from a control that does not
    /// take focus.
    func recheckWithTargetInFront() async {
        desktop.frontPID = Fixture.targetPID
        desktop.advance(0.1)
        await controller.recheck()
    }

    var kind: StatusState.Kind? { store.status?.kind }
    var isHonest: Bool { store.status?.isHonest(now: desktop.clock) ?? true }
}
