import SwiftUI
import PencilKit
import NotebookCore

struct EditorView: View {
    @StateObject private var viewModel: EditorViewModel
    @StateObject private var controller = CanvasController()
    @AppStorage("fingerDraws") private var fingerDraws = false
    @Environment(\.scenePhase) private var scenePhase

    /// Ink for the page currently on screen. Loaded before the canvas is created.
    @State private var loaded: LoadedPage?
    @State private var showPageManager = false

    private struct LoadedPage {
        let pageID: UUID
        let drawing: PKDrawing
        let readable: Bool
    }

    init(noteID: UUID, store: NoteStore) {
        _viewModel = StateObject(wrappedValue: EditorViewModel(noteID: noteID, store: store))
    }

    var body: some View {
        Group {
            if let error = viewModel.loadError {
                ContentUnavailableView("Can't open note",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else if let page = viewModel.currentPage {
                VStack(spacing: 0) {
                    if let loaded, !loaded.readable {
                        Label("This page's ink couldn't be read. It is shown read-only and left untouched on disk.",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote).padding(8).frame(maxWidth: .infinity)
                            .background(.yellow.opacity(0.25))
                    }
                    if let loaded, loaded.pageID == page.id {
                        CanvasView(
                            pageSize: CGSize(width: page.width, height: page.height),
                            background: page.background,
                            initialDrawing: loaded.drawing,
                            fingerDraws: fingerDraws,
                            isEditable: loaded.readable,
                            controller: controller,
                            onChange: { viewModel.drawingChanged(pageID: page.id, data: $0) })
                        .id(page.id)   // fresh canvas (and undo stack) per page
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    pageBar
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(viewModel.note?.title ?? "Note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .task { await viewModel.load() }
        .task(id: viewModel.currentPage?.id) { await loadCurrentPage() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await viewModel.flush() } }
        }
        .onDisappear { Task { await viewModel.flush() } }
        .sheet(isPresented: $showPageManager) { PageManagerView(viewModel: viewModel) }
    }

    // MARK: - Pieces

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            saveIndicator
            Button { controller.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!controller.canUndo)
                .accessibilityLabel("Undo")
                .keyboardShortcut("z", modifiers: .command)
            Button { controller.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!controller.canRedo)
                .accessibilityLabel("Redo")
                .keyboardShortcut("z", modifiers: [.command, .shift])
            Menu {
                Toggle("Draw with finger", isOn: $fingerDraws)
                Picker("Page background", selection: Binding(
                    get: { viewModel.currentPage?.background ?? .ruled },
                    set: { value in Task { await viewModel.setBackground(value) } })) {
                    ForEach(PageBackground.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
            } label: { Image(systemName: "slider.horizontal.3") }
            .accessibilityLabel("Page and input settings")
        }
    }

    @ViewBuilder
    private var saveIndicator: some View {
        switch viewModel.saveState {
        case .saved:
            Label("Saved", systemImage: "checkmark.circle").labelStyle(.titleAndIcon)
                .font(.caption).foregroundStyle(.secondary)
        case .pending:
            Label("Saving…", systemImage: "arrow.triangle.2.circlepath").labelStyle(.titleAndIcon)
                .font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Button {
                Task { await viewModel.flush() }
            } label: {
                Label("Not saved — tap to retry", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
            }
            .accessibilityHint(message)
        }
    }

    private var pageBar: some View {
        HStack(spacing: 24) {
            Button { goToPage(viewModel.pageIndex - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(viewModel.pageIndex == 0)
                .accessibilityLabel("Previous page")
            Text("Page \(viewModel.pageIndex + 1) of \(viewModel.note?.pages.count ?? 1)")
                .font(.subheadline.monospacedDigit())
            Button { goToPage(viewModel.pageIndex + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(viewModel.pageIndex >= (viewModel.note?.pages.count ?? 1) - 1)
                .accessibilityLabel("Next page")
            Button { showPageManager = true } label: { Image(systemName: "square.grid.2x2") }
                .accessibilityLabel("Page manager")
            Button { Task { await viewModel.addPage() } } label: { Image(systemName: "plus.rectangle.on.rectangle") }
                .accessibilityLabel("Add page")
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func goToPage(_ index: Int) {
        guard let count = viewModel.note?.pages.count, (0..<count).contains(index) else { return }
        viewModel.pageIndex = index
    }

    private func loadCurrentPage() async {
        guard let page = viewModel.currentPage else { return }
        let data = await viewModel.drawingData(for: page.id)
        if let data {
            if let drawing = try? PKDrawing(data: data) {
                loaded = LoadedPage(pageID: page.id, drawing: drawing, readable: true)
            } else {
                loaded = LoadedPage(pageID: page.id, drawing: PKDrawing(), readable: false)
            }
        } else {
            loaded = LoadedPage(pageID: page.id, drawing: PKDrawing(), readable: true)
        }
    }
}
