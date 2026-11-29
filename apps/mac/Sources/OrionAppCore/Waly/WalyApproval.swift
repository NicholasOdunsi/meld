import Foundation

/// Turns the raw command a Build wants to run into a plain sentence, and decides
/// whether it is safe to approve without asking (only commands that read files).
public enum WalyApproval {
    public struct Reading: Equatable, Sendable {
        public let sentence: String
        /// True only for commands that just look at files and change nothing.
        public let isSafeToAutoApprove: Bool
        /// Could delete things, run with admin rights, publish code, or run downloaded scripts.
        /// "Approve all" never covers these.
        public let isRisky: Bool

        init(sentence: String, isSafeToAutoApprove: Bool, isRisky: Bool = false) {
            self.sentence = sentence
            self.isSafeToAutoApprove = isSafeToAutoApprove
            self.isRisky = isRisky
        }
    }

    private static let riskyWords: Set<String> = [
        "sudo", "rm", "rmdir", "unlink", "shred", "dd", "mkfs", "chmod", "chown", "kill", "killall", "pkill",
        "curl", "wget", "ssh", "scp", "sftp", "nc", "launchctl", "osascript", "defaults", "security", "brew", "diskutil",
        "delete", "deleting", "remove", "removing", "erase", "wipe", "overwrite", "push", "publish", "deploy",
        "password", "passwords", "credential", "credentials", "keychain", "secret", "secrets", "token", "tokens",
        "outside", "global", "globally", "system", "admin", "administrator",
    ]

    /// Whole-word check so "remove" doesn't match "removed" lines in unrelated text, and "rm" never matches "form".
    private static func looksRisky(_ text: String) -> Bool {
        let words = text.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        if words.contains(where: { riskyWords.contains(String($0)) }) { return true }
        let lowered = text.lowercased()
        return lowered.contains("git reset") || lowered.contains("--force") || lowered.contains("git clean")
    }

    private static let readOnlyTools: Set<String> = [
        "pwd", "ls", "rg", "find", "cat", "head", "tail", "wc", "sed", "grep", "tree", "which", "stat", "file", "du",
    ]
    private static let readOnlyGit: Set<String> = ["status", "log", "diff", "branch", "rev-parse", "ls-files", "remote", "show"]
    private static let packageManagers: Set<String> = ["pnpm", "npm", "yarn", "bun"]
    /// Anything that can write, chain extra commands, or reach out is never auto-approved.
    private static let forbiddenCharacters = CharacterSet(charactersIn: "><`;&\n\r$()")
    private static let forbiddenFindFlags: Set<String> = [
        "-exec", "-execdir", "-ok", "-okdir", "-delete", "-fprint", "-fprint0", "-fprintf", "-fls",
    ]

    public static func read(_ summary: String) -> Reading {
        let reading = interpret(summary)
        return Reading(sentence: reading.sentence, isSafeToAutoApprove: reading.isSafeToAutoApprove && !looksRisky(summary),
                       isRisky: looksRisky(summary))
    }

    private static func interpret(_ summary: String) -> Reading {
        if let change = fileChange(summary) { return change }
        guard let command = innerCommand(of: summary) else {
            // Not a raw command: the Build already wrote it as a sentence, so show it as is.
            let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            return Reading(sentence: text.isEmpty ? "Run a command on your Mac." : text, isSafeToAutoApprove: false)
        }
        let segments = segments(of: command)
        let heads = segments.map { $0.first ?? "" }
        if isReadOnly(command: command, segments: segments) {
            return Reading(sentence: "Look through the project’s files to see how it’s set up.", isSafeToAutoApprove: true)
        }
        if segments.contains(where: { isInstall($0) }) {
            return Reading(sentence: "Install the project’s packages on your Mac.", isSafeToAutoApprove: false)
        }
        if segments.contains(where: { isRunningTheSite($0) }) {
            return Reading(sentence: "Start the site on your Mac to check that it runs.", isSafeToAutoApprove: false)
        }
        if heads.contains("git") {
            return Reading(sentence: "Use git to change or download the project’s code.", isSafeToAutoApprove: false)
        }
        return Reading(sentence: "Run a command on your Mac.", isSafeToAutoApprove: false)
    }

    /// "update [local path]/home/worktrees/<project>/<build>/app/globals.css": a file edit the Build wants.
    /// Inside the Build's own worktree it is safe: the change lands on the Build's branch for review.
    private static func fileChange(_ summary: String) -> Reading? {
        let parts = summary.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let verb = parts[0].lowercased()
        let verbs = ["update": "Change", "edit": "Change", "modify": "Change", "write": "Change",
                     "add": "Add", "create": "Add", "delete": "Delete", "remove": "Delete"]
        guard let word = verbs[verb], parts[1].hasPrefix("[local path]") else { return nil }
        let path = parts[1]
        let marker = "/home/worktrees/"
        guard let range = path.range(of: marker) else {
            return Reading(sentence: "\(word) a file on your Mac.", isSafeToAutoApprove: false)
        }
        // <project>/<build>/<file inside the build copy>
        let inside = path[range.upperBound...].split(separator: "/", omittingEmptySubsequences: true)
        guard inside.count > 2 else { return Reading(sentence: "\(word) a file on your Mac.", isSafeToAutoApprove: false) }
        let file = inside.dropFirst(2)
        let escapes = file.contains("..") || file.contains(".")
        let relative = file.joined(separator: "/")
        return Reading(sentence: "\(word) \(relative)", isSafeToAutoApprove: word != "Delete" && !escapes)
    }

    /// The text inside `… -lc "<command>"`; nil for any other shape.
    private static func innerCommand(of summary: String) -> String? {
        guard let flag = summary.range(of: " -lc ") ?? summary.range(of: " -c ") else { return nil }
        let prefix = summary[..<flag.lowerBound]
        guard prefix.hasPrefix("[local path]") || prefix.hasSuffix("sh") else { return nil }
        var rest = summary[flag.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("\""), rest.hasSuffix("\""), rest.count >= 2 { rest = String(rest.dropFirst().dropLast()) }
        return rest.isEmpty ? nil : rest
    }

    /// Words of each `&&` / `|` separated part, with shell quote marks removed.
    private static func segments(of command: String) -> [[String]] {
        command
            .replacingOccurrences(of: "&&", with: "\u{1}")
            .replacingOccurrences(of: "|", with: "\u{1}")
            .split(separator: "\u{1}", omittingEmptySubsequences: true)
            .map { part in
                part.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\"", with: "")
                    .split(whereSeparator: \.isWhitespace).map(String.init)
            }
            .filter { !$0.isEmpty }
    }

    private static func isReadOnly(command: String, segments: [[String]]) -> Bool {
        guard !segments.isEmpty else { return false }
        // Check the raw text so quotes can't hide an operator; `&&` and `|` are the only ones allowed.
        let stripped = command.replacingOccurrences(of: "&&", with: " ").replacingOccurrences(of: "|", with: " ")
        if stripped.unicodeScalars.contains(where: forbiddenCharacters.contains) { return false }
        return segments.allSatisfy { words in
            guard let tool = words.first else { return false }
            let args = Array(words.dropFirst())
            switch tool {
            case "git": return args.first.map(readOnlyGit.contains) == true && !args.contains("--output")
            case "find": return args.allSatisfy { !forbiddenFindFlags.contains($0) }
            case "rg": return !args.contains { $0 == "--pre" || $0.hasPrefix("--pre=") }
            case "sed":
                // Only "print these lines": `sed -n '1,160p'`.
                guard args.first == "-n", let script = args.dropFirst().first else { return false }
                return script.range(of: #"^[0-9]+(,[0-9]+)?p$"#, options: .regularExpression) != nil
            default: return readOnlyTools.contains(tool)
            }
        }
    }

    private static func isInstall(_ words: [String]) -> Bool {
        guard let tool = words.first, packageManagers.contains(tool) else { return false }
        return words.dropFirst().first.map { ["install", "i", "add", "ci"].contains($0) } == true
    }

    private static func isRunningTheSite(_ words: [String]) -> Bool {
        guard let tool = words.first, packageManagers.contains(tool) else { return false }
        let rest = words.dropFirst().filter { $0 != "run" }
        return rest.first.map { ["dev", "start", "serve", "preview", "build"].contains($0) } == true
    }
}
