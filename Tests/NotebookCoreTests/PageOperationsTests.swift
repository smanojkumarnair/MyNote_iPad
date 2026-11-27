import XCTest
@testable import NotebookCore

final class PageOperationsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageOpsTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A note with three pages; returns the manifest.
    private func makeNoteWithThreePages(_ store: NoteStore) async throws -> NoteManifest {
        let note = try await store.createNote()
        try await store.addPage(to: note.id)
        return try await store.addPage(to: note.id)
    }

    func testMovePageReorders() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await makeNoteWithThreePages(store)
        let ids = note.pages.map(\.id)

        let moved = try await store.movePage(from: 0, to: 2, in: note.id)
        XCTAssertEqual(moved.pages.map(\.id), [ids[1], ids[2], ids[0]])
    }

    func testMoveWithInvalidIndexThrows() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await makeNoteWithThreePages(store)
        do {
            _ = try await store.movePage(from: 0, to: 3, in: note.id)
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? NoteStoreError, .invalidPageIndex(3))
        }
    }

    func testCannotRemoveLastPage() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await store.createNote()
        do {
            _ = try await store.removePage(note.pages[0].id, from: note.id)
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? NoteStoreError, .cannotDeleteLastPage)
        }
    }

    func testRemoveKeepsInkSoUndoRestoresIt() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await makeNoteWithThreePages(store)
        let victim = note.pages[1]
        let blob = Data([1, 2, 3, 4])
        try await store.saveDrawing(blob, noteID: note.id, pageID: victim.id)

        let removed = try await store.removePage(victim.id, from: note.id)
        XCTAssertEqual(removed.pages.count, 2)
        XCTAssertFalse(removed.pages.contains(where: { $0.id == victim.id }))

        let restored = try await store.insertPage(victim, at: 1, in: note.id)
        XCTAssertEqual(restored.pages.map(\.id), note.pages.map(\.id))
        let ink = try await store.loadDrawing(noteID: note.id, pageID: victim.id)
        XCTAssertEqual(ink, blob)
    }

    func testInsertIsIdempotent() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await store.createNote()
        let page = PageRecord()
        try await store.insertPage(page, at: 1, in: note.id)
        let again = try await store.insertPage(page, at: 1, in: note.id)
        XCTAssertEqual(again.pages.count, 2)
    }

    func testDuplicateCopiesInkAndInsertsAfterOriginal() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await makeNoteWithThreePages(store)
        let source = note.pages[0]
        let blob = Data((0..<200).map { UInt8($0) })
        try await store.saveDrawing(blob, noteID: note.id, pageID: source.id)

        let result = try await store.duplicatePage(source.id, in: note.id)
        XCTAssertEqual(result.note.pages.count, 4)
        XCTAssertEqual(result.note.pages[1].id, result.page.id)
        XCTAssertNotEqual(result.page.id, source.id)
        let copyInk = try await store.loadDrawing(noteID: note.id, pageID: result.page.id)
        XCTAssertEqual(copyInk, blob)

        // Editing the copy must not change the original.
        try await store.saveDrawing(Data([9]), noteID: note.id, pageID: result.page.id)
        let originalInk = try await store.loadDrawing(noteID: note.id, pageID: source.id)
        XCTAssertEqual(originalInk, blob)
    }

    func testDuplicateUnknownPageThrows() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await store.createNote()
        let bogus = UUID()
        do {
            _ = try await store.duplicatePage(bogus, in: note.id)
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? NoteStoreError, .pageNotFound(bogus))
        }
    }

    func testApplyThenInverseRestoresOriginalOrder() async throws {
        let store = try NoteStore(rootURL: root)
        let note = try await makeNoteWithThreePages(store)
        let original = note.pages.map(\.id)

        let commands: [PageCommand] = [
            .move(from: 0, to: 2),
            .remove(page: note.pages[1], index: 1),
            .setBackground(pageID: note.pages[2].id, from: note.pages[2].background, to: .grid)
        ]
        for command in commands {
            let before = try await store.manifest(for: note.id)
            try await store.apply(command, noteID: note.id)
            let after = try await store.apply(command.inverse, noteID: note.id)
            XCTAssertEqual(after.pages, before.pages, "inverse of \(command) must restore the pages")
        }
        let final = try await store.manifest(for: note.id)
        XCTAssertEqual(final.pages.map(\.id), original)
    }
}

final class PageHistoryTests: XCTestCase {
    private let page = PageRecord()

    func testInverseIsSymmetric() {
        let commands: [PageCommand] = [
            .add(page: page, index: 2),
            .remove(page: page, index: 0),
            .move(from: 1, to: 3),
            .setBackground(pageID: page.id, from: .ruled, to: .dotted)
        ]
        for command in commands {
            XCTAssertEqual(command.inverse.inverse, command)
        }
    }

    func testRecordUndoRedoFlow() {
        var history = PageHistory()
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)

        let command = PageCommand.move(from: 0, to: 1)
        history.record(command)
        XCTAssertTrue(history.canUndo)

        let undo = history.popUndo()
        XCTAssertEqual(undo, command.inverse)
        XCTAssertTrue(history.canRedo)
        XCTAssertFalse(history.canUndo)

        let redo = history.popRedo()
        XCTAssertEqual(redo, command)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
    }

    func testNewActionClearsRedo() {
        var history = PageHistory()
        history.record(.move(from: 0, to: 1))
        _ = history.popUndo()
        XCTAssertTrue(history.canRedo)
        history.record(.move(from: 1, to: 2))
        XCTAssertFalse(history.canRedo)
    }

    func testPopOnEmptyReturnsNil() {
        var history = PageHistory()
        XCTAssertNil(history.popUndo())
        XCTAssertNil(history.popRedo())
    }
}
