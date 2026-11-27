import Foundation

/// A reversible page-level edit. Every command has an exact inverse, which is what makes
/// page operations undoable (FR-006). Ink strokes are undone by PencilKit's own undo manager.
public enum PageCommand: Equatable, Sendable {
    /// Insert `page` at `index`. Used for "add page" and "duplicate page".
    case add(page: PageRecord, index: Int)
    /// Remove `page`; `index` is where it was, so the inverse can put it back.
    /// The page's ink file stays on disk, so undoing a removal restores the ink too.
    case remove(page: PageRecord, index: Int)
    /// Move the page at `from` so it ends up at `to` (indices in the resulting array).
    case move(from: Int, to: Int)
    case setBackground(pageID: UUID, from: PageBackground, to: PageBackground)

    public var inverse: PageCommand {
        switch self {
        case .add(let page, let index):
            return .remove(page: page, index: index)
        case .remove(let page, let index):
            return .add(page: page, index: index)
        case .move(let from, let to):
            return .move(from: to, to: from)
        case .setBackground(let id, let from, let to):
            return .setBackground(pageID: id, from: to, to: from)
        }
    }
}

/// Undo/redo stacks for page commands. Pure value type, no I/O.
public struct PageHistory: Equatable, Sendable {
    public private(set) var undoStack: [PageCommand] = []
    public private(set) var redoStack: [PageCommand] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Call after a user-initiated command has been applied. Clears the redo stack.
    public mutating func record(_ command: PageCommand) {
        undoStack.append(command)
        redoStack.removeAll()
    }

    /// Returns the command to APPLY in order to undo the latest change.
    public mutating func popUndo() -> PageCommand? {
        guard let command = undoStack.popLast() else { return nil }
        redoStack.append(command)
        return command.inverse
    }

    /// Returns the command to APPLY in order to redo the latest undone change.
    public mutating func popRedo() -> PageCommand? {
        guard let command = redoStack.popLast() else { return nil }
        undoStack.append(command)
        return command
    }
}
