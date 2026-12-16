import Foundation
import PackagePlugin

@main
struct CanvasCompiler: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let script = context.package.directoryURL.deletingLastPathComponent()
            .appending(path: "web/scripts/build-mac-compiler.mjs")
        return [.prebuildCommand(
            displayName: "Bundle Canvas compiler and runtime",
            executable: URL(filePath: "/usr/bin/env"),
            arguments: ["node", script.path, context.pluginWorkDirectoryURL.path],
            environment: ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? ""],
            outputFilesDirectory: context.pluginWorkDirectoryURL
        )]
    }
}
