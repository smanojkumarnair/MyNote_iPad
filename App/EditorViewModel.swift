import SwiftUI
import PencilKit
import NotebookCore

@MainActor
final class EditorViewModel: ObservableObject {
    enum SaveState: Equatable {
        case saved
        case pending
        case failed(String)
    }

    @Published private(set) var note: NoteManifest?
    @Published var pageIndex = 0
    @Published private(set) var saveState: SaveState = .saved
    @Published private(set) var loadError: String?
    /// Undo/redo for page operations (add, duplicate, delete, move, background).
    /// Ink strokes have their own undo stack inside PencilKit.
    @Published private(set) var history = PageHistory()

    let noteID: UUID
    private let store: NoteStore
    /// Latest unsaved ink per page. Also consulted when switching pages so no edit is ever lost.
    private var pendingDrawings: [UUID: Data] = [:]
    private var saveTask: Task<Void, Never>?
    private let debounce: Duration = .milliseconds(800)
    /// Page thumbnails keyed by page id; the string detects background changes.
    private var thumbnails: [UUID: (key: String, image: UIImage)] = [:]

    init(noteID: UUID, store: NoteStore) {
        self.noteID = noteID
        self.store = store
    }

    var currentPage: PageRecord? {
        guard let note, note.pages.indices.contains(pageIndex) else { return nil }
        return note.pages[pageIndex]
    }

    func load() async {
        do {
            note = try await store.manifest(for: noteID)
            loadError = nil
        } catch {
            loadError = "This note could not be opened: \(error.localizedDescription)"
        }
    }

    // MARK: - Ink

    /// Returns raw ink bytes for a page, preferring unsaved in-memory edits over disk.
    func drawingData(for pageID: UUID) async -> Data? {
        if let pending = pendingDrawings[pageID] { return pending }
        return try? await store.loadDrawing(noteID: noteID, pageID: pageID)
    }

    func drawingChanged(pageID: UUID, data: Data) {
        pendingDrawings[pageID] = data
        thumbnails[pageID] = nil
        saveState = .pending
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.debounce)
            if Task.isCancelled { return }
            await self.flush()
        }
    }

    /// Writes all pending ink now. Called on debounce, page change, backgrounding and leaving the editor.
    func flush() async {
        saveTask?.cancel()
        let batch = pendingDrawings
        guard !batch.isEmpty else { return }
        for (pageID, data) in batch {
            do {
                try await store.saveDrawing(data, noteID: noteID, pageID: pageID)
                // Only clear if no newer edit arrived while we were writing.
                if pendingDrawings[pageID] == data { pendingDrawings[pageID] = nil }
            } catch {
                saveState = .failed(error.localizedDescription)
                return   // keep pending data in memory so a retry can succeed
            }
        }
        saveState = pendingDrawings.isEmpty ? .saved : .pending
    }

    // MARK: - Page operations (all undoable)

    var canUndoPages: Bool { history.canUndo }
    var canRedoPages: Bool { history.canRedo }

    func addPage() async {
        guard let note else { return }
        let template = note.pages.last
        let page = PageRecord(
            width: template?.width ?? PageRecord.defaultWidth,
            height: template?.height ?? PageRecord.defaultHeight,
            background: template?.background ?? .ruled)
        let index = note.pages.count
        if await perform(.add(page: page, index: index), record: true) {
            pageIndex = index
        }
    }

    func duplicatePage(at index: Int) async {
        guard let note, note.pages.indices.contains(index) else { return }
        await flush()   // make sure the ink we copy is the ink on screen
        do {
            let result = try await store.duplicatePage(note.pages[index].id, in: noteID)
            self.note = result.note
            history.record(.add(page: result.page, index: index + 1))
            pageIndex = index + 1
        } catch {
            saveState = .failed(error.localizedDescription)
        }
    }

    func deletePage(at index: Int) async {
        guard let note, note.pages.count > 1, note.pages.indices.contains(index) else { return }
        await perform(.remove(page: note.pages[index], index: index), record: true)
    }

    func movePage(from: Int, to: Int) async {
        guard from != to else { return }
        await perform(.move(from: from, to: to), record: true)
    }

    func setBackground(_ background: PageBackground) async {
        guard let page = currentPage, page.background != background else { return }
        await perform(.setBackground(pageID: page.id, from: page.background, to: background), record: true)
    }

    func undoPageChange() async {
        guard let command = history.popUndo() else { return }
        await perform(command, record: false)
    }

    func redoPageChange() async {
        guard let command = history.popRedo() else { return }
        await perform(command, record: false)
    }

    /// Applies a command, then keeps the same page selected (or clamps if it disappeared).
    @discardableResult
    private func perform(_ command: PageCommand, record: Bool) async -> Bool {
        await flush()
        let selectedID = currentPage?.id
        do {
            let updated = try await store.apply(command, noteID: noteID)
            note = updated
            if record { history.record(command) }
            if let selectedID, let i = updated.pages.firstIndex(where: { $0.id == selectedID }) {
                pageIndex = i
            } else {
                pageIndex = min(pageIndex, updated.pages.count - 1)
            }
            return true
        } catch {
            saveState = .failed(error.localizedDescription)
            return false
        }
    }

    // MARK: - Thumbnails

    func thumbnail(for page: PageRecord) async -> UIImage? {
        let key = page.background.rawValue
        if let cached = thumbnails[page.id], cached.key == key { return cached.image }
        let data = await drawingData(for: page.id)
        let drawing = data.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
        let image = PageThumbnail.render(page: page, drawing: drawing)
        thumbnails[page.id] = (key, image)
        return image
    }
}

/// Renders a small preview of a page (template + ink).
/// Runs on the main actor; fine for the page manager's lazily-loaded rows, to be profiled on large notes.
@MainActor
enum PageThumbnail {
    static func render(page: PageRecord, drawing: PKDrawing, width: CGFloat = 120) -> UIImage {
        let pageRect = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        let scale = width / CGFloat(page.width)
        let size = CGSize(width: width, height: CGFloat(page.height) * scale)

        let background = PageBackgroundView(frame: pageRect)
        background.template = page.background

        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: pageRect, scale: scale)
        }

        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)
            background.layer.render(in: cg)
            cg.restoreGState()
            ink.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
