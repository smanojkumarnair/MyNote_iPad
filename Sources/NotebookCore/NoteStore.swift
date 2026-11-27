import Foundation

/// File-backed note storage.
///
/// Layout:
///   <root>/Notes/<noteID>/manifest.json
///   <root>/Notes/<noteID>/pages/<pageID>.drawing   (opaque ink bytes from the UI layer)
///
/// Every write is atomic (temp file + rename), so a force-quit mid-write leaves the
/// previous committed version intact rather than a half-written file.
public actor NoteStore {
    private let notesURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let clock: @Sendable () -> Date

    public init(rootURL: URL, clock: @escaping @Sendable () -> Date = { Date() }) throws {
        self.notesURL = rootURL.appendingPathComponent("Notes", isDirectory: true)
        self.clock = clock

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        try FileManager.default.createDirectory(at: notesURL, withIntermediateDirectories: true)
    }

    // MARK: - Library

    public func listNotes() -> LibraryListing {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(
            at: notesURL, includingPropertiesForKeys: [.isDirectoryKey])) ?? []

        var notes: [NoteManifest] = []
        var unreadable: [String] = []
        for folder in folders {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { continue }
            do {
                notes.append(try readManifest(at: folder))
            } catch {
                unreadable.append(folder.lastPathComponent)
            }
        }
        notes.sort { $0.updatedAt > $1.updatedAt }
        return LibraryListing(notes: notes, unreadable: unreadable)
    }

    public func manifest(for id: UUID) throws -> NoteManifest {
        try readManifest(at: folder(for: id))
    }

    // MARK: - Note lifecycle

    @discardableResult
    public func createNote(title: String = "Untitled") throws -> NoteManifest {
        let now = clock()
        let note = NoteManifest(
            title: Self.cleanTitle(title),
            createdAt: now,
            updatedAt: now,
            pages: [PageRecord()]
        )
        let folder = folder(for: note.id)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("pages", isDirectory: true),
            withIntermediateDirectories: true)
        try write(note, to: folder)
        return note
    }

    @discardableResult
    public func rename(_ id: UUID, to title: String) throws -> NoteManifest {
        try update(id) { $0.title = Self.cleanTitle(title) }
    }

    /// Moves a note to Recently Deleted. Nothing is removed from disk.
    @discardableResult
    public func moveToTrash(_ id: UUID) throws -> NoteManifest {
        let now = clock()
        return try update(id) { $0.deletedAt = now }
    }

    @discardableResult
    public func restoreFromTrash(_ id: UUID) throws -> NoteManifest {
        try update(id) { $0.deletedAt = nil }
    }

    /// Irreversible. Callers must confirm with the user first (spec: explicit destructive actions).
    public func deletePermanently(_ id: UUID) throws {
        let folder = folder(for: id)
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw NoteStoreError.noteNotFound(id)
        }
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: - Pages and ink

    /// Appends a page that inherits the previous page's size and background.
    @discardableResult
    public func addPage(to noteID: UUID) throws -> NoteManifest {
        try update(noteID) { note in
            let template = note.pages.last
            note.pages.append(PageRecord(
                width: template?.width ?? PageRecord.defaultWidth,
                height: template?.height ?? PageRecord.defaultHeight,
                background: template?.background ?? .ruled))
        }
    }

    @discardableResult
    public func setBackground(_ background: PageBackground, noteID: UUID, pageID: UUID) throws -> NoteManifest {
        try update(noteID) { note in
            if let i = note.pages.firstIndex(where: { $0.id == pageID }) {
                note.pages[i].background = background
            }
        }
    }

    public func loadDrawing(noteID: UUID, pageID: UUID) throws -> Data? {
        let url = drawingURL(noteID: noteID, pageID: pageID)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    /// Atomically saves a page's ink and bumps the note's revision/updatedAt.
    public func saveDrawing(_ data: Data, noteID: UUID, pageID: UUID) throws {
        let note = try manifest(for: noteID)
        guard note.pages.contains(where: { $0.id == pageID }) else {
            throw NoteStoreError.pageNotFound(pageID)
        }
        let pagesDir = folder(for: noteID).appendingPathComponent("pages", isDirectory: true)
        try FileManager.default.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        try data.write(to: drawingURL(noteID: noteID, pageID: pageID), options: .atomic)
        try update(noteID) { _ in }
    }

    // MARK: - Page management

    /// Inserts a page (idempotent: a page already present is left alone, so retries and redo are safe).
    @discardableResult
    public func insertPage(_ page: PageRecord, at index: Int, in noteID: UUID) throws -> NoteManifest {
        try update(noteID) { note in
            guard !note.pages.contains(where: { $0.id == page.id }) else { return }
            note.pages.insert(page, at: min(max(index, 0), note.pages.count))
        }
    }

    /// Removes a page from the note. Its ink file is intentionally kept on disk so the
    /// removal can be undone; the whole folder goes away on permanent note deletion.
    @discardableResult
    public func removePage(_ pageID: UUID, from noteID: UUID) throws -> NoteManifest {
        try update(noteID) { note in
            guard note.pages.count > 1 else { throw NoteStoreError.cannotDeleteLastPage }
            guard let i = note.pages.firstIndex(where: { $0.id == pageID }) else {
                throw NoteStoreError.pageNotFound(pageID)
            }
            note.pages.remove(at: i)
        }
    }

    /// Moves the page at `from` so that it ends up at index `to` in the resulting order.
    @discardableResult
    public func movePage(from: Int, to: Int, in noteID: UUID) throws -> NoteManifest {
        try update(noteID) { note in
            guard note.pages.indices.contains(from) else { throw NoteStoreError.invalidPageIndex(from) }
            guard note.pages.indices.contains(to) else { throw NoteStoreError.invalidPageIndex(to) }
            let page = note.pages.remove(at: from)
            note.pages.insert(page, at: to)
        }
    }

    /// Duplicates a page (including its ink) directly after the original.
    /// The ink file is copied BEFORE the manifest changes, so the manifest never points at a missing file.
    public func duplicatePage(_ pageID: UUID, in noteID: UUID) throws -> (note: NoteManifest, page: PageRecord) {
        let current = try manifest(for: noteID)
        guard let i = current.pages.firstIndex(where: { $0.id == pageID }) else {
            throw NoteStoreError.pageNotFound(pageID)
        }
        let source = current.pages[i]
        let copy = PageRecord(width: source.width, height: source.height, background: source.background)

        let fm = FileManager.default
        let src = drawingURL(noteID: noteID, pageID: source.id)
        let dst = drawingURL(noteID: noteID, pageID: copy.id)
        let copiedInk = fm.fileExists(atPath: src.path)
        if copiedInk {
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst)
        }
        do {
            let updated = try update(noteID) { $0.pages.insert(copy, at: i + 1) }
            return (updated, copy)
        } catch {
            if copiedInk { try? fm.removeItem(at: dst) }
            throw error
        }
    }

    /// Applies a page command. Used for user actions and for undo/redo.
    @discardableResult
    public func apply(_ command: PageCommand, noteID: UUID) throws -> NoteManifest {
        switch command {
        case .add(let page, let index):
            return try insertPage(page, at: index, in: noteID)
        case .remove(let page, _):
            return try removePage(page.id, from: noteID)
        case .move(let from, let to):
            return try movePage(from: from, to: to, in: noteID)
        case .setBackground(let id, _, let to):
            return try setBackground(to, noteID: noteID, pageID: id)
        }
    }

    // MARK: - Internals

    private func folder(for id: UUID) -> URL {
        notesURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func drawingURL(noteID: UUID, pageID: UUID) -> URL {
        folder(for: noteID)
            .appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent("\(pageID.uuidString).drawing")
    }

    private func readManifest(at folder: URL) throws -> NoteManifest {
        let url = folder.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            let name = folder.lastPathComponent
            throw NoteStoreError.noteNotFound(UUID(uuidString: name) ?? UUID())
        }
        let note = try decoder.decode(NoteManifest.self, from: Data(contentsOf: url))
        // Refuse to load (and later overwrite) data written by a newer app version.
        guard note.schemaVersion <= NoteManifest.currentSchemaVersion else {
            throw NoteStoreError.unsupportedSchema(found: note.schemaVersion)
        }
        return note
    }

    private func write(_ note: NoteManifest, to folder: URL) throws {
        let data = try encoder.encode(note)
        try data.write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
    }

    @discardableResult
    private func update(_ id: UUID, _ change: (inout NoteManifest) throws -> Void) throws -> NoteManifest {
        let folder = folder(for: id)
        var note = try readManifest(at: folder)
        try change(&note)
        note.revision += 1
        note.updatedAt = clock()
        try write(note, to: folder)
        return note
    }

    private static func cleanTitle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : String(trimmed.prefix(200))
    }
}
