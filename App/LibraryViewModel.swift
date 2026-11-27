import SwiftUI
import NotebookCore

@MainActor
final class LibraryViewModel: ObservableObject {
    @Published private(set) var notes: [NoteManifest] = []
    @Published private(set) var trashed: [NoteManifest] = []
    @Published private(set) var unreadableCount = 0
    @Published var errorMessage: String?

    let store: NoteStore

    init(store: NoteStore) {
        self.store = store
    }

    func refresh() async {
        let listing = await store.listNotes()
        notes = listing.notes.filter { !$0.isTrashed && !$0.archived }
        trashed = listing.notes.filter { $0.isTrashed }
        unreadableCount = listing.unreadable.count
    }

    /// Creates a note and returns it so the caller can open it immediately.
    func createNote() async -> NoteManifest? {
        await perform { try await self.store.createNote() }
    }

    func rename(_ note: NoteManifest, to title: String) async {
        _ = await perform { try await self.store.rename(note.id, to: title) }
    }

    func moveToTrash(_ note: NoteManifest) async {
        _ = await perform { try await self.store.moveToTrash(note.id) }
    }

    func restore(_ note: NoteManifest) async {
        _ = await perform { try await self.store.restoreFromTrash(note.id) }
    }

    func deleteForever(_ note: NoteManifest) async {
        do {
            try await store.deletePermanently(note.id)
            await refresh()
        } catch {
            errorMessage = "Could not delete the note: \(error.localizedDescription)"
        }
    }

    private func perform<T>(_ work: () async throws -> T) async -> T? {
        do {
            let result = try await work()
            await refresh()
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}
