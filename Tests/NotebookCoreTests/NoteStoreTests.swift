import XCTest
@testable import NotebookCore

final class NoteStoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeStore() throws -> NoteStore { try NoteStore(rootURL: root) }

    func testCreateAndList() async throws {
        let store = try makeStore()
        let note = try await store.createNote(title: "  Physics  ")
        XCTAssertEqual(note.title, "Physics")
        XCTAssertEqual(note.pages.count, 1)

        let listing = await store.listNotes()
        XCTAssertEqual(listing.notes.map(\.id), [note.id])
        XCTAssertTrue(listing.unreadable.isEmpty)
    }

    func testEmptyTitleBecomesUntitled() async throws {
        let store = try makeStore()
        let note = try await store.createNote(title: "   ")
        XCTAssertEqual(note.title, "Untitled")
    }

    func testRenameBumpsRevision() async throws {
        let store = try makeStore()
        let note = try await store.createNote()
        let renamed = try await store.rename(note.id, to: "Maths")
        XCTAssertEqual(renamed.title, "Maths")
        XCTAssertEqual(renamed.revision, note.revision + 1)
    }

    func testTrashRestoreAndPermanentDelete() async throws {
        let store = try makeStore()
        let note = try await store.createNote()

        let trashed = try await store.moveToTrash(note.id)
        XCTAssertTrue(trashed.isTrashed)
        // Trashing must not remove anything from disk.
        let stillThere = await store.listNotes().notes
        XCTAssertEqual(stillThere.count, 1)

        let restored = try await store.restoreFromTrash(note.id)
        XCTAssertFalse(restored.isTrashed)

        try await store.deletePermanently(note.id)
        let after = await store.listNotes().notes
        XCTAssertTrue(after.isEmpty)
    }

    func testDeletePermanentlyUnknownNoteThrows() async throws {
        let store = try makeStore()
        let id = UUID()
        do {
            try await store.deletePermanently(id)
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? NoteStoreError, .noteNotFound(id))
        }
    }

    func testDrawingRoundTrip() async throws {
        let store = try makeStore()
        let note = try await store.createNote()
        let page = note.pages[0]
        let blob = Data((0..<1024).map { UInt8($0 % 251) })

        let before = try await store.loadDrawing(noteID: note.id, pageID: page.id)
        XCTAssertNil(before)

        try await store.saveDrawing(blob, noteID: note.id, pageID: page.id)
        let loaded = try await store.loadDrawing(noteID: note.id, pageID: page.id)
        XCTAssertEqual(loaded, blob)
    }

    func testSaveDrawingForUnknownPageThrows() async throws {
        let store = try makeStore()
        let note = try await store.createNote()
        let bogus = UUID()
        do {
            try await store.saveDrawing(Data([1]), noteID: note.id, pageID: bogus)
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? NoteStoreError, .pageNotFound(bogus))
        }
    }

    func testAddPageInheritsBackground() async throws {
        let store = try makeStore()
        let note = try await store.createNote()
        _ = try await store.setBackground(.grid, noteID: note.id, pageID: note.pages[0].id)
        let updated = try await store.addPage(to: note.id)
        XCTAssertEqual(updated.pages.count, 2)
        XCTAssertEqual(updated.pages[1].background, .grid)
        XCTAssertNotEqual(updated.pages[0].id, updated.pages[1].id)
    }

    func testCorruptManifestIsReportedNotDeleted() async throws {
        let store = try makeStore()
        let good = try await store.createNote(title: "Good")

        let badFolder = root.appendingPathComponent("Notes/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: badFolder, withIntermediateDirectories: true)
        let badFile = badFolder.appendingPathComponent("manifest.json")
        try Data("{ not json".utf8).write(to: badFile)

        let listing = await store.listNotes()
        XCTAssertEqual(listing.notes.map(\.id), [good.id])
        XCTAssertEqual(listing.unreadable, [badFolder.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: badFile.path), "corrupt data must be preserved")
    }

    func testNewerSchemaIsRejected() async throws {
        let store = try makeStore()
        let note = try await store.createNote()

        var future = note
        future.schemaVersion = NoteManifest.currentSchemaVersion + 1
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let url = root.appendingPathComponent("Notes/\(note.id.uuidString)/manifest.json")
        try enc.encode(future).write(to: url)

        do {
            _ = try await store.manifest(for: note.id)
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? NoteStoreError,
                           .unsupportedSchema(found: NoteManifest.currentSchemaVersion + 1))
        }
    }

    func testDataSurvivesStoreRecreation() async throws {
        let first = try makeStore()
        let note = try await first.createNote(title: "Persist")
        try await first.saveDrawing(Data([9, 8, 7]), noteID: note.id, pageID: note.pages[0].id)

        let second = try makeStore()   // simulates relaunch
        let listing = await second.listNotes()
        XCTAssertEqual(listing.notes.first?.title, "Persist")
        let ink = try await second.loadDrawing(noteID: note.id, pageID: note.pages[0].id)
        XCTAssertEqual(ink, Data([9, 8, 7]))
    }
}
