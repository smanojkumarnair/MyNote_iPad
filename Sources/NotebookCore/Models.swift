import Foundation

/// Page background template. Immutable definition; rendering lives in the UI layer.
public enum PageBackground: String, Codable, CaseIterable, Hashable, Sendable {
    case blank, ruled, grid, dotted
}

/// One page of a note. Identity is the UUID, never the array position (spec 9.3).
public struct PageRecord: Codable, Identifiable, Hashable, Sendable {
    public static let defaultWidth: Double = 768
    public static let defaultHeight: Double = 1086   // ~A4 aspect ratio

    public var id: UUID
    public var width: Double
    public var height: Double
    public var background: PageBackground

    public init(
        id: UUID = UUID(),
        width: Double = PageRecord.defaultWidth,
        height: Double = PageRecord.defaultHeight,
        background: PageBackground = .ruled
    ) {
        self.id = id
        self.width = width
        self.height = height
        self.background = background
    }
}

/// Small, versioned metadata record for a note (manifest.json).
/// Ink and other heavy content live in separate files.
public struct NoteManifest: Codable, Identifiable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    /// Monotonic counter, incremented on every committed change (future sync use).
    public var revision: Int
    public var pinned: Bool
    public var archived: Bool
    /// Non-nil means the note is in "Recently Deleted".
    public var deletedAt: Date?
    public var pages: [PageRecord]

    public var isTrashed: Bool { deletedAt != nil }

    public init(
        schemaVersion: Int = NoteManifest.currentSchemaVersion,
        id: UUID = UUID(),
        title: String,
        createdAt: Date,
        updatedAt: Date,
        revision: Int = 1,
        pinned: Bool = false,
        archived: Bool = false,
        deletedAt: Date? = nil,
        pages: [PageRecord]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.revision = revision
        self.pinned = pinned
        self.archived = archived
        self.deletedAt = deletedAt
        self.pages = pages
    }
}

/// Result of scanning the library. Unreadable notes are reported, never silently dropped or deleted.
public struct LibraryListing: Sendable {
    public var notes: [NoteManifest]
    /// Folder names whose manifest could not be read (corrupt or from a newer app version).
    public var unreadable: [String]
}

public enum NoteStoreError: Error, Equatable {
    case noteNotFound(UUID)
    case pageNotFound(UUID)
    case unsupportedSchema(found: Int)
    case cannotDeleteLastPage
    case invalidPageIndex(Int)
}
