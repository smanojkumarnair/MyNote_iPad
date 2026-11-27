import SwiftUI
import NotebookCore

/// Sheet for reordering, duplicating, deleting and jumping to pages.
/// Every change here is undoable with the Undo/Redo buttons in this sheet.
struct PageManagerView: View {
    @ObservedObject var viewModel: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    private var pages: [PageRecord] { viewModel.note?.pages ?? [] }

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    PageRow(
                        viewModel: viewModel,
                        page: page,
                        number: index + 1,
                        isCurrent: index == viewModel.pageIndex,
                        canDelete: pages.count > 1,
                        onOpen: {
                            viewModel.pageIndex = index
                            dismiss()
                        },
                        onDuplicate: { Task { await viewModel.duplicatePage(at: index) } },
                        onDelete: { Task { await viewModel.deletePage(at: index) } })
                }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    // SwiftUI reports the destination in pre-removal coordinates.
                    let to = destination > from ? destination - 1 : destination
                    Task { await viewModel.movePage(from: from, to: to) }
                }
                .onDelete { offsets in
                    Task { for index in offsets.sorted(by: >) { await viewModel.deletePage(at: index) } }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { Task { await viewModel.undoPageChange() } } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(!viewModel.canUndoPages)
                    .accessibilityLabel("Undo page change")
                    Button { Task { await viewModel.redoPageChange() } } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(!viewModel.canRedoPages)
                    .accessibilityLabel("Redo page change")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { Task { await viewModel.addPage() } } label: {
                        Label("Add page", systemImage: "plus")
                    }
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct PageRow: View {
    @ObservedObject var viewModel: EditorViewModel
    let page: PageRecord
    let number: Int
    let isCurrent: Bool
    let canDelete: Bool
    let onOpen: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var image: UIImage?

    var body: some View {
        HStack(spacing: 16) {
            Button(action: onOpen) {
                thumbnail
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Go to page \(number)")

            VStack(alignment: .leading, spacing: 4) {
                Text("Page \(number)").font(.headline)
                if isCurrent {
                    Text("Currently open").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("Duplicate", systemImage: "plus.square.on.square", action: onDuplicate)
                Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    .disabled(!canDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Actions for page \(number)")
        }
        .padding(.vertical, 4)
        .task(id: "\(page.id.uuidString)-\(page.background.rawValue)") {
            image = await viewModel.thumbnail(for: page)
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color(.secondarySystemBackground)
                    .aspectRatio(CGFloat(page.width / page.height), contentMode: .fit)
            }
        }
        .frame(width: 90)
        .clipShape(shape)
        .overlay(shape.stroke(isCurrent ? Color.accentColor : Color.secondary.opacity(0.4),
                              lineWidth: isCurrent ? 3 : 1))
    }
}
