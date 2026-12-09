// apps/mac/Tests/OrionAppCoreTests/Canvas/BoardDocumentTests.swift
import Foundation
import Testing
@testable import OrionAppCore

struct BoardDocumentTests {
    private func fixture() throws -> BoardDocument {
        try BoardDocument.decode(Data(BoardFixtures.webBoard.utf8))
    }

    @Test func decodesTheWebBoard() throws {
        let board = try fixture()
        #expect(board.elements.count == 8)
        #expect(board.screens == [BoardScreen(id: "legacy-home", rev: 3, html: "<!doctype html><title>Home</title><h1>Hi</h1>", snapshot: nil)])
        #expect(board.element(id: "magic-1")?.kind == .other("magicframe"))
        #expect(board.index(of: "pen-1") == 3)
    }

    @Test func roundTripKeepsEveryKey() throws {
        let board = try fixture()
        let again = try BoardDocument.decode(try board.encoded())
        #expect(again == board)
        let original = try JSONDecoder().decode([String: BoardValue].self, from: Data(BoardFixtures.webBoard.utf8))
        let written = try JSONDecoder().decode([String: BoardValue].self, from: try board.encoded())
        #expect(written == original)
    }

    @Test func encodingDropsDeletedElements() throws {
        var board = try fixture()
        board.elements[0].isDeleted = true
        let again = try BoardDocument.decode(try board.encoded())
        #expect(again.elements.count == 7)
        #expect(again.element(id: "rect-1") == nil)
    }

    @Test func rejectsWrongVersionAndBadScreens() {
        #expect(throws: BoardDocumentError.malformed) {
            try BoardDocument.decode(Data(#"{"version":2,"elements":[],"screens":[]}"#.utf8))
        }
        #expect(throws: BoardDocumentError.malformed) {
            try BoardDocument.decode(Data(#"{"version":1,"elements":[],"screens":[{"id":"Bad Id","rev":1,"html":""}]}"#.utf8))
        }
        #expect(throws: BoardDocumentError.malformed) { try BoardDocument.decode(Data("nope".utf8)) }
    }

    @Test func enforcesLimits() throws {
        let many = (0...BoardDocument.maxElements).map { BoardElement(id: "e\($0)", type: "rectangle", fields: [:]) }
        #expect(throws: BoardDocumentError.tooManyElements) { try BoardDocument(elements: many).encoded() }
        let big = BoardScreen(id: "big", rev: 1, html: String(repeating: "a", count: BoardDocument.maxScreenHTML + 1), snapshot: nil)
        #expect(throws: BoardDocumentError.screenTooLarge) { try BoardDocument(screens: [big]).encoded() }
        let heavy = (0..<30).map { index in
            BoardElement(id: "h\(index)", type: "text", fields: ["text": .string(String(repeating: "x", count: 150_000))])
        }
        #expect(throws: BoardDocumentError.tooLarge) { try BoardDocument(elements: heavy).encoded() }
    }

    @Test func parsesReadResults() throws {
        let ok = BoardReadResult.parse(#"{"status":"ok","revision":7,"elements":[{"id":"a","type":"rectangle"}],"screens":[]}"#)
        #expect(ok == .ok(revision: 7, document: BoardDocument(elements: [BoardElement(id: "a", type: "rectangle", fields: [:])])))
        #expect(BoardReadResult.parse(#"{"status":"ok","revision":0,"elements":[],"screens":[]}"#) == .ok(revision: 0, document: BoardDocument()))
        #expect(BoardReadResult.parse(#"{"status":"error"}"#) == .failed)
        #expect(BoardReadResult.parse("garbage") == .failed)
    }

    @Test func parsesSaveResults() {
        #expect(BoardSaveResult.parse(#"{"status":"saved","revision":8}"#) == .saved(revision: 8))
        #expect(BoardSaveResult.parse(#"{"status":"conflict","revision":9}"#) == .conflict(revision: 9))
        #expect(BoardSaveResult.parse(#"{"status":"error"}"#) == .failed)
        #expect(BoardSaveResult.parse("") == .failed)
    }
}
