import AppKit
import SwiftTerm
import SwiftUI

/// Hosts the user's login shell for the lifetime of the open pane.
struct TerminalPane: NSViewRepresentable {
    let directory: URL

    func makeNSView(context: Context) -> NSView {
        let view = LocalProcessTerminalView(frame: .zero)
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = .clear

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var environment = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        environment.append("SHELL=\(shell)")
        view.startProcess(
            executable: shell,
            args: ["-l"],
            environment: environment,
            currentDirectory: directory.path
        )
        let host = NSView(frame: .zero)
        view.autoresizingMask = [.width, .height]
        host.addSubview(view)
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {}

    static func dismantleNSView(_ host: NSView, coordinator: ()) {
        guard let view = host.subviews.first as? LocalProcessTerminalView else { return }
        if let window = view.window, window.firstResponder === view {
            window.makeFirstResponder(nil)
        }
        view.terminate()
        view.updateUiClosed()
        // SwiftUI can retain the host after dismantling. Detach the terminal so
        // SwiftTerm can release the process and reap a shell that ignored SIGTERM.
        view.removeFromSuperview()
    }
}
