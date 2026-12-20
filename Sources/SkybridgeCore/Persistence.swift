import Foundation

enum WorkspaceFileError: Error {
    case unsupportedVersion
    case protectedOriginal
}

/// Everything that is saved between launches: labels, callsigns, task membership, plan
/// cards and excerpt metadata. No imagery, no live window handles, and no status state
/// (focus evidence is never valid after a relaunch).
public struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var tasks: [WorkTask]
    public var sources: [Source]
    public var excerpts: [Excerpt]
    public var callsigns: CallsignAllocator
    public var privacy: PrivacyPolicy
    public var currentTaskID: TaskID?

    public init(
        version: Int = WorkspaceSnapshot.currentVersion, tasks: [WorkTask] = [],
        sources: [Source] = [], excerpts: [Excerpt] = [],
        callsigns: CallsignAllocator = CallsignAllocator(),
        privacy: PrivacyPolicy = .default, currentTaskID: TaskID? = nil
    ) {
        self.version = version
        self.tasks = tasks
        self.sources = sources
        self.excerpts = excerpts
        self.callsigns = callsigns
        self.privacy = privacy
        self.currentTaskID = currentTaskID
    }
}

/// Saves the snapshot as JSON in Application Support.
public struct JSONWorkspaceStore: WorkspacePersisting {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultURL(appName: String = "Skybridge") -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(appName, isDirectory: true)
            .appendingPathComponent("workspace.json")
    }

    public func load() throws -> WorkspaceSnapshot? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WorkspaceSnapshot.self, from: data)
    }

    public func save(_ snapshot: WorkspaceSnapshot) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }
}
