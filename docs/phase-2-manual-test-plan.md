# Phase 2 — Handwriting Core: Manual Test Plan

Hands-on checklist for testing Phase 2 on a **physical iPad with Apple Pencil**
(the simulator can't exercise pressure/tilt/latency/squeeze). Covers P2-01…P2-13
plus the cross-cutting requirements that are best judged by feel.

**Setup:** Open the app → create a notebook (＋ → New Notebook; pick a cover,
paper template, size, orientation) → tap it to open into the page view. You
should see the page with a docked toolbar (undo/redo · 4 pens · eraser · color ·
width · pencil-only toggle) and an add-page control.

Mark each item ✅/⚠️/❌ and jot notes.

---

## A. Pens, ink quality & per-tool settings (P2-01, P2-02, P2-03)

- [x] **Latency & feel** — Write a few sentences fast. Ink should track the
  Pencil with no perceptible lag; on a 120 Hz iPad it should feel "stuck to the
  tip." (X-03)
- [x] **Pressure & tilt** — Press harder / lighter and tilt the Pencil. Fountain
  pen and pencil should visibly vary width/shading with pressure & tilt.
- [x] **Four distinct pens** — Draw with each: **Fountain** (calligraphic, pressure-
  variable), **Ballpoint** (uniform solid), **Pencil** (textured/grainy),
  **Highlighter** (wide, translucent — overlapping strokes build up; ink under it
  still shows).
- [x] **Per-tool color** — Select fountain, open its color (tap the selected tool
  again, or the color swatch/picker), pick red. Switch to ballpoint, pick blue.
  Switch back to fountain → it should still be **red** (each pen remembers its own
  color).
- [x] **Per-tool width** — Set different widths per pen; confirm each pen keeps its
  own width when you switch away and back.
- [ ] **Settings persist across notebooks** — Set fountain=red/thick. Close the
  notebook, open a *different* notebook. Fountain should still be red/thick
  (settings are app-global). Force-quit the app and reopen — still red/thick.

## B. Eraser (P2-04)

- [x] **Stroke eraser** — Select eraser, set mode = **stroke**. Touch any part of a
  stroke → the **whole stroke** disappears.
- [x] **Pixel eraser** — Set mode = **pixel**. Drag across a stroke → it erases only
  the **part** you touch, splitting the stroke.
- [x] **Eraser width** — Change the eraser width; the pixel eraser footprint should
  change accordingly.
- [ ] Switching to the eraser and back to a pen returns you to that pen's settings.

## C. Pencil-only mode & palm rejection (P2-05)

- [ ] **Palm rejection** — Rest your palm on the screen while writing with the
  Pencil. Your palm should not draw.
- [ ] **Pencil-only OFF (default check)** — With the pencil-only toggle **off**,
  drawing with a **finger** should draw ink.
- [ ] **Pencil-only ON** — Turn the toggle **on**. Now a **finger** should **scroll**
  the page (not draw); only the **Pencil** draws. Toggle back off → finger draws
  again.

## D. Apple Pencil gestures (P2-06)

> Set your preferences first in **Settings → Apple Pencil** (double-tap action;
> and squeeze if you have Pencil Pro). The app honors the *system* setting.

- [ ] **Double-tap** — Double-tap the lower Pencil barrel. It should perform your
  configured action (e.g. switch to eraser / switch to previous tool / show color
  palette) inside the app.
- [ ] **Squeeze (Pencil Pro only)** — Squeeze; it should trigger your configured
  squeeze action. (No-op on non-Pro Pencils — that's expected.)
- [ ] Confirm the action matches what you set in Settings (the app shouldn't
  hard-code its own action).

## E. Pages — add / insert / delete / navigate (P2-07)

- [ ] **Add page** — Tap the add-page button → a new blank page appears at the end;
  the page indicator updates ("Page n of N").
- [ ] **Infinite next page** — On the **last** page, write near the **bottom edge**.
  A new blank page should auto-append so you can keep going.
- [ ] **Insert between** — Use the page menu/navigator to insert a page after the
  current one; confirm it lands in the right spot.
- [ ] **Delete page** — Delete a page (should refuse to delete the only page).
- [ ] **Thumbnail navigator** — Open the navigator; tap a thumbnail → it scrolls to
  that page. The current page is highlighted; the highlight tracks as you scroll.
- [ ] **Continuous scroll** — Scroll smoothly through many pages; no stutter or
  blank/black tiles at rest. (X-04)

## F. Zoom, pan & write-while-zoomed (P2-08)

- [ ] **Pinch-zoom a page** — Pinch to zoom into a page. Ink stays crisp (not a
  blurry bitmap).
- [ ] **Write while zoomed** — While zoomed in, write — strokes land in the right
  place at the right scale.
- [ ] **Pan while zoomed** — One-finger drag pans *within* the zoomed page; the
  notebook does **not** scroll to other pages while zoomed.
- [ ] **Zoom back out** — Pinch back to 1× → vertical page scrolling works again.

## G. Undo / redo (P2-09)

- [ ] **Undo a stroke** — Draw a stroke → tap **Undo** (or ⌘Z on a keyboard, or
  3-finger swipe left) → the stroke disappears. **Redo** brings it back.
- [ ] **Undo a page op** — Add a page → Undo → page count returns. Redo re-adds.
- [ ] **Deep history** — Draw ~10 strokes, then undo all the way back to blank, then
  redo all the way forward. No corruption, correct order.
- [ ] **Undo a shape snap** (see H) — after a snap, one undo returns the freehand
  stroke; redo re-snaps. Toggle several times — it should keep working.

## H. Shape snapping (P2-10)

> **Off by default.** First enable it: tap the **scribble** toggle at the far right
> of the toolbar (it highlights blue when on).
>
> Trigger: draw a shape, then — **without lifting** — **hold the Pencil still for
> ~½ second**. You'll feel a light tap (haptic) when the snap arms; lift and it
> snaps to a clean shape. A quick draw-and-lift (no hold) stays freehand, so it
> never snaps when you don't mean it to.

- [ ] **Enable** — Toggle shape snapping on (scribble icon → blue).
- [ ] **Line** — Draw a rough straight line, hold → snaps to a straight line.
- [ ] **Rectangle/Square** — Draw a rough box (closed), hold → snaps to a clean
  rectangle with **sharp corners** (no teardrop/"drop" blob).
- [ ] **Ellipse/Circle** — Draw a rough circle, hold → snaps to an ellipse.
- [ ] **Triangle** — Draw a rough triangle, hold → snaps to a triangle.
- [ ] **Arrow** — Draw a line with a little arrowhead, hold → snaps to a clean arrow.
- [ ] **No false snaps** — With snapping ON, write normal handwriting and lift
  *without* holding — it should **not** snap. Only a deliberate end-hold snaps.
- [ ] **Off means off** — Toggle snapping off → holding at a stroke's end does
  nothing.
- [ ] Snapped shapes keep the pen's color & thickness.

## I. Scribble (P2-11)

- [ ] In any text field (rename a notebook/folder, the library search box, the
  new-notebook title), **write with the Pencil** directly into the field — it
  should convert to typed text (system Scribble).

## J. Per-page paper template (P2-12)

- [ ] Draw some ink on a page. Use the page's **Change Paper** menu to switch its
  template (blank → ruled → grid → dotted). The **paper changes but your ink stays
  put**. Undo restores the previous paper.
- [ ] Different pages can have different templates within one notebook.

## K. Autosave & persistence (P2-13, X-10) — *the important one*

- [ ] **Reopen in-session** — Draw on a page → tap Back to the library → reopen the
  same notebook → your ink is **still there**.
- [ ] **Kill test (no Save button)** — Draw several strokes across a couple of
  pages. **Force-quit** the app (swipe up from the app switcher) *without* tapping
  anything. Relaunch → open the notebook → **nothing should be lost.**
- [ ] **Background test** — Draw, then send the app to the background (Home), wait a
  moment, force-quit, relaunch → ink persists.
- [ ] **Per-page** — Edit several pages, scroll away from each, reopen → every
  page's edits are saved.

## L. Dark mode (X-06)

- [ ] Switch the iPad to **Dark Mode** (Control Center / Settings). The **paper
  inverts** tastefully (dark paper, muted grid/lines) **but your ink keeps the
  colors you chose** (a red stroke stays red, not auto-darkened).
- [ ] Switch back to Light — paper returns to white.

## M. Accessibility (X-07)

- [ ] **VoiceOver** — Turn it on; the toolbar controls (each pen, eraser, undo/redo,
  pencil-only) announce meaningful labels.
- [ ] **Dynamic Type** — Increase text size (Settings → Display → Text Size); UI
  chrome like the page indicator scales.
- [ ] **Reduce Motion** — Turn it on; page scroll/jump animations become
  non-animated (instant).

## N. Performance (X-02, P2-13)

- [ ] **Cold launch** — Fully quit, relaunch → library is usable in **under ~2 s**.
- [ ] **Big notebook** — If you create/let a notebook grow to many pages, opening it
  should show the first page **fast** (lazy load — it doesn't read every page).

---

## Known rough edges to scrutinize (current tech-debt, not blockers)

These were flagged during review — worth poking at and telling me what you think:

1. **Pencil "switch to previous tool" desync** — If you select the eraser via the
   **toolbar** (not the Pencil gesture), then double-tap/squeeze for "switch to
   previous," it may return to a stale pen. Gesture-driven switching is consistent.
2. **Shape-snap is now a true hold-before-lifting** gesture (pause the Pencil for
   ~0.5 s *while still down*; a light haptic confirms). Tell me if the dwell time
   feels too long/short, or if a recognized shape comes out wrong.
3. **Custom paper (imported image/PDF template)** — if you imported a custom paper
   in Phase 1, confirm it renders behind ink; it's re-decoded per page (may be a
   touch slower on custom-paper notebooks).
4. **Highlighter over highlighter** — confirm translucency stacks the way you'd
   expect and doesn't look muddy.

## If something's wrong
Note the page/feature, what you did, and what happened (a screenshot helps). The
UI critical-path is automated, but real-Pencil feel (latency, pressure, snap
timing, palm rejection) only shows up in your hands — that's the most valuable
feedback.
