# Multiple documents and windows

CrispOffice should keep multiple Writer documents, spreadsheets, presentations,
and PDFs open together. A file opens in a tab and can move to its own window.
The same file can have two views with independent positions and a shared edit
history.

**Status, 14 December 2026:** every editor keeps several documents open, each
in its own session with its controller, file path, unsaved state and undo
history. A tab strip appears above the ribbon as soon as the current editor has
more than one document. New and Open add a tab, an unedited sample or blank
document gives way instead, and a file that is already open is shown again.
Ctrl+Tab and Ctrl+Shift+Tab switch, closing a changed tab asks about that
document, and quitting asks about every changed document in turn. Caret,
selection, scroll position, zoom and an unfinished cell entry stay with their
document.

Still open in step 2: reopening the tabs of the last session after a restart,
reordering tabs by dragging, opening several files in one go, and the memory
measurements listed below. Steps 3 and 4 have not started.

## Implementation order

1. **Per-document sessions.** Move the file identity, native access bookmark,
   format, controller, edits, undo history, save queue, and recovery metadata
   into a session keyed by document identity. An untitled document gets its
   own identity until the first save. Opening an existing file activates
   its session, including when the file is reached through another path.
   Route asynchronous import, save, and recovery completions back to the
   session that started them.
2. **Tabs in the existing Flutter window.** Mount the selected editor and
   retain each tab's caret, selection, scroll position, zoom, and active
   worksheet or slide. Target File and Edit commands to the active tab.
   Support tab navigation, independent dirty state, save and close prompts,
   Finder and recent-file opens, and session restoration after quit. Warn
   before closing any dirty session whose pending edits are at risk.
3. **Native macOS windows.** Move an open tab between windows while retaining
   its session. Handle window focus, menu routing, shortcuts, drag and drop,
   clipboard, file dialogs, screen restoration, and quit with multiple dirty
   sessions. Prototype with the existing AppKit runner and qualify the Flutter
   windowing path on our SDK. The single-engine macOS APIs in the current SDK
   are experimental. A multi-engine AppKit host is another viable path, with
   explicit message passing across Dart isolates and an audit of plugin
   lifetimes. Select the production path after profiling both candidates.
   [Flutter desktop embedding options](https://docs.flutter.dev/add-to-app)
4. **Two live views of one file.** Split document commands and save ownership
   from view state. Qualify two views inside one window first, then expose
   the same operation across native windows. Keep a single editable model,
   revision sequence, and save queue per file, with independent selection,
   viewport, and layout in each view. Test undo and redo from either view,
   layout invalidation, external modification, and closing either view during
   an open or save. Route conflicting writes through the session.

## Resource and verification targets

- Keep layout, paint, proofing and preview work paused for hidden tabs. Keep
  dirty models and undo history resident or backed by recoverable storage.
  Limit decoded images, page textures, and thumbnails with bounded caches.
  Share fonts, settings and reusable proofing resources at the application
  level. Give each visible view its own viewport-dependent layout.
- Record a release-build baseline on the target Mac with one open file.
  Compare footprint, CPU while idle, tab-switch and window-open latency,
  and scroll frame times with ten mixed files and two visible large files.
  Include image-heavy DOCX and PDF, a large spreadsheet, and slides with
  embedded images. Measure retained memory after closing all files.
- Unit-test duplicate-open routing, command targeting, independent histories,
  cancellation and overlapping saves, and recovery. Run live macOS tests for
  Finder opens, Cmd+N/O/S/W, tab and window switching, close and quit prompts,
  app restore, and editing the same file from two views. Confirm documents
  reopen correctly after saves and restart.

Tabs are the first user-facing milestone. Native windows and simultaneous
editing of the same file are subsequent milestones with separate acceptance.
