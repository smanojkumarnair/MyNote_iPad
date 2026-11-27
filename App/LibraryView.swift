import SwiftUI
import NotebookCore

private enum LibrarySection: String, CaseIterable, Identifiable {
    case allNotes = "All Notes"
    case recentlyDeleted = "Recently Deleted"
    var id: String { rawValue }
    var icon: String { self == .allNotes ? "square.stack" : "trash" }
}

struct LibraryView: View {
    @StateObject var viewModel: LibraryViewModel
    @State private var section: LibrarySection? = .allNotes
    @State private var path: [NoteManifest] = []
    @State private var renameTarget: NoteManifest?
    @State private var renameText = ""
    @State private var deleteTarget: NoteManifest?

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 20)]

    var body: some View {
        NavigationSplitView {
            List(LibrarySection.allCases, selection: $section) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationTitle("Library")
        } detail: {
            NavigationStack(path: $path) {
                content
                    .navigationTitle(section?.rawValue ?? "All Notes")
                    .toolbar {
                        if section != .recentlyDeleted {
                            ToolbarItem(placement: .primaryAction) {
                                Button {
                                    Task { if let note = await viewModel.createNote() { path.append(note) } }
                                } label: { Label("New Note", systemImage: "square.and.pencil") }
                                .accessibilityLabel("New note")
                            }
                        }
                    }
                    .navigationDestination(for: NoteManifest.self) { note in
                        EditorView(noteID: note.id, store: viewModel.store)
                    }
            }
        }
        .task { await viewModel.refresh() }
        .onChange(of: path) { _, _ in Task { await viewModel.refresh() } }
        .alert("Rename note", isPresented: Binding(
            get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let note = renameTarget { Task { await viewModel.rename(note, to: renameText) } }
            }
        }
        .confirmationDialog(
            "Delete this note permanently?",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) {
                if let note = deleteTarget { Task { await viewModel.deleteForever(note) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        let isTrash = section == .recentlyDeleted
        let items = isTrash ? viewModel.trashed : viewModel.notes

        VStack(spacing: 0) {
            if viewModel.unreadableCount > 0 {
                Label("\(viewModel.unreadableCount) note(s) could not be read and were left untouched.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.yellow.opacity(0.25))
            }
            if items.isEmpty {
                ContentUnavailableView(
                    isTrash ? "Nothing deleted" : "No notes yet",
                    systemImage: isTrash ? "trash" : "pencil.and.scribble",
                    description: Text(isTrash ? "Deleted notes appear here." : "Tap New Note to start writing."))
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(items) { note in card(for: note, isTrash: isTrash) }
                    }
                    .padding(20)
                }
            }
        }
    }

    @ViewBuilder
    private func card(for note: NoteManifest, isTrash: Bool) -> some View {
        let tile = VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemBackground))
                .aspectRatio(0.75, contentMode: .fit)
                .overlay(Image(systemName: "doc.text").font(.largeTitle).foregroundStyle(.tertiary))
            Text(note.title).font(.headline).lineLimit(1)
            Text("\(note.pages.count) page\(note.pages.count == 1 ? "" : "s") · \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)

        if isTrash {
            tile.contextMenu {
                Button("Restore", systemImage: "arrow.uturn.backward") { Task { await viewModel.restore(note) } }
                Button("Delete Permanently", systemImage: "trash", role: .destructive) { deleteTarget = note }
            }
        } else {
            NavigationLink(value: note) { tile }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { renameText = note.title; renameTarget = note }
                    Button("Move to Recently Deleted", systemImage: "trash", role: .destructive) {
                        Task { await viewModel.moveToTrash(note) }
                    }
                }
        }
    }
}
