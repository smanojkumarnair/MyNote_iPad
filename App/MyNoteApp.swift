import SwiftUI
import NotebookCore

@main
struct MyNoteApp: App {
    // Product name: MyNote_iPad (confirmed by the owner). Clear trademark before any public release.
    private let storeResult: Result<NoteStore, Error> = Result {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        return try NoteStore(rootURL: base.appendingPathComponent("MyNote_iPad", isDirectory: true))
    }

    var body: some Scene {
        WindowGroup {
            switch storeResult {
            case .success(let store):
                LibraryView(viewModel: LibraryViewModel(store: store))
            case .failure(let error):
                ContentUnavailableView(
                    "Storage unavailable",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("Your notes could not be opened: \(error.localizedDescription)"))
            }
        }
    }
}
