import Foundation

/// One saved snapshot of a build worktree. `id` is a git commit that lives on Orion's checkpoint ref, not on the branch.
public struct Checkpoint: Equatable, Sendable {
    public let id: String
    public let date: Date
    public let label: String

    public init(id: String, date: Date, label: String) {
        self.id = id
        self.date = date
        self.label = label
    }
}

/// Argument lists and parsers for checkpoint git commands. This type never runs git.
public enum CheckpointPlan {
    public static let limit = 100

    public static func ref(for starID: String) -> String {
        "refs/orion/checkpoints/\(starID.lowercased())"
    }

    /// Commands for `git -C <worktree>`, in order. The caller sets `GIT_INDEX_FILE` for the first three.
    /// `commit-tree` keeps the literal `"<TREE>"` until `write-tree` has printed a tree id.
    public static func snapshot(label: String, parent: String?) -> [[String]] {
        var commit = ["commit-tree", "<TREE>"]
        if let parent {
            commit.append(contentsOf: ["-p", parent])
        }
        commit.append(contentsOf: ["-m", label])
        return [
            ["read-tree", "HEAD"],
            ["add", "-A"],
            ["write-tree"],
            commit,
        ]
    }

    /// Lines are `<sha>\t<unix seconds>\t<label>`, newest first, as `git log` prints them.
    public static func parseLog(_ output: String) -> [Checkpoint] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            let id = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let seconds = String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, let stamp = TimeInterval(seconds) else { return nil }
            return Checkpoint(id: id, date: Date(timeIntervalSince1970: stamp), label: String(parts[2]))
        }
    }

    public static func logArguments(ref: String) -> [String] {
        ["log", "--format=%H%x09%ct%x09%s", "-n", "\(limit)", ref]
    }

    /// Paths added in `git diff --name-status` output. Renames and edits are left out.
    public static func addedFiles(_ nameStatus: String) -> [String] {
        nameStatus.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == "A" else { return nil }
            let path = unquote(String(parts[1]))
            return path.isEmpty ? nil : path
        }
    }

    /// Git wraps unusual paths in quotes and C-style escapes (`core.quotePath`).
    private static func unquote(_ path: String) -> String {
        guard path.count >= 2, path.first == "\"", path.last == "\"" else { return path }
        let body = path.dropFirst().dropLast()
        var decoded = ""
        var index = body.startIndex
        while index < body.endIndex {
            let character = body[index]
            guard character == "\\" else {
                decoded.append(character)
                index = body.index(after: index)
                continue
            }
            let escaped = body.index(after: index)
            guard escaped < body.endIndex else {
                decoded.append(character)
                break
            }
            let code = body[escaped]
            switch code {
            case "\\", "\"":
                decoded.append(code)
                index = body.index(after: escaped)
            case "n":
                decoded.append("\n")
                index = body.index(after: escaped)
            case "t":
                decoded.append("\t")
                index = body.index(after: escaped)
            case "r":
                decoded.append("\r")
                index = body.index(after: escaped)
            case "a":
                decoded.append(Character(Unicode.Scalar(0x07)))
                index = body.index(after: escaped)
            case "b":
                decoded.append(Character(Unicode.Scalar(0x08)))
                index = body.index(after: escaped)
            case "f":
                decoded.append(Character(Unicode.Scalar(0x0c)))
                index = body.index(after: escaped)
            case "v":
                decoded.append(Character(Unicode.Scalar(0x0b)))
                index = body.index(after: escaped)
            default:
                var digits = ""
                var cursor = escaped
                while cursor < body.endIndex, digits.count < 3,
                      let value = body[cursor].wholeNumberValue, (0..<8).contains(value) {
                    digits.append(body[cursor])
                    cursor = body.index(after: cursor)
                }
                if let byte = UInt8(digits, radix: 8), let scalar = Unicode.Scalar(UInt32(byte)) {
                    decoded.append(Character(scalar))
                    index = cursor
                } else {
                    decoded.append(code)
                    index = body.index(after: escaped)
                }
            }
        }
        return decoded
    }
}
