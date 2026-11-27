# MyNote_iPad — Slices 1–2: library, persistence, PencilKit editor, page manager

Built from `iPad_AI_Notebook_Build_Specification_and_Master_Prompts.md` (v1.0, 2026-11-24).

> **Build status: NOT compiled, NOT tested.**
> This slice was written in a Linux workspace with no Swift toolchain or Xcode.
> Nothing here has been built or run. Expect to fix a few compile errors on first build.
> Run `swift test` first (Step 1 below) and report the real output.

## 1. Environment findings (spec step "inspect before editing")

| Item | Finding |
|---|---|
| Existing repository | None provided. Greenfield. |
| Toolchain in the authoring workspace | Linux, no `swift`, no `xcodebuild`. |
| Deployment target | **iPadOS 17** (confirmed by the owner). |
| Persistence choice | File-backed JSON manifest + binary ink files (no SwiftData/Core Data yet). |
| Product name | **MyNote_iPad** (confirmed). Underscore used because Xcode/Swift names can't contain spaces. Trademark check still needed before public release. |

## 2. What this slice implements

Sprint 1 (shell + persistence) and the core of Sprint 2 (PencilKit canvas) from Appendix D.

- **NotebookCore** (Swift package, no UIKit/PencilKit, testable with `swift test`):
  versioned `NoteManifest`, `PageRecord`, `NoteStore` actor with atomic writes,
  Recently Deleted (soft delete), permanent delete, add page, page background,
  corrupt/newer-schema manifests reported and preserved (never overwritten).
- **App/** (SwiftUI + PencilKit):
  library with sidebar (All Notes / Recently Deleted), grid, create, rename,
  move to trash, restore, confirmed permanent delete, empty states, error alerts;
  editor with PencilKit canvas, system tool picker (pen/marker/pencil/eraser/lasso),
  undo/redo (⌘Z / ⇧⌘Z), debounced autosave (800 ms) plus flush on page change,
  backgrounding and leaving the editor, save-state indicator with retry,
  multi-page navigation, ruled/grid/dotted/blank backgrounds,
  "draw with finger" toggle (default: Pencil only).

### Slice 2 additions (page manager)

- **Core:** `PageCommand` (add / remove / move / setBackground, each with an exact inverse),
  `PageHistory` (undo/redo stacks), and `NoteStore` page operations: `insertPage`,
  `removePage` (refuses to remove the last page; ink file is kept so undo restores it),
  `movePage`, `duplicatePage` (copies ink before changing the manifest), and `apply(_:noteID:)`.
- **App:** `PageManagerView` sheet (toolbar grid button): live thumbnails, drag to reorder,
  swipe/menu delete, duplicate, jump to page, add page, and Undo/Redo for page changes.
  Page background changes from the settings menu are also undoable.
- **Tests added:** `PageOperationsTests.swift` (move, invalid index, last-page guard, ink survives
  remove + restore, idempotent insert, duplicate copies ink independently, command/inverse round trip)
  and `PageHistoryTests`.

## 2b. Build with GitHub Actions (no Mac needed)

1. Push this folder to a GitHub repository (public repos get free macOS minutes).
2. Open the repo's **Actions** tab → *Build MyNote_iPad*. It runs `swift test`, generates the Xcode
   project from `project.yml` (XcodeGen), builds an **unsigned** iPad app and packages `MyNote_iPad.ipa`.
3. On success, download the `MyNote_iPad-ipa` artifact. On failure, download the `logs` artifact
   (`test.log`, `build.log`) and send them to Claude.
4. The `.ipa` is **unsigned**. Install it with Sideloadly (Windows or Mac) and your free Apple ID:
   connect the iPad by cable, turn on Developer Mode (Settings → Privacy & Security), drag the `.ipa`
   into Sideloadly, enter your Apple ID. Free-ID installs expire after 7 days and must be redone;
   a paid Developer account ($99/yr) avoids that and enables TestFlight.
5. After installing, trust the profile: Settings → General → VPN & Device Management.

## 3. Set-up (Xcode on a Mac)

1. **Step 1 – verify the core.** In `MyNote_iPad/`: `swift test`
2. **Step 2 – create the app target.** Xcode → New Project → iOS App, name `MyNote_iPad`,
   SwiftUI, deployment target iPadOS 17, iPad only.
3. Delete the template `ContentView.swift` and the template `@main` file.
4. Drag the files in `App/` into the project (copy items; add to the app target).
5. File → Add Package Dependencies → Add Local… → select this folder; add the
   `NotebookCore` library to the app target.
6. Build and run on an iPad or iPad simulator. Use a physical iPad + Apple Pencil for real validation.

## 4. Manual verification steps

1. Launch → empty state "No notes yet". Tap **New Note** → editor opens, tool picker appears.
2. Draw with Apple Pencil. Indicator shows "Saving…" then "Saved".
3. Undo/redo with the toolbar and ⌘Z / ⇧⌘Z (hardware keyboard).
4. Tap **Add page**, draw, go back and forward between pages: ink on each page is kept.
5. Force-quit the app right after drawing (wait ≥1 s for "Saved" first), relaunch, reopen the note: ink is present.
6. Page settings menu → change background; toggle "Draw with finger" and check finger input.
7. Library: long-press a note → Rename; → Move to Recently Deleted; open Recently Deleted → Restore;
   Delete Permanently shows a confirmation.
8. Airplane mode: everything above must still work (no network code exists in this slice).
9. Page manager: draw something different on 3 pages, open the grid button. Thumbnails show each page's ink.
10. Drag page 1 to the end; close the sheet; confirm page order and that the same page stays selected.
11. Duplicate a page: the copy has the same ink; drawing on the copy must not change the original.
12. Delete a page, then tap Undo in the sheet: the page returns in the same position WITH its ink.
13. With one page left, Delete must be disabled. Redo after Undo must work; a new action clears Redo.

## 5. Requirement traceability (this slice)

| Req | Status | Where | Tests |
|---|---|---|---|
| FR-001 (create/rename/delete + trash) | Partial: no folders, duplicate, move, archive UI | `NoteStore`, `LibraryView` | `NoteStoreTests` (create, rename, trash/restore/delete) |
| FR-003 (multi-page note, background) | Partial: page add/duplicate/delete/reorder done; no size/orientation picker | `NoteManifest`, `PageManagerView` | `testAddPageInheritsBackground`, `PageOperationsTests` |
| FR-004 (Pencil + finger, pen/highlighter/eraser) | Implemented via system `PKToolPicker`; custom presets not yet | `CanvasView` | Manual only |
| FR-005 (pressure/tilt) | Provided by PencilKit; unverified | `CanvasView` | Manual only |
| FR-006 (undo/redo all edits) | **Partial.** Ink undo (PencilKit) and page-operation undo (page manager) are two separate stacks. Not yet one unified history; text/objects don't exist yet | `CanvasController`, `PageHistory` | `PageHistoryTests`, `testApplyThenInverseRestoresOriginalOrder` |
| FR-019 (accessibility) | Partial: labels on toolbar controls; no VoiceOver audit | App views | None |
| Data integrity (spec 9.3, autosave) | Atomic writes, schema guard, no overwrite of unreadable data | `NoteStore`, `EditorViewModel` | `testCorruptManifestIsReportedNotDeleted`, `testNewerSchemaIsRejected`, `testDataSurvivesStoreRecreation` |

Not started: FR-002, 007–018, 020 (text/images/shapes, PDF, search, audio, AI, sync, export, consent).

## 6. Known limitations and risks

- **Uncompiled.** The biggest risk is small API-level mistakes in the SwiftUI/PencilKit code.
- No pinch-zoom on the page yet (needs the PencilKit zoom spike from D.3).
- Library (note grid) thumbnails are still placeholders; only page-manager thumbnails are rendered.
- Page thumbnails render on the main actor, lazily per row. Profile with large notes (spec D.3 / section 16).
- Ink and page undo are separate (see FR-006). Undoing a page change does not undo ink and vice versa.
- Removed pages' ink files stay on disk until the whole note is permanently deleted (needed for undo). A cleanup pass for orphaned files is not written yet.
- If applying an undo/redo fails on disk, the history stacks can disagree with the manifest until reopen. Error is shown; no data is lost.
- Autosave rewrites the small manifest on every ink save to bump `revision`/`updatedAt`. Fine for now, revisit for large notes.
- An ink file that fails to decode is shown read-only and not overwritten; there is no repair/export path yet.
- Titles cannot be edited from inside the editor yet.
- PencilKit latency, palm rejection and memory are unverified. Spec D.3 requires a physical-iPad spike.

## 7. Proposed next bounded slice

Fix whatever the first Mac build/test run reports. Then Sprint 3 remainder (text boxes, images, shapes, lasso/object
model, one unified undo history), then Sprint 4 (PDF import with the original preserved).

## 8. Decisions needed from you

1. Oldest supported iPad model (iPadOS 17 minimum is confirmed).
2. Apple-only sync (CloudKit) vs. provider-neutral backend, needed before the sync work.
3. AI provider approach (on-device vs. server gateway). Not needed until Sprint 7.
