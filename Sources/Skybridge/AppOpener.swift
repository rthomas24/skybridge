import AppKit
import SwiftUI

/// Opens the apps of a workspace behind the grid.
@MainActor
enum AppOpener {
    /// Starts the app, or asks a running one to show a window as a click in the Dock would,
    /// without bringing it to the front. False if it is not on this Mac or did not start.
    static func open(_ bundleID: String) async -> Bool {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where app.isHidden {
            app.unhide()
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        return await withCheckedContinuation { done in
            NSWorkspace.shared.openApplication(at: url, configuration: config) { app, _ in
                done.resume(returning: app != nil)
            }
        }
    }
}

/// A workspace whose apps are being opened.
struct Reopening: Equatable {
    let id = UUID()
    let workspace: UUID
    let apps: [WorkflowLibrary.App]

    var text: String { "Opening " + Self.list(apps.map(\.name)) + "…" }

    static func list(_ names: [String]) -> String { names.formatted(.list(type: .and)) }

    /// How long an app may take, and how long to wait for more windows after the last one.
    static let limit: TimeInterval = 45
    static let settling: TimeInterval = 3
    /// An app that only has windows out of sight, such as on another Space, is done sooner.
    static let outOfSight: TimeInterval = 8

    static func isDone(elapsed: TimeInterval, quiet: TimeInterval, waiting: Int, withoutWindow: Int) -> Bool {
        if elapsed >= limit { return true }
        if waiting == 0 { return quiet >= settling }
        return withoutWindow == 0 && elapsed >= outOfSight
    }

    /// What did not come back, in plain words. Nil when every saved window has a match.
    static func report(_ entry: WorkflowLibrary.Entry, failed: Set<String>, open: [String: Int]) -> String? {
        var lines: [String] = []
        let missing = entry.apps.filter { failed.contains($0.bundleID) && open[$0.bundleID, default: 0] == 0 }
        if !missing.isEmpty { lines.append("Couldn’t open " + list(missing.map(\.name)) + ".") }
        let empty = entry.apps.filter { !failed.contains($0.bundleID) && open[$0.bundleID, default: 0] == 0 }
        if !empty.isEmpty { lines.append(list(empty.map(\.name)) + " opened without a window.") }
        for app in entry.apps {
            let had = entry.windows.filter { $0.app.bundleID == app.bundleID }.count
            let now = open[app.bundleID, default: 0]
            if now > 0, now < had { lines.append("\(app.name) has \(now) of its \(had) windows open.") }
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}
