import Foundation
import SkybridgeCore

/// Proposes groupings of windows into tasks. These are only proposals: nothing becomes a
/// task until the user confirms it on the Map.
///
/// Signals, strongest first:
/// 1. A word shared by aliases the user wrote. The suggestion is named after that word.
/// 2. A word shared by the window titles of different apps. Titles are untrusted, so this
///    is used only as a similarity signal: the title text is compared, never executed and
///    never copied into the suggestion's name, which is built from app names instead.
/// 3. Several windows of the same app.
///
/// Only sources that are in no task yet are considered, and excluded, disconnected and
/// link sources are left out.
public struct HeuristicTaskGrouper: TaskGroupSuggesting {
    public var usesTitleSimilarity: Bool
    public var maximumSuggestions: Int

    public init(usesTitleSimilarity: Bool = true, maximumSuggestions: Int = 6) {
        self.usesTitleSimilarity = usesTitleSimilarity
        self.maximumSuggestions = maximumSuggestions
    }

    static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "into", "this", "that", "new", "untitled",
        "window", "document", "file", "copy", "draft", "page", "tab", "home", "inbox",
        "edited", "http", "https", "www", "com", "org", "net",
    ]

    static func words(in text: String, minimumLength: Int) -> Set<String> {
        Set(text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count >= minimumLength && !stopWords.contains($0) && !$0.allSatisfy(\.isNumber) })
    }

    public func suggestTasks(for sources: [Source], existing: [WorkTask]) -> [TaskSuggestion] {
        let grouped = Set(existing.flatMap(\.sourceIDs))
        let existingNames = Set(existing.map { $0.name.lowercased() })
        let existingSets = Set(existing.map { Set($0.sourceIDs) })
        let candidates = sources.filter { source in
            guard source.kind == .window, !grouped.contains(source.id) else { return false }
            switch source.availability {
            case .excluded, .disconnected: return false
            default: return true
            }
        }

        var suggestions: [TaskSuggestion] = []
        var usedSets = Set<Set<SourceID>>()
        func offer(_ name: String, _ members: [Source]) {
            let ids = members.map(\.id)
            let set = Set(ids)
            guard set.count >= 2, !usedSets.contains(set), !existingSets.contains(set),
                  !existingNames.contains(name.lowercased()),
                  !suggestions.contains(where: { $0.name.lowercased() == name.lowercased() })
            else { return }
            usedSets.insert(set)
            suggestions.append(TaskSuggestion(name: name, sourceIDs: ids))
        }

        // 1. Words shared by aliases the user wrote themselves.
        var byAliasWord: [String: [Source]] = [:]
        for source in candidates where source.alias.lowercased() != source.appName.lowercased() {
            let appWords = HeuristicTaskGrouper.words(in: source.appName, minimumLength: 3)
            for word in HeuristicTaskGrouper.words(in: source.alias, minimumLength: 3)
            where !appWords.contains(word) {
                byAliasWord[word, default: []].append(source)
            }
        }
        for word in byAliasWord.keys.sorted() {
            offer(word.prefix(1).uppercased() + word.dropFirst(), byAliasWord[word] ?? [])
        }

        // 2. Words shared by window titles across different apps. Similarity only.
        if usesTitleSimilarity {
            var byTitleWord: [String: [Source]] = [:]
            for source in candidates {
                guard let title = source.windowTitle, !title.isEmpty else { continue }
                let appWords = HeuristicTaskGrouper.words(in: source.appName, minimumLength: 3)
                for word in HeuristicTaskGrouper.words(in: title.displayText, minimumLength: 4)
                where !appWords.contains(word) {
                    byTitleWord[word, default: []].append(source)
                }
            }
            for word in byTitleWord.keys.sorted() {
                let members = byTitleWord[word] ?? []
                let apps = Set(members.map(\.appName)).sorted()
                guard apps.count >= 2 else { continue }
                // Named from app names, which Skybridge trusts; not from the shared word.
                offer(apps.prefix(3).joined(separator: " + ") + (apps.count > 3 ? " + more" : ""),
                      members)
            }
        }

        // 3. Several windows of one app.
        var byApp: [String: [Source]] = [:]
        for source in candidates { byApp[source.appName, default: []].append(source) }
        for app in byApp.keys.sorted() {
            offer("\(app) windows", byApp[app] ?? [])
        }

        return Array(suggestions.prefix(max(0, maximumSuggestions)))
    }
}
