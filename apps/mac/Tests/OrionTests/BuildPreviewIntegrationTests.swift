import Foundation
import Testing
import WebKit
@testable import Orion

@MainActor
struct BuildPreviewIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ORION_TEST_RUNTIME"] != nil))
    func startsTheWorktreeServerAndLoadsItsPage() async throws {
        let runtime = try #require(ProcessInfo.processInfo.environment["ORION_TEST_RUNTIME"])
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? files.removeItem(at: root) }
        let worktree = root.appending(path: "engine/home/worktrees/test-site")
        let previews = root.appending(path: "engine/previews")
        let runtimeFolder = root.appending(path: "runtime")
        for directory in [worktree, previews, runtimeFolder] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try files.createSymbolicLink(at: runtimeFolder.appending(path: "current"),
                                     withDestinationURL: URL(fileURLWithPath: runtime, isDirectory: true))
        let starID = UUID().uuidString.lowercased()
        try JSONEncoder().encode(["worktree": worktree.path]).write(to: previews.appending(path: "\(starID).json"))
        try Data(#"{"scripts":{"dev":"node server.mjs"}}"#.utf8).write(to: worktree.appending(path: "package.json"))
        let server = """
        import { createServer } from "node:http";
        createServer((request, response) => {
            if (request.method !== "GET") {
                response.writeHead(405).end();
                return;
            }
            response.writeHead(200, { "Content-Type": "text/html" });
            response.end("<!doctype html><title>Waly test site</title><button>Sign up</button>");
        }).listen(Number(process.env.PORT), process.env.HOST);
        """
        try Data(server.utf8).write(to: worktree.appending(path: "server.mjs"))

        let preview = BuildPreview(rootOverride: root)
        defer { preview.stop() }
        let url = try #require(await preview.start(starID))
        #expect(url.host() == "127.0.0.1")
        let page = WebPage()
        for try await event in page.load(URLRequest(url: url)) {
            if event == .finished { break }
        }
        #expect(page.url == url)
        let button = try await page.callJavaScript("return document.querySelector('button')?.textContent;")
        #expect(button as? String == "Sign up")
    }
}
