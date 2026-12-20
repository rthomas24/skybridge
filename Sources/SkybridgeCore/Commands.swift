import Foundation

/// Everything Skybridge can be told to do. All of it is navigation and presentation:
/// there is no command that types, clicks, runs a script or touches another app's content.
public enum Command: Hashable, Sendable {
    /// Bring a source's window forward, or open a task.
    case go(Callsign)
    case show(WorkspaceView)
    /// Put these sources side by side in Compare.
    case compare([Callsign])
    case enlarge(Callsign)
    /// Make this source the task's intended edit target.
    case setTarget(Callsign)
    case recheckTarget
    case back
    /// Clear the presentation. Capture keeps running.
    case hideSources
    /// End every stream and clear cached imagery.
    case stopCapture
}

/// Where an instruction came from. Only Skybridge's own chrome can issue commands.
public enum CommandOrigin: Hashable, Sendable {
    /// Typed into Skybridge's command field while that field visibly held keyboard focus.
    case commandField
    /// A button, tile or keyboard shortcut drawn by Skybridge, outside any source content.
    case chrome(control: String)
    /// Anything displayed inside a source: a window title, page text, an excerpt, OCR
    /// output, a drawn button in a thumbnail. Always refused.
    case sourceContent
}

public enum CommandRefusal: Error, Hashable, Sendable {
    /// The rule: nothing displayed inside a source can ever trigger a command.
    case originIsSourceContent
}

/// Proof that a command came from Skybridge's own chrome. Services that act take one of
/// these, and only `CommandGate` can make one, so the rule holds by construction.
public struct AuthorizedCommand: Hashable, Sendable {
    public let command: Command
    public let origin: CommandOrigin
    fileprivate init(command: Command, origin: CommandOrigin) {
        self.command = command
        self.origin = origin
    }
}

public enum CommandGate {
    public static func authorize(
        _ command: Command, origin: CommandOrigin
    ) -> Result<AuthorizedCommand, CommandRefusal> {
        if case .sourceContent = origin { return .failure(.originIsSourceContent) }
        return .success(AuthorizedCommand(command: command, origin: origin))
    }
}

/// Text the user (or an agent using the keyboard) typed into Skybridge's command field.
/// There is intentionally no way to build one from `UntrustedText`.
public struct CommandFieldText: Hashable, Sendable {
    public let text: String
    public init(typed text: String) { self.text = text }
}

public enum CommandParseError: Error, Hashable, Sendable {
    case empty
    case unknownVerb(String)
    case expectedCallsign(after: String)
    case notACallsign(String)
    case tooLong

    public var displayText: String {
        switch self {
        case .empty: return "Type a callsign or a command"
        case .unknownVerb: return "Not a command. Try: go LD · compare LP LR · back"
        case .expectedCallsign(let verb): return "\(verb) needs a callsign"
        case .notACallsign: return "That is not a callsign"
        case .tooLong: return "Too long for a command"
        }
    }
}

/// A small fixed grammar. It is not a shell: unknown words are errors, nothing is
/// evaluated, and no argument is ever passed to another program.
///
///     LD              go LD
///     go LD           bring LD forward
///     compare LP LR   show LP and LR side by side
///     enlarge LP      enlarge LP's lens
///     target LD       make LD the intended edit target
///     recheck         re-check the target
///     map | compare | work | back | hide | stop
public enum CommandParser {
    static let maxLength = 80

    public static func parse(_ input: CommandFieldText) -> Result<Command, CommandParseError> {
        guard input.text.count <= maxLength else { return .failure(.tooLong) }
        let words = input.text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let first = words.first else { return .failure(.empty) }
        let verb = first.lowercased()
        let rest = Array(words.dropFirst())

        func oneCallsign(_ make: (Callsign) -> Command) -> Result<Command, CommandParseError> {
            guard rest.count == 1 else { return .failure(.expectedCallsign(after: verb)) }
            guard let callsign = Callsign(rest[0]) else { return .failure(.notACallsign(rest[0])) }
            return .success(make(callsign))
        }
        func noArguments(_ command: Command) -> Result<Command, CommandParseError> {
            rest.isEmpty ? .success(command) : .failure(.unknownVerb(input.text))
        }

        switch verb {
        case "go": return oneCallsign(Command.go)
        case "enlarge": return oneCallsign(Command.enlarge)
        case "target": return oneCallsign(Command.setTarget)
        case "compare":
            if rest.isEmpty { return .success(.show(.compare)) }
            var callsigns: [Callsign] = []
            for word in rest {
                guard let callsign = Callsign(word) else { return .failure(.notACallsign(word)) }
                callsigns.append(callsign)
            }
            return .success(.compare(callsigns))
        case "map": return noArguments(.show(.map))
        case "work": return noArguments(.show(.work))
        case "back": return noArguments(.back)
        case "recheck": return noArguments(.recheckTarget)
        case "hide": return noArguments(.hideSources)
        case "stop": return noArguments(.stopCapture)
        default:
            if rest.isEmpty, let callsign = Callsign(first) { return .success(.go(callsign)) }
            return .failure(.unknownVerb(first))
        }
    }
}
