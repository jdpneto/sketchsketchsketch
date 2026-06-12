# Sketch Sketch Sketch — Product Bible

**Status:** Canonical requirements document. Version 1.0 — 2026-06-12.

This document is the source of truth for what the app must do. It is written for
LLM implementers. It deliberately stays at the *requirements* level: each phase
below gets its own detailed design/brainstorm session before implementation
begins. When a phase spec conflicts with this bible, the bible wins unless the
bible is amended first.

Requirement IDs (e.g. `P2-04`) are stable — never renumber them; append new ones.

---

## 1. Vision

A native iPadOS handwritten note-taking and document annotation app combining
the best of GoodNotes and Notability, while remaining:

- **Free.** No subscriptions, paywalls, in-app purchases, or accounts.
- **Offline-first.** Fully functional with no network connection.
- **Focused.** Note-taking and annotation, not AI. Premium Apple Pencil
  experience above all else.

**Working name:** Sketch Sketch Sketch (repo/project: `sketchsketchsketch`).
**Distribution:** App Store, free.
**Platform:** iPadOS 18.0+, iPad only. Apple Pencil (all generations supported
by the device) is the primary input; finger and keyboard input must still work.

## 2. Non-Goals

These are explicitly out of scope. Do not build them, scaffold for them, or
add abstractions "for later":

- macOS, iPhone, Windows, Android, or web versions.
- Account creation, login, or any server backend.
- Subscriptions or any monetization.
- AI chatbots, generative content, cloud AI services, or paid third-party AI.
- Real-time collaboration / multi-user editing.

## 3. Cross-Cutting Requirements

Apply to every phase. Every phase spec must address these where relevant.

| ID | Requirement |
|----|-------------|
| X-01 | Works fully offline; no feature may require a network connection (iCloud backup syncs opportunistically). |
| X-02 | Cold app start to usable library in under 2 seconds on a baseline device (A14 iPad, e.g. iPad 10th gen). |
| X-03 | Inking uses PencilKit's low-latency pipeline; never insert layers that add ink latency. 120 Hz on ProMotion displays. |
| X-04 | Scrolling and zooming pages stays at native display refresh rate; no visible tiling artifacts at rest. |
| X-05 | Native iPadOS design language: standard navigation, context menus, drag and drop, keyboard shortcuts, pointer support. |
| X-06 | Full dark mode support, including paper rendering (templates invert tastefully, user ink colors preserved). |
| X-07 | Accessibility: VoiceOver labels on all controls, Dynamic Type in UI chrome, sufficient contrast, Reduce Motion respected. |
| X-08 | All processing on-device. Only Apple frameworks (PencilKit, PDFKit, Vision, Speech, etc.) — no third-party AI/analytics SDKs. |
| X-09 | No data leaves the device except via user-initiated share/export and iCloud backup. Privacy manifest accurate; no tracking. |
| X-10 | Autosave everything continuously; the app may be killed at any moment without data loss. No "Save" button. |
| X-11 | Document format is versioned from day one (`formatVersion` in manifest) with a forward-migration policy. |
| X-12 | Battery: no busy polling, no background work beyond audio recording and iCloud sync. |
| X-13 | Undo/redo for every user-visible mutation, including library operations where practical. |

## 4. Technical Foundations (Locked Decisions)

| Decision | Choice |
|----------|--------|
| UI | SwiftUI-first; UIKit interop where PencilKit/PDFKit require it (canvas, PDF view, tool picker). |
| Inking | PencilKit (`PKCanvasView`, `PKDrawing`, `PKToolPicker` or custom tool UI over PencilKit tools). |
| PDF | PDFKit for rendering and annotation storage. |
| Recognition | Vision framework for on-device handwriting recognition; Speech framework for transcription; PencilKit/Scribble for system features. |
| Persistence | Each notebook is a **file package** (directory bundle, `UIDocument`-based): JSON manifest + per-page drawing data + assets + imported originals + annotation layers. |
| Metadata/index | SwiftData store for the library index (titles, folders, tags, favorites, recents, search index). The file packages remain the truth; the index is rebuildable. |
| Backup | iCloud Drive (ubiquity container) holding the document packages. Local-first: iCloud unavailable ⇒ everything still works. |
| Language/tooling | Swift 6, Xcode 26+, Swift Package Manager for any dependencies (expected: none beyond Apple frameworks). |
| Testing | XCTest unit tests for model/format/index logic; UI tests for critical flows per phase. |

## 5. Phases

Phases are sequential. Each phase ends with a working, shippable app. Do not
start a phase before the previous one is complete, and brainstorm/spec each
phase individually before implementing it.

---

### Phase 1 — Foundation & Library

The app shell, document format, and the "digital filing cabinet."

| ID | Requirement |
|----|-------------|
| P1-01 | Xcode project, app target, CI-friendly build; runs on iPad simulator and device. |
| P1-02 | Notebook document format defined and versioned (file package per §4); create, open, autosave, close. |
| P1-03 | Library view: grid/list of notebooks and folders with covers/thumbnails. |
| P1-04 | Folders and unlimited nested subfolders; create, rename, move, delete (with confirmation/trash). |
| P1-05 | Notebook operations: create, rename, duplicate, move, delete. |
| P1-06 | Favorites: mark/unmark any notebook or folder; favorites view. |
| P1-07 | Recents view: notebooks ordered by last opened/edited. |
| P1-08 | Tags: assign multiple tags to notebooks; manage (rename/delete) tags; filter library by tag. |
| P1-09 | Paper templates: blank, ruled, grid, dotted; selectable per notebook with per-page override later. |
| P1-10 | Custom paper templates: user can import an image/PDF page as a template. |
| P1-11 | Page orientation per notebook: portrait or landscape; standard page sizes (at minimum A4 and US Letter). |
| P1-12 | Notebook covers: small set of built-in covers; cover shown in library. |
| P1-13 | Library search by notebook/folder title and tag (simple, instant; full search engine is Phase 6). |
| P1-14 | Open a notebook into a page view (read-only canvas placeholder is acceptable in this phase). |

### Phase 2 — Handwriting Core

The reason the app exists. This phase gets the most polish budget.

| ID | Requirement |
|----|-------------|
| P2-01 | PencilKit canvas per page; ink renders with pressure and tilt response. |
| P2-02 | Pen styles: fountain pen, ballpoint pen, pencil, highlighter. |
| P2-03 | Per-tool color (full color picker + preset swatches) and stroke thickness; tool settings persist. |
| P2-04 | Eraser: stroke eraser and pixel eraser. |
| P2-05 | Palm rejection (system); "pencil-only" mode toggle that ignores finger drawing (finger scrolls). |
| P2-06 | Apple Pencil double-tap (and Pencil Pro squeeze/barrel-roll where available) honoring the user's system setting. |
| P2-07 | Unlimited pages: add page (end or in-between), delete page, infinite "next page" while writing; fast page navigation (thumbnail sidebar/scrubber). |
| P2-08 | Smooth zoom (pinch) and pan; write while zoomed. |
| P2-09 | Undo/redo with deep history, including via standard gestures/shortcuts. |
| P2-10 | Straight-line assistance: hold stroke to snap to a line/perfect shape (PencilKit shape recognition). |
| P2-11 | Scribble support in all text fields. |
| P2-12 | Per-page paper template override (change template of an existing page; ink is preserved). |
| P2-13 | Drawing data autosaves incrementally; a 200-page notebook opens its first page in under 1 second. |

### Phase 3 — Content Objects & Editing

Everything on a page beyond ink.

| ID | Requirement |
|----|-------------|
| P3-01 | Insert images (photo library, camera, Files, paste, drag-and-drop). |
| P3-02 | Insert shapes (line, arrow, rectangle, ellipse; stroke/fill style options). |
| P3-03 | Insert text boxes: font, size, bold/italic/underline, color, alignment. |
| P3-04 | Move, resize, and rotate any object with standard handles; snapping guides. |
| P3-05 | Lasso selection: select ink and/or objects; move, resize, rotate selection. |
| P3-06 | Copy, cut, paste, duplicate for selections and objects — within a page, across pages, and across notebooks. |
| P3-07 | Rearrange pages (drag in thumbnail view); copy/move pages between notebooks. |
| P3-08 | Z-order control for objects (bring forward / send back). Ink always renders in its own layer above paper. |

### Phase 4 — PDF Import & Annotation

| ID | Requirement |
|----|-------------|
| P4-01 | Import PDF from Files, share sheet ("Open in"), and drag-and-drop into the library or a notebook. |
| P4-02 | The original PDF is preserved untouched inside the document package. |
| P4-03 | All annotations live in a separate, always-editable layer keyed to PDF pages; reopening restores full editability. |
| P4-04 | Annotate with the full Phase 2/3 toolset: freehand ink, highlighter, shapes, text boxes, images. |
| P4-05 | Text-anchored markup on PDFs with selectable text: highlight, underline, strike-through. |
| P4-06 | Text comments: pop-up note annotations anchored to a point or text selection. |
| P4-07 | Insert, between PDF pages, regular notebook pages (mixed documents). |
| P4-08 | PDF outline/table of contents navigation and page thumbnails. |
| P4-09 | Large PDFs (500+ pages) open and scroll without blocking the UI. |

### Phase 5 — Other Import Formats

| ID | Requirement |
|----|-------------|
| P5-01 | Import .docx, .pptx, Pages, and Keynote files by converting to PDF on import using system rendering (no third-party converters); the converted PDF then behaves exactly as Phase 4. |
| P5-02 | The original file is kept inside the package alongside its PDF rendition. |
| P5-03 | If a format can't be rendered on-device, fail gracefully with a clear message (suggest exporting to PDF from the source app). |
| P5-04 | Import images (PNG, JPG, HEIC) as full pages or as objects on an existing page (user choice). |
| P5-05 | Multi-file import (batch) from Files and the share sheet. |

### Phase 6 — Search & Handwriting Recognition

| ID | Requirement |
|----|-------------|
| P6-01 | On-device handwriting recognition (Vision) indexes ink in the background; no UI jank while indexing. |
| P6-02 | Global search: handwritten content, typed text boxes, PDF text content, notebook/folder titles, and tags — from one search field. |
| P6-03 | In-document search with hit highlighting on the page and next/previous navigation. |
| P6-04 | Convert handwriting to text: select ink (lasso) → convert; result becomes an editable text box. |
| P6-05 | Search index is local, incremental, and rebuildable; persists across launches; queries return in under 300 ms on a 100-notebook library. |
| P6-06 | Recognition language follows system/user-selected language(s) supported by Vision. |

### Phase 7 — Export & Share

| ID | Requirement |
|----|-------------|
| P7-01 | Export notebook (or page range) as PDF: vector ink where possible, annotations preserved as flattened content. |
| P7-02 | For annotated PDFs, export the original PDF with annotations burned in (flattened) — page count and text content of the original preserved. |
| P7-03 | Export page(s) as images (PNG/JPEG). |
| P7-04 | Share via the standard iPadOS share sheet from library and from within a document. |
| P7-05 | Export the native document package for backup/transfer between devices (round-trips losslessly). |

### Phase 8 — iCloud Backup

| ID | Requirement |
|----|-------------|
| P8-01 | Document packages live in the app's iCloud Drive container when iCloud is available; otherwise local Documents. No account besides the user's existing Apple ID; no prompts beyond the system's. |
| P8-02 | Local-first: all operations work offline; sync is opportunistic and silent. |
| P8-03 | Conflict handling: latest-wins with the losing version preserved (recoverable), never silent data loss. |
| P8-04 | Sync/backup status visible but unobtrusive (e.g. subtle per-notebook indicator); user can toggle iCloud off entirely. |

### Phase 9 — Audio Recording (Nice-to-Have)

Optional. Ship only after Phases 1–8 are solid. Cuttable without affecting anything else.

| ID | Requirement |
|----|-------------|
| P9-01 | Record audio while taking notes; recording attached to the notebook. |
| P9-02 | Ink strokes are timestamped against the recording; playback highlights/replays notes in sync (Notability-style). |
| P9-03 | Tap a stroke/region to jump playback to the moment it was written. |
| P9-04 | On-device transcription via the Speech framework where the language is supported; searchable transcript. If unsupported, plain audio recording is acceptable (no third-party services). |
| P9-05 | Recording continues with the app in background (standard audio background mode); clear recording indicator. |

---

## 6. Apple Intelligence / AI Policy

AI is not a feature pillar. Only adopt a capability when **all** are true: it
ships in an Apple framework, it is free to the user, it runs on-device (or
Apple-provided at no cost), and it is optional and unobtrusive. Everything must
degrade gracefully on devices without Apple Intelligence. Examples within
policy: Vision handwriting recognition, Speech transcription, Scribble,
PencilKit shape recognition. Anything resembling a chatbot or content
generation is out (see §2).

## 7. Success Criteria

The finished product (Phases 1–8) must:

1. Feel as good to write in as GoodNotes/Notability: no perceptible ink latency, beautiful pen rendering, reliable palm rejection.
2. Annotate a 300-page PDF smoothly, preserving the original and keeping annotations editable forever.
3. Organize hundreds of notebooks with folders, tags, favorites, and instant search — including handwriting search.
4. Run entirely offline, start fast, and never lose a stroke.
5. Pass App Store review as a free app with an accurate privacy manifest and no tracking.

## 8. Amendment Process

This bible changes only by explicit decision (a commit touching this file with
rationale in the commit message). Phase specs live in `docs/specs/` and must
reference the requirement IDs they implement.
