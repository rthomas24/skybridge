import Foundation

public struct SourceID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UUID
    public init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
    public var description: String { rawValue.uuidString }
}

public struct TaskID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UUID
    public init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
    public var description: String { rawValue.uuidString }
}

public struct ExcerptID: Hashable, Codable, Sendable {
    public let rawValue: UUID
    public init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

/// A fixed cell on the Map. Once a task or source has a slot it keeps it: positions never
/// reshuffle when other windows come and go.
public struct MapSlot: Hashable, Codable, Sendable {
    public var column: Int
    public var row: Int
    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }
}

/// The temporary handles that tie a source to a live window. These die with the window or
/// the process, so they are kept apart from the source's identity and are never saved.
public struct WindowBinding: Hashable, Sendable {
    public var processID: Int32
    public var windowID: UInt32
    public var displayID: UInt32?
    public init(processID: Int32, windowID: UInt32, displayID: UInt32? = nil) {
        self.processID = processID
        self.windowID = windowID
        self.displayID = displayID
    }
}

/// What Skybridge can currently say about a source. "Unknown" answers are first-class:
/// macOS has no public API for which Space a window is on.
public enum SourceAvailability: Codable, Hashable, Sendable {
    /// Bound to a live window that is on screen.
    case available
    /// Bound to a live window that is not on screen: covered, on another Space or display.
    /// Skybridge cannot tell which.
    case notOnScreen
    /// Minimised. Capture pauses, so any picture is old.
    case paused
    /// Known by name only: no pixels by policy or by lack of permission.
    case nameOnly
    /// Excluded by the privacy policy. Shown as an alias at most.
    case excluded
    /// Was bound once; the window has gone. Needs the user to reconnect it.
    case disconnected
    /// Cannot be shown, with a reason to display when one is known.
    case unavailable(reason: String)
}

/// Whether the user has explicitly allowed this source's pixels to be drawn.
/// The default is the alias only.
public enum PixelConsent: String, Codable, Sendable {
    case aliasOnly
    case pixelsAllowed
}

public enum SourceKind: String, Codable, Sendable {
    case window
    /// A user-supplied pointer to something with no live window: a closed document, a tab.
    case link
}

/// One thing a task draws on: usually a window.
public struct Source: Identifiable, Codable, Hashable, Sendable {
    public let id: SourceID
    public let callsign: Callsign
    /// The user's label, or the app name until they give one. Trusted: Skybridge or the
    /// user wrote it. Shown by default instead of the window title.
    public var alias: String
    public var kind: SourceKind
    public var appName: String
    public var bundleID: String?
    /// The window's own title. Untrusted: the document or web page controls it.
    public var windowTitle: UntrustedText?
    public var savedTitleKey: Data?
    public var titleKey: Data? { windowTitle?.comparisonKey ?? savedTitleKey }
    public var availability: SourceAvailability
    public var pixelConsent: PixelConsent
    public var mapSlot: MapSlot?
    /// Live handles. Not saved; a restored source starts unbound.
    public var binding: WindowBinding?

    public init(
        id: SourceID = SourceID(), callsign: Callsign, alias: String,
        kind: SourceKind = .window, appName: String, bundleID: String? = nil,
        windowTitle: UntrustedText? = nil, availability: SourceAvailability = .nameOnly,
        pixelConsent: PixelConsent = .aliasOnly, mapSlot: MapSlot? = nil,
        binding: WindowBinding? = nil
    ) {
        self.id = id
        self.callsign = callsign
        self.alias = alias
        self.kind = kind
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.availability = availability
        self.pixelConsent = pixelConsent
        self.mapSlot = mapSlot
        self.binding = binding
    }

    private enum CodingKeys: String, CodingKey {
        case id, callsign, alias, kind, appName, bundleID, windowTitle, savedTitleKey, availability,
             pixelConsent, mapSlot
    }
}

/// A task: the unit the workspace is organised around. Named `WorkTask` because `Task`
/// is Swift's concurrency type.
public struct WorkTask: Identifiable, Codable, Hashable, Sendable {
    public let id: TaskID
    public let callsign: Callsign
    public var name: String
    /// A source can belong to several tasks; membership never moves a window.
    public var sourceIDs: [SourceID]
    /// False while this is only a suggested grouping. Tasks exist once the user confirms.
    public var isConfirmed: Bool
    public var mapSlot: MapSlot?
    public var plan: PlanCard
    /// The one source edits are meant for. Choosing another replaces it.
    public var targetSourceID: SourceID?

    public init(
        id: TaskID = TaskID(), callsign: Callsign, name: String,
        sourceIDs: [SourceID] = [], isConfirmed: Bool = false, mapSlot: MapSlot? = nil,
        plan: PlanCard = PlanCard(), targetSourceID: SourceID? = nil
    ) {
        self.id = id
        self.callsign = callsign
        self.name = name
        self.sourceIDs = sourceIDs
        self.isConfirmed = isConfirmed
        self.mapSlot = mapSlot
        self.plan = plan
        self.targetSourceID = targetSourceID
    }
}

/// A window found on the system, before it becomes a `Source`.
public struct DiscoveredWindow: Hashable, Sendable {
    public var binding: WindowBinding
    public var appName: String
    public var bundleID: String?
    public var title: UntrustedText?
    /// Nil when the system does not say.
    public var isOnScreen: Bool?
    public var isMinimized: Bool?
    /// Another window hides this one completely.
    public var isCovered: Bool

    public init(
        binding: WindowBinding, appName: String, bundleID: String? = nil,
        title: UntrustedText? = nil, isOnScreen: Bool? = nil, isMinimized: Bool? = nil,
        isCovered: Bool = false
    ) {
        self.binding = binding
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.isOnScreen = isOnScreen
        self.isMinimized = isMinimized
        self.isCovered = isCovered
    }
}

public enum WorkspaceView: String, Codable, Sendable, CaseIterable {
    case map, compare, work

    public var title: String {
        switch self {
        case .map: return "Map"
        case .compare: return "Compare"
        case .work: return "Work"
        }
    }
}
