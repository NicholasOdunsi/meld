import AppKit
import OrionAppCore

/// The user's pixel art (assets/brand/workspace), shipped as SVG and loaded the
/// same way provider marks are (see ProviderMark.swift).
enum WorkspaceArt: String {
    case wand = "waly-wand", docs = "tool-docs", canvas = "tool-canvas", browser = "tool-browser", terminal = "tool-terminal"

    static func tool(_ tool: WorkspaceTool) -> WorkspaceArt {
        switch tool {
        case .docs: .docs
        case .canvas: .canvas
        case .browser: .browser
        case .terminal: .terminal
        }
    }

    @MainActor private static var cache: [WorkspaceArt: NSImage] = [:]

    @MainActor
    static func image(_ art: WorkspaceArt) -> NSImage? {
        if let cached = cache[art] { return cached }
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }
        // Bundle.module is last so the packaged app never reaches its fatalError path;
        // it is what finds the resources under `swift test`.
        let bundles = roots.compactMap { Bundle(url: $0.appendingPathComponent("OrionMac_Orion.bundle")) } + [Bundle.module]
        for bundle in bundles {
            guard let url = bundle.url(forResource: art.rawValue, withExtension: "svg", subdirectory: "Workspace"),
                  let image = NSImage(contentsOf: url) else { continue }
            cache[art] = image
            return image
        }
        return nil
    }
}
