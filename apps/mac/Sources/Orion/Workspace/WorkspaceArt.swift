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
        guard let url = resource(art.rawValue, extension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache[art] = image
        return image
    }

    @MainActor
    static func resource(_ name: String, extension ext: String) -> URL? {
        OrionResource.url(name, extension: ext, subdirectory: "Workspace")
    }
}

@MainActor
enum OrionResource {
    static func url(_ name: String, extension ext: String, subdirectory: String? = nil) -> URL? {
        // Same lookup as ProviderMark: SwiftPM puts the resource bundle next to the
        // executable in a dev build and in Contents/Resources in the packaged app.
        // Bundle.module is never used (its accessor fatalErrors when the bundle isn't
        // where it expects). The test host (xctest) is found through the bundles that
        // are loaded: the resource bundle is copied into the .xctest bundle's Resources.
        var roots = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }
        roots += (Bundle.allBundles + [Bundle(for: BundleToken.self)]).flatMap { [$0.resourceURL, $0.bundleURL.deletingLastPathComponent()].compactMap { $0 } }
        let bundles = roots.compactMap { Bundle(url: $0.appendingPathComponent("OrionMac_Orion.bundle")) }
        return bundles.lazy.compactMap {
            $0.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
        }.first
    }
}

private final class BundleToken {}
