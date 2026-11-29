import Foundation

public enum DroppedItem: Equatable, Sendable {
    case file(URL)
    case githubRepo(owner: String, repo: String, url: URL)
    case webLink(URL)
    case text(String)

    /// Where the item opens.
    public var tool: WorkspaceTool {
        switch self {
        case .file, .text: .docs
        case .githubRepo, .webLink: .browser
        }
    }

    /// What Waly calls it in "What do you want me to do with …?"
    public var displayName: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .githubRepo(let owner, let repo, _): "\(owner)/\(repo)"
        case .webLink(let url): url.host() ?? url.absoluteString
        case .text: "this text"
        }
    }
}

public enum DropClassifier {
    public static func classify(fileURL: URL) -> DroppedItem { .file(fileURL) }

    public static func classify(text raw: String) -> DroppedItem {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(" "), !text.contains("\n"), text.contains(".") else { return .text(text) }
        let withScheme = text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") ? text : "https://\(text)"
        guard let url = URL(string: withScheme), let host = url.host()?.lowercased(), host.contains(".") else {
            return .text(text)
        }
        if host == "github.com" || host == "www.github.com" {
            let parts = url.path().split(separator: "/").map(String.init)
            if parts.count >= 2 { return .githubRepo(owner: parts[0], repo: parts[1], url: url) }
        }
        return .webLink(url)
    }
}
