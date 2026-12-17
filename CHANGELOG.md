# Changelog

All notable changes to this project are recorded here, newest first. Loosely
follows [Keep a Changelog](https://keepachangelog.com/); grouped by roadmap
phase (see `ROADMAP.md`) rather than by release, since this project doesn't
have releases yet.

## [Unreleased] — Lines onto a face's edges

Adam: "draw a box. then i want a groove in the box from top to bottom. if I
sketch on the top face of a the box, I cant align using a constraint to say
this line should be exactly where the edge of the box is."

### Added
- **Collinear**: two lines selected offer it in the Smart menu. The first line
  tapped goes onto the second's line; if the first is held in place (a face's
  edge, brought into every face sketch), the second comes to it instead. A
  rectangle's side brings the whole rectangle across, so it slides rather
  than stretches. A shape already tied elsewhere (its other end on the other
  edge) stays put, and the solve stretches it between the two.
- **Coincident takes a point and a line or circle**: puts the point on it,
  such as a circle's centre on an edge. It used to take only two points.

### Fixed
- **A sketch solve that only "Converged" is checked.** planegcs's least-squares
  best can leave a constraint unmet by moving "fixed" points. Two held
  edges made collinear moved the box's edges, about one run in four
  depending on the order of the ids. The constraints it leaves unmet now count as
  conflicting, and the edit is refused.

### Tests
- Kernel `SketchCollinearTests` (8). The conflict test failed 2 of 12
  orderings on the old solver.
- App `SketchOnModelTests`: the groove, with both ends of a rectangle on the top
  face's edges and then cut through; the volume shows nothing is left at
  either end. A circle's centre onto an edge.

## [Unreleased] — Pencil (HANDOFF 6.7)

### Added
- **Hold the Pencil still to open the Smart menu at the tip** (0.5 s, within
  6 pt): what's under it is selected -- a hold never takes something back
  out -- and the menu opens just above the tip; a plain tap puts it back at
  its edge. A stroke or box the touch had begun is dropped. The stand-in
  for Pencil Pro's squeeze on Apple Pencil 2 (Adam's iPad).
- **Pencil double-tap swaps to the last pen** in a sketch (Line ⇄ Trim),
  when the system's Pencil setting is "Switch between current tool and last
  used".
- Not yet tried on the iPad: the hold's timing and allowance, and whether
  "Pencil draws, fingers navigate" feels right, want a session with Adam.

## [Unreleased] — Features (HANDOFF 6.6)

### Added
- **Holes in sketch shapes**: a loop drawn inside another is a hole in it.
  A tap between a rectangle and a circle inside it picks the plate --
  outlined with its hole -- and it extrudes (or revolves, or cuts) with the
  hole through it; a tap inside the circle still means the circle. Only the
  loops directly inside count (an island in the hole is the hole's).
- **A refused sketch edit says what it fights**: "That conflicts with
  Distance 50.0, so it wasn't applied." -- those constraints' glyphs show red
  and their rows in Constraints carry a warning until an edit goes through.
  The Constraints page says how much is still free ("4 free to move") or
  "Fully defined", and so does the sketch's hint.
- **Export 3MF and OBJ** (Export menu): one named object per visible body,
  millimetres, vertices welded so the solid is watertight -- 3MF is what
  slicers prefer. Written by the app (OCCT has no 3MF writer): a stored zip
  of the package's three parts.
- **Hole** (Smart menu, with a flat face selected): a screw hole right
  where the face was tapped -- M2.5 to M6 clearance sizes or typed ones,
  plain, counterbored (socket heads) or countersunk (90°, flat heads),
  through or to a depth. A tap on the face moves it; it's one step.
  Threads aren't in yet (they need helix sweeps).
- **Slot** (sketch strip): drag from one end's centre to the other's for a
  slot with round ends, its width in the panel -- one shape (two sides, two
  half-circle ends) that stays a slot when resized.
- **Split** (Smart menu, with a body selected): a body in two along a plane
  -- to print it in halves. Across X, Y or Z through its middle, slid by an
  offset, or along a flat face tapped while it's open; the plane shows on
  the model. ✓ makes "Body 1" and "Body 1 (other half)", both selected. A
  plane that doesn't cross the body is turned down, and the tool stays open.
- **Body properties in Measure**: with one body touched, its volume,
  surface area and mass in a chosen material (PLA, PETG, ABS, aluminium,
  steel); with two, the gap between them, or how much they overlap.

## [Unreleased] — More canvas (HANDOFF 6.5)

### Changed
- A sketch's panel only shows when it has something to set; what the sketch
  is waiting for ("Close a shape to extrude it.") is a small line under
  "Sketch" in the top bar -- it was a whole card over the canvas.
- Box, Move, Rotate and their History steps: X, Y and Z in one row of three
  small fields (a box's panel was ~230 pt tall).
- The floating panel (iPad) is as wide as what it holds, 220-300 pt (it was
  always 300). Two-option toggles in the iPhone row are as wide as their
  words (a fixed 210).
- One view-controls capsule: filter, section, Home, Views -- Perspective /
  Orthographic is the last item in Views.
- The text editor fits the iPhone row: the ±15° turns sit inside the angle's
  box, the font is "Aa ▾".
- Pattern is one row: `[Linear ▾] [X ▾] [× 3] [Spacing]`, "Pick axis…" in
  the axis drop-down. Combine, Mirror (`[YZ ▾] [Join both ▾]`) and the
  History step's boolean, mirror and fillet/chamfer choices are drop-downs.
- Sidebar: 240 wide on a phone (was 280, a third of the screen), tighter,
  "+" in the section headers for New Folder and Save Current View, the
  History filter an icon, shorter empty text.
- The Smart menu is icons only at compact width (hold one for its name).
- The project name gives up 40 pt on a phone.

### Fixed
- In a sketch the tool strip ran up over the top bar's ≡ menu.
- A wide iPhone tool row ran under the view controls by its grip's width.

### Tests
- `PanelGalleryTests` (app tier) screenshots the panels to
  `TEST_RUNNER_APP_SCREENSHOTS` -- the harness can draw the real screen.

## [Unreleased] — The kernel bridge (HANDOFF 6.4)

### Changed
- **A pattern is one boolean**: every copy fused at once, unified and
  checked once (it was N-1 booleans, each with its own unify and check).
- **A failed boolean says why** ("a body crosses itself", "two of the faces
  couldn't be intersected", ...) from OCCT's own report; the near-touching
  hint is measured once, on the last retry, not on every rung of the ladder.
- **A failed fillet says why**: which edges couldn't be rounded and how
  (couldn't be started, couldn't be carried along, would twist), and corners
  that couldn't be closed -- before the existing radius hints.
- **The sketch solver names conflicting and redundant constraints** (each
  is tagged with its place in the sketch), reports what's left free, falls
  back DogLeg -> Levenberg-Marquardt -> BFGS before turning an edit down,
  and builds its system in id order: an under-constrained sketch solved
  differently on every launch (dictionary order).
- **STEP export writes each body as a named, coloured part, as AP242** (it
  was one anonymous shape, as AP214 whatever the header said), through an
  XCAF document. `Vendor/build-occt.sh` now merges the XCAF toolkits -- and
  the OBJ/PLY writers, TKFeat and TKHelix for later -- which were built but
  left out (`build-occt.sh xcframework` re-merges without rebuilding).
- Meshing: power-of-two deflection levels, three kept per body (every 20%
  of zoom re-meshed every body at a deflection of its own); a copy is meshed
  once (`k_edge_polylines` re-ran the mesher over `k_tessellate`'s mesh).
- Every bridge call catches every C++ exception, not only OCCT's.
- No BRepCheck after a prism of a valid face (a revolve keeps it: a profile
  crossing its axis isn't caught otherwise); sectioning runs on every core;
  a box OCCT can't make is an error on its step, not a crash.

### Not done
- A failed fillet's partial result (`BadShape`) isn't shown as a preview:
  a half-rounded body presented as the step's result would mislead; the
  failure keeps the last good shape, as every failure does.

## [Unreleased] — Tests that run in seconds; selection identity; sketch speed

### Tests
- Adam: the UI tests "take a really long time, they seem very fragile, and
  you're constantly fixing them." A third tier, **app tests** (`AppTests/`,
  target `CadAppTests`): the real `ContentView` around a fresh `AppModel`,
  in-process, drawing with the real renderer -- taps read the real pick
  buffer and go through the same `MetalView.Coordinator` code a finger's do
  (edge reach, double-tap spread, the raw-stream-or-recognizer routing), with
  places on the model found by projecting world points through the real
  camera. No XCUITest, no `sleep`s, no hunting for buttons: 83 tests in about
  80 seconds, where the 85 UI tests took 32-38 minutes. See `TESTING.md`.
- The UI suite is down to 19 tests of what only the real screen can show
  (layout, real gestures and recognizers, labels and arrows over the canvas,
  the numpad, the text field, search, hotkeys, the project list, units).
  The other 66 became app tests; none was dropped without its check moving.
- `scripts/test.sh` runs a tier (`kernel`, `app`, `ui`) or an area
  (`selection`, `sketch`, `tools`).
- The full UI run on `dee741c` (its first since the sweep): 3 of 85 failed.
  One was a real bug (below); one assumed which of two things the solver
  would move (it isn't deterministic -- HANDOFF 6.4.4), now measured
  instead; one tapped a face a third time after a double-tap, which since
  taps toggle took it back out.

### Fixed
- Mirror (or a circular Pattern) then a tap on a flat face crashed:
  `referenceNode(of:)` called itself (from the sweep's own fix).
- After Line Up or Centre with a text, a tap on the letters selected "1
  point" -- the text's middle point, made by Line Up, sits in the middle of
  the letters. On the letters, the text wins now.
- **Fillet's preview no longer traps the edge** (HANDOFF 6.1.1): with the
  preview drawn, the first edge picked is rounded away, and tapping the
  highlighted edge named a new one -- "2 edges", both the same, no way to
  deselect. While Fillet is open its edges are named on the step's input.
- **A curved edge is one edge at any zoom** (6.1.2): edges are named by
  their exact middle on the curve (`k_edge_midpoint`, by arc length), not the
  mesh's -- a big hole's edge, selected then zoomed, was added twice.
- **Curved faces and edges are re-found after an edit or undo** (6.1.4), as
  flat faces were: they kept stale points, and a re-tap duplicated them.
- **Box select tests every point** (6.1.3): a big face partly outside the
  box (24 of its vertices sampled) or an arc whose last point poked out
  counted as inside.
- A Mirror plane picked on the preview's reflected half no longer follows a
  face of the input it isn't (6.1.5); it stays where it was tapped.
- A fillet or chamfer whose edge isn't where it was says so (6.1.6): it
  still rounds the nearest edge (right when an edit only moved it -- a
  taller box), with a warning on the step.

### Faster (HANDOFF 6.2)
- A stroke redraws only itself: the sketch is drawn in three layers --
  committed lines, letters, and the stroke being drawn -- and a sample
  rebuilds only the last (about 0.75 ms a sample at 54 entities, and ~0.9 MB
  of text re-uploaded, before). Published values change only when they
  change.
- The canvas draws when something changes, not 60 times a second.
- Ids sort by their bytes (the same order as before), not by making strings.
- Auto-centre's candidates are found once per sketch change, not per sample.
- The region arrow sizes itself from the outline's convex hull, not every
  point of a text.
- A reopened sketch rebuilds only the solids whose own profile changed; text
  faces are cached; bounding boxes are off the main thread.
- A slow pinch lays the sketch out again once it adds up (each step was
  compared with the last, never 10% at once).
- **The kernel indexes a shape's topology once** (HANDOFF 6.4.1): every
  query re-ran `TopExp::MapShapes` and the ancestor maps. Nearest-edge skips
  edges whose bounding box can't beat the best so far and measures the rest
  with a point-curve extremum (was one `BRepExtrema_DistShapeShape` per edge:
  2.4 ms on a 376-face body); convexity comes from the two faces' local
  geometry (`ChFi3d::DefineConnectType`; a solid-classifier probe per edge
  took 578 ms), the probe kept for edges that can't decide it; tangent
  chains look edges up by index instead of scanning them all.
- An angle chamfer measures from the same face every rebuild (the lowest
  index of the edge's faces; the ancestor list's first isn't canonical).

### Sketch
- **Dragging a point solves as it goes** (6.3): a rectangle's corner keeps
  its sides square and joined mid-drag, instead of coming apart until the
  finger lifts (planegcs's lower-priority drag constraints).

## [Unreleased] — Sweep: faces, a crash, compact panels, picking, bridge

### Fixed
- A Mirror about its own body's face (or a Pattern about its own edge)
  crashed the app -- on every evaluation, so on reopening too: the picked
  face named the tool's own live step, which then depended on itself, and
  the evaluator's hashing recursed without end. Picks now name the step's
  input, and a step that depends on itself is an error on that step.
- Faces are named by a point *on* them (`k_point_in_face`), not their centre
  of mass -- which, for a plate round a pocket or a short boss, sat where
  another face was nearer: the pocket's floor was highlighted, pushed,
  sketched on. Curved faces are found by distance to the face, not to its
  centre (a pipe's inner and outer walls share one, and couldn't both be
  selected). Face picks compare normals too, and two that come to name one
  face after an edit merge.
- A cylinder's seam is no longer drawn or pickable (a fillet on it failed).
- Picking never comes up empty mid-frame: the pick buffer was flagged not
  ready while each frame was on the GPU, and the view redraws continuously,
  so a tap could miss and the hover highlight flickered. A small pool of
  buffers now always has a finished one to read.
- Text no longer vanishes while a point or the selection is dragged.
- A box of size 0 no longer stops the app (it was a fatalError).

### Changed
- Extrude, Fillet and an extrusion being edited fit in one row: drop-downs
  for what it makes (Extrude / New Body / Join / Cut / Revolve, and Cut
  Through) and which way, Fillet ▾ / Chamfer ▾, and the size -- they were
  three to eight rows. Picking Cut on a face points it into the face. Number
  fields in the panels carry their label inside; the iPhone panel's title
  and ✕ ✓ share a row; the sketch panel no longer repeats the selection and
  Delete the Smart menu shows.
- STL exports are binary (about a fifth the size), meshed from a copy.
- Booleans leave their inputs alone (`SetNonDestructive`): they could change
  tolerances on cached shapes the main thread was reading.
- A Pencil stroke lays the sketch out once per frame, for its newest
  sample, not for every one of up to four; set lengths and radii are found
  once per layout rather than per line.

## [Unreleased] — Picking what you meant, movable panels

### Fixed
- Model edges: several can be picked at once and each highlights as
  itself. An edge was named in the selection by its polyline's middle
  *vertex* -- for a straight edge drawn as its two ends, an end corner,
  shared with two other edges (a box's 12 edges had 7 names). A second edge
  ending at the same corner took the first out, the highlight lit whichever
  edge OCCT found first at that corner, and a fillet started from those
  points. It's the point halfway along now (`EdgePolylines.Polyline.midpoint`).
  (Adam: "say I wanted to pick all top 4 edges -- I cannot.")
- A tap just off the model beside an edge -- a box's back edges are its
  outline -- picks the edge, as one just inside does; it was a tap on empty
  space, which cleared everything picked so far.
- Two quick taps on two different things are two taps: a double-tap needs
  both within 16 pt. (UIKit took two quick taps on neighbouring edges as one
  double-tap, which framed the body -- or, with the Pencil, selected it.)
- A tap on a sketch's side picks that side: a faint size label (a size
  nobody set) no longer catches taps -- on a small rectangle one covered the
  end of the next side, which picked the labelled side instead. A tap a
  little way along a side from its corner picks the side; only one right on
  the corner (6 pt) picks the corner (it's still grabbed from 12 pt to drag).
  Lines and curves pick from 14 pt, not 10.
- Sketch picking is measured on screen (`SketchScreenMetric`): a sketch on
  a plane seen at an angle -- the Home view -- picks the side under the
  finger. It used to measure in the plane's millimetres with one scale taken
  across the middle of the view, so a foreshortened side could measure
  further than the one beside it (Adam: "a rectangle on a plane, the top
  edge along x -- it selects a different edge; same with the bottom").
  Points, dimensions, text boxes and dragging the selection measure the same
  way. Constraint glyphs are spaced on screen too: in millimetres they were
  squashed onto their lines, where a tap for the line picked the glyph; and
  they're laid out again when an animated camera move (Home, a view) lands.
- Every side of a text's box picks: on its dashes, or just outside; inside,
  near a side (a quarter of the box's height at most). The letters' middle
  is the text. (Before, the text's padded tap area covered all but the top.)
- The Pencil's hover in a sketch lights what a tap would pick -- the side,
  text or shape -- in orange; it used to light the model under the sketch.
  On the model it lights an edge within reach before the face it borders,
  as a tap picks it; the Pencil picks an edge from 8 pt (was 4), a finger
  from 11 (was 8).

### Added
- The tool panel and the Smart menu can be dragged by their grip (the
  dots) and stay where they're put, on screen; a double-tap on the grip
  puts one back.

## [Unreleased] — Taps add to the selection

### Changed
- A tap on the model adds what it's on to the selection -- faces, edges,
  bodies, planes -- and a tap on something selected takes it out; a tap on
  empty space clears. So several edges can be picked and filleted in one
  step (Fillet, Shell and the rest already took several). U13's
  tap-replaces rule, and the Select Multiple button that switched it off,
  are gone: replacing was for a face that started Push/Pull by itself,
  which it no longer does, and the sketch's taps always added. A
  double-tap's two taps don't cancel out: it still selects what it looks at.

## [Unreleased] — Text boxes, auto-centre, every edge selects

### Added
- Text has a box: four dashed construction lines tight round its letters,
  held rigid to the text. Tap just outside the letters (or right on the
  dashes) to pick a side; it dimensions, lines up and centres like any
  line -- "the left letter 3 mm from the left side of the box" is a
  distance between two lines. The box follows new words, font, size and
  turns, and keeps what's tied to it; longer words grow away from a tied
  side. Line Up / Centre take text by its box's middle. The box's own
  constraints aren't drawn or listed, and its sides can't be deleted,
  trimmed or made solid on their own. Older text gets a box when its sketch
  is opened.
- Rectangles auto-centre: dragged corner to corner, a rectangle whose
  middle comes near a circle's or arc's centre, a placed point, or the
  middle of another straight-sided shape (a face's outline) jumps to centre
  on it -- the ring and ⌖ show it -- and is held centred when you lift.

### Fixed
- Every edge of a rectangle can be selected: a tap on a side's size label
  (which sits where a finger lands) now adds that side to the selection
  like a tap on the side, instead of replacing the selection.

## [Unreleased] — Cylinders by diameter

### Changed
- Cylinders are sized by their diameter, not their radius: the Cylinder
  tool's field, its side arrow (whose readout is the diameter; the arrow
  still tracks the finger, the value moving twice as far), the History
  step's field and its label (`Cylinder ⌀10.0 h=20.0`). Saved files are
  unchanged -- the kernel still stores a radius. New cylinders start at
  ⌀10, the same size as before.

## [Unreleased] — Projects

### Added
- Projects: a project list (the project name in the top bar, or Menu ›
  Projects…) with a picture of each, New, Open, and Rename / Duplicate /
  Share / Delete on each card. Each project is its own file and the open one
  autosaves into it; opening one starts its own undo history.
- The app's folder in the Files app (On My iPhone › CadApp):
  `Projects/<name>.icad` and `Exports/`. A project file copied in through
  Files is listed; renaming one there renames it here. `ProjectStore`.
- Export writes to Exports/<project name>.step / .stl (the newest replaces
  that project's last one of its kind) and says where; Share is a tap away.
- Thumbnails: the 3D view's next frame copied out (`Renderer.captureRequest`,
  `CameraControl.capture`; the view is no longer `framebufferOnly`).

### Changed
- The single `Documents/Autosave.icad` is moved in as the first project,
  "My Project", on first launch. UI tests (`-freshDocument`) use an empty
  temporary store.

## [Unreleased] — Phase U13, round 6: lining things up

### Added
- Line Up Vertically / Line Up Horizontally (sketch, Smart menu): the
  first thing tapped has its middle put straight above/below, or level
  with, the last thing's -- keeping the gap between them (text 15 mm above
  a hole, lined up with it). `SketchConstraint.alignedVertically` /
  `.alignedHorizontally`, bridge `k_sketch_add_constraint_points_vertical`
  / `_horizontal` (PlaneGCS point-point horizontal/vertical).
- `SketchAlignment`: any two things -- shapes, lines, circles, text,
  points -- lined up middle to middle. A shape's middle is a point of its
  own, made once and found again, so it can be lined up with afterwards; a
  placed point can be lined up, then used to line something else up.

### Changed
- Centre takes any two things, the first centred on the last (it was a
  shape on a circle or point only).
- What's tapped first is what moves: it's put in place before the solve,
  so a free circle no longer moves under the text instead. Something held
  in place (a projected edge) stays, and the other comes to it.

## [Unreleased] — Phase U13, round 5: a hole through

### Added
- Cut Through (extrude panel, face sketches): the selected shape cut right
  through the body under it.
- Extruding a shape that's already extruded (in the same sketch) changes
  that extrusion -- distance, direction, join/cut -- instead of adding a
  second; the panel shows its settings and the button reads Update.

### Fixed
- A sketch on a body's face, extruded and finished, couldn't be reopened
  from the Outliner: an unchanged evaluation took the joined body from the
  cache and left the steps under it (the face's body) out of the result.
  A cache hit now brings its inputs along, cache hits too.
- `ExtrudeDirection.through`: depth found at evaluation from the face's
  body, so it stays through as the body changes; a Through choice under
  More and in a selected extrusion's panel.

### Performance
- Evaluations no longer queue up behind a drag: one at a time, only the
  newest waiting, each result shown; meshes kept unless their shapes moved on.
- No `BRepCheck_Analyzer` after a rigid transform; booleans run in parallel
  (~200 -> ~148 ms for text joined to a cylinder on the Mac).

## [Unreleased] — Phase U13, round 4: centring

### Added
- Centre (sketch, Smart menu): a shape, line, circle or text held centred
  on a circle's centre or a point -- `SketchConstraint.symmetric`,
  `SketchCentring`, bridge `k_sketch_add_constraint_symmetric`.
- Centre marks on circles and arcs; Rectangle's Corner / Centre form.

### Fixed
- A point inside nested shapes resolved to whichever region came first;
  the smallest now (`SketchProfileBuilder.region(containing:in:)`).

## [Unreleased] — Phase U13, round 3: from the iPhone

### Added
- Global length unit (Settings: mm / inches, `LengthUnit`) for fields,
  labels, readouts, History, grid and snapping; documents stay in mm.
- Long-press help on every tool button (`ToolHelp`, `ToolHelpView`).
- Text hangs off a sketch point (`Placement.atPoint`), so text and a line
  take a Distance; a point and a line too. Turn buttons for text.
- A sketch on a face brings the face's body's edges in as references.
- Mesh normals (`Mesh.normals`, `KMeshOut.normals`) and smooth shading.

### Changed
- The numpad: digits, point, minus, delete, Set -- no calculator or units.
- Letters are exact lines and Béziers (`k_make_faces_from_curves`, replacing
  `k_make_faces_from_polygons`).
- Meshing limits facet angle too (0.08 rad) for display, edges and STL.
- On the notch-free side of a landscape iPhone the chrome reaches the edge.

### Fixed
- A text-only sketch never closed after extruding, hiding the extrusion's
  editor; text extrusions were slow.
- Moving extruded text in an open sketch didn't move its extrusion.
- Cylinders looked faceted.

## [Unreleased] — Phase U13, round 2: from the iPhone

### Added
- **Sketch text, as geometry** (`SketchText`, `Sketch.texts`): the Text tool
  places a block where you tap, or along a selected circle or arc (outside
  or inside, following the circle). Edit words, font (device fonts),
  height, angle / position; drag to move; Extrude / Join / Cut take the
  whole block. `TextOutline` (CoreText outlines, faces with holes),
  `SketchRegionRef.text`, bridge `k_make_faces_from_polygons`.
- The open sketch's own undo history (`ValueHistory`): Undo in a sketch
  steps back through its edits, never past where it opened.

### Changed
- Two-finger twist orbits the other way (with the fingers).
- Opening a tool or a sketch on iPhone closes the sidebar.
- A tap within 8 pt of an edge (4 for the Pencil) picks the edge.
- On iPhone, Extrude's More opens in a popover.
- Muted text uses `.muted` (primary at 65%) instead of `.secondary`.

### Fixed
- Grey hints and field labels on the frosted chrome were invisible.
- Push/Pull on a curved face (and U11's Offset Face) did nothing: the arrow
  was anchored at the face's centroid, on a cylinder's axis.
- Debounced autosave crashed at launch (main-actor closure on a background
  queue).

## [Unreleased] — Phase U13: Simplify, and make it fast

From "it feels so complex to use": 19 simplifications across the panels,
the 3D view and the grids, and six performance fixes found on the way. See
ROADMAP.md Phase U13 (including UI design doc deviations 3-6).

### Changed
- Every tool panel (and the extrusion editor and History step settings)
  finishes with ✓ or backs out with ✕ (`confirmPanel` / `cancelPanel`,
  `panelStartDoc`); Return and Esc do the same. Mirror, Pattern and Shell
  preview live.
- Selecting no longer starts a tool (Move, Push/Pull aren't defaults). A tap
  replaces the selection; Select Multiple (view options) adds. A finger
  double-tap only looks. A two-finger twist always orbits.
- Tools merged: Push/Pull (flat or curved face; was + Offset Face), Combine
  (was Union / Subtract / Intersect), Fillet (with Chamfer), Arc (with
  Centre Arc). `ToolID` cases `subtract`, `intersect`, `chamfer`,
  `offsetFace`, `arcCenter` removed, `union` renamed `combine`; search finds
  them by their old names (`ToolSpec.aliases`). Hotkey H freed, U is Combine.
- The rail is Sketch, Create and Measure (`RailGroup` is `sketch`, `create`);
  in a sketch, a flat strip of the sketch tools.
- Extrude's direction and result fold under More. Move's rotation folds
  under Rotate. Fillet's edges: none tapped means all. Standing hints removed.
- Input preset and panel style moved to a Settings sheet; the twist setting
  is gone. The first Pencil touch says it now draws; a sketch's top bar
  shows what draws.
- Grid: one procedural grid (ground, or the sketch plane), spacing following
  the zoom (`GlyphSnap.step`), fading with distance and angle; XZ/YZ only
  head-on; axis colours by world axis; step shown by the units. Move snaps
  to the same step.
- Sketch dimension labels are faint unless driving or selected.

### Fixed (performance)
- Model GPU buffers were rebuilt on every SwiftUI update; now on geometry
  change only (`meshRevision`).
- `ContentView` re-rendered every frame (it observed the per-frame overlay
  models); labels re-published every frame.
- Autosave encoded and wrote the document on the main thread on every
  evaluation; now debounced in the background, flushed on backgrounding.
- Every evaluation re-tessellated every body; now cached per `Shape`.
- Push/Pull's outline scanned the whole mesh per read; cached.

## [Unreleased] — Phase U12: Follow-ups from U8-U11

Built ahead of Phase D, so ROADMAP items 1 (Phase D findings) and 2 (Esc /
Cmd-K on a real keyboard) stay open.

### Added
- `GeometryRef` (face / edge / datum, re-found every evaluation) and
  `GeometryResolver`; `Operation.referenceNodeIDs` -- dependencies that
  aren't inputs.
- `Operation.replaceFace` and the Replace Face tool (R). Bridge:
  `k_replace_face_tools`, `k_edge_axis`, `k_face_axis`, `k_section_faces`.
- Mirror and circular Pattern take an optional `reference`: a picked face,
  edge, round face or plane they follow. Pattern axis picking (canvas or
  the Outliner's plane rows).
- `GlyphSnap`: every drag glyph snaps flush with geometry or to round
  numbers; a draggable, snapping Move pivot knob.
- Extend (sketch, W); `SketchTrim.extend`. Trim/Extend keep a line's length
  dimension when one end moved. `SketchGeometry.removingLoops` for open
  offsets.
- Live projection: `Sketch.projections` (`SketchProjectionLink`),
  `SketchProjection.curves(of:onto:)`, `.add`, `.refreshed`;
  `Document.node(_:dependsOnSketch:)` guards against cycles.
- Section caps and outlines (renderer line kinds 10/11), Section only
  (`SectionPlane.sectionOnly`).
- Nested folders holding sketches and planes (`folderParent`,
  `sketchFolder`, `planeFolder`); Outliner tree, New Folder, Move to Folder
  everywhere.
- `HotkeyMap` and the Keyboard Shortcuts editor (app menu); `-openHotkeyEditor`
  launch argument for UI tests.

### Changed
- Box select adds to the selection; picks faces with the bodies filter off.
- Back faces are culled under a section (real caps replace U11's
  back-faces-in-section-colour).
- `Document.replaceMove` carries measurements, face sketches and references
  along, from the Move tool and from History alike.
- Inside a shape, construction geometry needs a precise tap (polygon spokes).
- The all-edges fillet glyph sits on a real vertex.

### Tests
- Kernel 318 (39 new). UI: `U12UITests` (9).

## [Unreleased] — After U11: device install and next steps

- Installed the U11 build (Debug, `681f4b5`) on the iPhone 14 Pro via
  `devicectl`; it launches. Nothing tried on it yet.
- ROADMAP: a "where things stand" summary at the top; **Phase D**, one
  on-device checklist for everything U1-U11 left pending (iPhone and iPad +
  Pencil + keyboard); **Phase U12**, the open items from U8-U11 in order;
  the Shell backlog spike marked done with its limits; UI-test notes under
  the testing strategy. README gains a status section and the UI-test command.
- `Operation`'s doc comment no longer says shell is left out of the type.

## [Unreleased] — Phase U11: Modify tools and organisation

### Added
- `Operation.mirror`, `.pattern` (`PatternSpec`), `.shell` (`FacePoint`),
  `.offsetFace`; Mirror, Pattern, Shell, Offset Face tools with live
  session steps and glyphs. Sketch Mirror (`Sketch.mirrorEntities`).
- Bridge: `k_shell` (guarded: validity, material removed, stays inside,
  tolerance), `k_thicken_face`, `k_face_normal_at`.
- Outliner folders (`Folder`, Group tool) and saved views (`SavedView`).
- Section view: shader clip plane, section-coloured inside, X/Y/Z, flip,
  offset arrow (`SectionPlane`).

### Found
- Shell spike: closed shells return the cavity; filleted bodies can't be
  hollowed (refused). Shell, then fillet, works.

### Tests
- Kernel 279 (21 new: `ModifyToolsTests`, `ShellSpikeTests`). UI:
  `ModifyUITests` (6).

## [Unreleased] — Phase U10: Reach every tool

### Added
- Command search (top bar, X, Cmd-K) over `ToolRegistry`; `CommandSearch`.
- Hotkeys per tool (`ToolHotkeys`), Delete, Esc; the numpad takes typed keys.
- Selection filters (faces / edges / bodies), nearby-edge picking.
- ⚠ Box select: Pencil drag, or finger hold-then-drag. `.boxSelect` intent,
  `.longPressDrag` gesture, `BoxSelect`.

### Tests
- Kernel 258 (6 new, `ToolReachTests`). UI: `ReachUITests` (5).
- Esc and Cmd-K couldn't be verified: the simulator's synthesized keys
  didn't reach the app.

## [Unreleased] — Phase U9: More sketch tools

### Added
- Arc (three-point, centre), Polygon, Point and Trim pens; Offset,
  Project and Construction tools. `SketchGeometry`, `SketchTrim`,
  `SketchProjection`, `SketchConstructionHelpers.polygon` / `add(_:to:)`.
- `Sketch.construction` (dashed, not regions), `Sketch.suppressed`,
  `SketchConstraint.fixed` / `.pointOnEntity` (new bridge calls).
- Constraints page in the sidebar while sketching.
- ⚠ Typing a length on a hardware keyboard mid-stroke (`KeyCommands`).

### Changed
- Deleting entities keeps placed points; arc hit-testing follows the span.
- Equal-length chains draw one glyph per entity; glyphs sit outside shapes.
- Long rail flyouts use two columns.

### Tests
- Kernel 252 (35 new). UI: `SketchToolsUITests` (7).

## [Unreleased] — Phase U8: Handles for every number, rotate and copy

### Added
- Fillet/chamfer radius glyph; one fillet step per session, updated by
  drags, typing and more edges. Also on a fillet step open in History.
- Box/Cylinder tools preview the body (outside the undo history) with size
  arrows; Add keeps it, Cancel drops it. Box/cylinder steps in History get
  the arrows too. Plane tool: preview outline and offset arrow.
- Rotate: rings with knobs on the Move gizmo, 15° steps, a pickable pivot,
  typed Rotate X/Y/Z. `Matrix4` rotation/product/inverse/Euler helpers,
  `Document.setMove`, rotation-aware measurements.
- Copy mode in the Move panel (`Document.duplicateBody`).
- Move arrows snap to other bodies' vertices/midpoints (dotted guide) and
  10 mm grid steps; slow drags hold snapping off (⚠ prototype). `MoveSnap`.

### Changed
- Drag glyphs are a list keyed by `DragHandleKind` (several at once).
- History names Moves "Move" / "Move and turn" (was "Transform").

### Tests
- Kernel 217 (19 new: `MoveTests`, `MoveSnapTests`). UI: `HandlesUITests` (8).

## [Unreleased] — Phase U7: History sidebar

### Added
- Tap a History step to reopen its settings in the tool panel (sizes,
  angle, radius/distance with fillet<->chamfer, boolean op, move offset,
  push/pull distance); edits replace the step and later steps rebuild.
- ⚠ Prototype relevance filter: "Only the selection's steps", others folded
  into "Other steps (n)"; `Document.steps(relevantTo:)`.

### Fixed
- Crash (since U2): bounding boxes read triangulation that a background
  tessellation was writing. Tessellation now meshes a deep copy
  (`k_copy_shape`), bounds use exact geometry, and bounds are cached per
  evaluation.
- `-freshSettings` also resets the History filter.

### Tests
- Kernel 198 (2 new). UI 23 (`HistoryUITests`: edit an earlier step under
  a later one; relevance filter).

## [Unreleased] — Phase U5: Drag-glyph extrude, push/pull

### Added
- `Operation.pushPull` (kernel, 7 tests) and the Push/Pull tool: select a
  flat face, drag its arrow or type a distance; out adds, in cuts.
- Drag a selected sketch region's arrow to extrude it: on a face, out joins
  and in cuts; on a plane, a new body. `ExtrudeResult.auto` is the default.
- One generic drag glyph (`DragHandleView`) for push/pull, region extrude and
  extrusion editing; one undo step per drag, re-applied from a snapshot.

### Changed
- Glyphs are placed beyond the projected outline of the face they drive and
  clear of the chrome (was a fixed 50pt standoff).

### Fixed
- Tapping a glyph's readout also tapped through to the canvas.

### Tests
- Kernel 196. UI 21 (`PushPullUITests`: typed push then pull, dragging the
  arrow, region drag out joins / in cuts).

## [Unreleased] — Phase U4: Sketching flow

### Added
- Double-tap a flat face, construction plane or the ground grid: the camera
  looks straight at it and a sketch opens there.
- Line is armed when a new sketch opens.
- Two-line dimensions: distance when parallel, angle otherwise, with labels.
- `SketchConstraint.pointLineDistance`; solver bridge: point-line distance,
  line-circle / circle-circle / circle-arc tangency; Tangent tool.
- Constraint glyphs (committed, and faint while a line is drawn);
  `CadKernel.ConstraintGlyphs`. Tap to select, Delete to remove.
- `SolvedSketch(unsolved:)` for previews; `ViewMath.azimuth(puttingOnScreenRight:)`.

### Fixed
- Tapping a line in Select selected its dimension alone instead of toggling
  the line, so lines couldn't be multi-selected by tapping.

### Tests
- Kernel 189. UI 18 (`SketchFlowUITests`: double-tap to sketch with Line
  armed, glyph select/delete, two-line angle via the numpad).

## [Unreleased] — Phase U3: Smart menu, numpad

### Added
- Smart menu (bottom centre; top centre with the iPhone sheet): top tools for the selection
  from `ToolRegistry`, More, the selection's name; model and sketch.
- Default tools start on their own (one body -> Move) and end when the
  selection no longer fits them.
- Numpad with calculator for every number (`NumericField`/`NumpadView`);
  `CadKernel.ExpressionEvaluator` (+ - x /, brackets, mm/cm/m/in/ft).

### Changed
- Sketch constraint buttons moved from the panel to the Smart menu; the
  selection bar along the bottom is gone (the Smart menu replaces it).
- `NumberField`, `DistancePopover` removed.

### Fixed
- A single tap arriving just after a double-tap undid it.
- Move's arrows swallowed taps meant for the face under them; a tap that
  doesn't drag now goes through to the canvas.

### Tests
- Kernel 182 (4 new). UI 15 (numpad, Smart menu and auto-start covered in
  `SelectionUITests`; Union from the Smart menu in `BodiesUITests`).

## [Unreleased] — Phase U2: Screen layout

### Changed
- The canvas fills the screen; chrome floats in small clusters: menu
  (top-left), undo/redo/export/sidebar (top-right), a 48pt rail with four
  flyouts (left), view controls (bottom-right). Canvas share 93.9% on the
  iPhone 17 Pro simulator, 97.9% on the iPad Pro 11" (was ~57% with the 112pt rail + 250pt inspector).
- The Tool/Features/Extrusions/Info inspector is gone: tool parameters are
  in a tool panel (floating card on iPad, bottom sheet on iPhone, selectable
  in the menu), bodies/sketches/planes in the Outliner, steps in History.
- Camera is Z-up (it orbited around Y); first body / loaded document framed.
- Sketch Finish/Cancel on the top bar; Cancel asks before discarding.

### Added
- View controls: Home, Top/Front/Right/Iso, Perspective/Orthographic, animated.
- Construction planes (Create > Plane), drawn, selectable, sketchable.
- Outliner: show/hide, rename, zoom to, delete; History list.
- `CadKernel.ViewMath`, `Document` construction planes (`Planes.swift`),
  bridge-free; 8 kernel tests. Status toast for messages with nowhere else to go.
- `-freshSettings` launch argument (UI tests).

### Fixed
- Chrome buttons only took taps on the icon's drawn pixels (hollow icons
  missed); the whole cell is the target now.
- Sketch hit/snap/tap radii were floored in millimetres, so small features
  became unselectable zoomed out; now screen-sized.

### Tests
- Kernel 178. UI 15: `LayoutUITests` (canvas share, flyouts/sidebar/view
  controls, construction plane, fillet edge mode) replaces `PanelTests`;
  every other UI test moved to the new layout (`Helpers.swift`).

## [Unreleased] — Phase U1: Selection, tool registry, input presets

### Added
- `CadKernel.Selection`: one multi-item selection (bodies, faces, edges,
  planes, sketch regions/lines/circles/points/dimensions) with the doc's
  rules -- tap toggles, empty tap clears, double-tap selects upward.
- `CadKernel.ToolRegistry`: every tool as data (accepted selection patterns,
  priority, default, modal, rail group); usage-ranked suggestions.
- `CadKernel.InteractionMachine`: idle / selecting / tool-active /
  sketch(pen) / handle-drag.
- `CadKernel.IntentMapper` with Touch + Pen and Finger-only presets
  (Automatic until a Pencil is seen) and a twist-orbits setting (Info page).
- Selection highlight on the model (faces, edges, whole bodies) via a
  selection buffer in the shaders.
- Sketch constraint tools on a selection: Horizontal, Vertical, Parallel,
  Perpendicular, Equal, Coincident, Concentric.
- Double-tap on the canvas.

### Changed
- Sketch dimensions follow the selection (pulled forward from U4): one line,
  one circle, two points, or a tapped dimension label; Remove dimension.
  The Dimension rail button and mode are gone. Tapping a point selects it
  (dragging still moves it); taps toggle; several lines/shapes can be
  selected, deleted and dragged together.
- Move acts on the selected body; Measure measures two selected faces/edges
  (or bodies, between centres); Fillet/Chamfer take the selected edges.
- Combine panel replaced by Union/Subtract/Intersect acting on the selected
  bodies (first selected is the target).

### Fixed
- `DimensionLabelTests` was vacuous: its query matched the rail's "Revolve".

### Tests
- Kernel 170 (27 new). UI 13 (3 new in `SelectionUITests`).

## [Unreleased] — Phase U6: Bodies instead of staging

Done before U1 -- see ROADMAP.md. The document is now N first-class bodies;
there is no tip and nothing is "staged".

### Changed
- **Document format 2** (`CadKernel/Bodies.swift`): every live body is a root;
  `bodyInfo` (name, hidden), `stepOrder`, `sketchOrder` side tables. Version-1
  autosaves migrate on load: tip first, then staged bodies (by node ID, the
  order the sidebar showed them), named "Body 1...n".
- Kernel editing operations replace AppModel's hand-maintained lists:
  `addBody`, `appendStep`, `combine`, `replaceOperation`, `removeStep`,
  `deleteBody`, `collectGarbage`, plus `bodies`, `body(containing:)`,
  `mostRecentBody`, `historySteps`, `unusedSketches`.
- Any body can be filleted/chamfered (several tapped edges at once, new
  `EdgeFilter.nearPoints`), moved (including one that has absorbed another
  by a boolean -- Phase 6i's limitation), measured and edited by measurement,
  sketched on, and joined to/cut from.
- Combine: pick a target and a tool body (was: combine a staged body into
  the tip). Features tab lists bodies with their steps; any step can be
  removed (rewiring what built on it), a body hidden or deleted.
- Export writes every visible body as one compound (was: the tip only).
- Bridge: `k_extract_face`, `k_face_centroid`, `k_volume`, `k_bounding_box`,
  `k_make_compound` (the first two are for U1/U5).

### Tests
- Kernel 143 (18 new in `BodiesTests`). UI 10 (2 new in `BodiesUITests`:
  combine two boxes, remove the boolean to get the body back, hide).

## [Unreleased] — Phase 6l: Bug pass

Adam: "if I extrude a face I can't select an extruded face and then draw on
top of it", and "if I draw a small circle the UI radius overlaps the entire
thing". Plus a bug pass.

### Found
- **Sketching on an extruded face -- two causes, the first reproduced by UI
  test.** (1) New Body is the extrude default, so with a body already present
  every extrude is *staged*, and face picks only accepted the tip's faces:
  tapping the new body's top said "That face belongs to a staged body --
  combine it in first". (2) Every extrude selects itself and its 44pt arrow
  sat 30pt from the end face's centre, on top of the face, swallowing taps
  (a zero-length drag); it stayed up until "Done".
- **Small circle radius label:** centred on the circle's edge, with arrows and
  ticks in fixed millimetres (2.5 / 2.0), so a small circle was buried and a
  big part's arrows were invisible.
- **Strokes cancelled by the tap recognizer.** Writing the UI tests: a
  press-then-drag began a stroke, then got `touchesCancelled` with the canvas
  `UITapGestureRecognizer` in `.ended`. Seen under XCUITest's synthetic drag;
  not confirmed with a real finger, but the recognizer had no job while a
  draw tool is armed (the raw-touch path already reads short touches as taps).
- **Picks resolved against the wrong shape:** `bodyRanges` paired the mesh
  with `displayedBodyIDs` as of when tessellation *finished*, and picks read
  `evaluatedShapes`, which updates a frame or more before the mesh does. A
  tessellation failure also shifted every later body onto the wrong node.
- **Overlay lines blanked picks:** grid, axes, sketch strokes, dimensions and
  measurement lines wrote id 0 into the pick buffer, so a tap on any of them
  where they crossed in front of a face picked nothing and cleared the
  selection.
- **Undo with a sketch open** could remove the body the sketch sat on (the
  sketch then extruded into a `.missingNode` failure) or the feature being
  re-edited.
- **Tiny entities:** tap-vs-stroke was a fixed 1mm -- a couple of points when
  zoomed out -- so an unsteady tap with a draw tool armed committed a
  near-invisible line or circle.
- Checked, not a bug: B-Rep edges are 2pt in the pick buffer, so they don't
  crowd small faces (if anything they're hard to hit -- a U-phase concern).

### Changed
- Face picks resolve to whichever drawn body owns the face (tip or staged),
  against the exact shape that was tessellated (`BodyRange.shape`).
  `pickableEdgeIndexLimit`/`pickableFaceIndexLimit` are gone; the tip's edge
  range comes from `bodyRanges`.
- Join/Cut on a staged body's face combine with *that* body: the boolean takes
  its place in the staged list, the body and the new extrusion move to
  `consumedBodies` (the same split `nodesOffTheChain` reproduces on reload).
- Extrude arrow: any other canvas tap or starting a sketch deselects it; a tap
  on the arrow that doesn't drag goes through to the canvas under it (new
  `SketchPlaneUnprojector.tap`); standoff 30 -> 50pt; drag starts after 4pt.
- `CadKernel.DimensionLayout` (new, 7 tests): dimensions sized in screen
  points via the sketch-plane scale. Fits -> inline as before (a radius label
  now sits mid-radius); doesn't fit -> arrows outside pointing in, label beside
  a short line (away from the sketch's centroid) or past a small circle on a
  leader. Replaces `dimensionLabels`/`dimensionLines`/`appendPointDimensions`
  in `AppModel` with one `dimensionAnnotations`. The scale is now reported on
  camera gestures and when a sketch opens, and a >10% change re-lays out.
- Dimension labels don't take touches while a draw tool is armed.
- Canvas tap recognizer disabled while a draw tool is armed.
- Overlay lines draw through a pipeline with the pick attachment masked off.
- Undo/redo with a sketch open: closes it (with a message) if its body is gone;
  a re-edit whose feature is gone carries on as a plain profile.
- Tap-vs-stroke is ~8pt on screen (never under 1mm).
- `Mesh`/`EdgePolylines` are `Sendable` (value types; needed to hand body
  ranges across the tessellation task boundary under Swift 6).
- `-freshDocument` launch argument skips the autosave (used by UI tests).

### Verified / not
- `UITests/FaceSketchTests` (5) and `DimensionLabelTests` (1) on the iPhone 17
  Pro simulator (iOS 26.5), plus the existing `PanelTests` -- 8/8: sketch on a
  staged extrusion's top; arrow tap reaches the canvas; new top selectable
  with the arrow up; Join on a staged body joins that body; undo removing the
  sketched-on body closes the sketch; small-circle label clear of the circle.
  `swift test`: 125/125.
- Not covered by a test: the overlay pick-buffer fix (hard to aim a synthetic
  tap at a grid line), re-layout on pinch. Not yet confirmed on device.
- The undo test has to scroll the rail to reach Undo -- it's off screen on a
  phone, which U2's top bar fixes.

## [Unreleased] — Phase 6k: Segmented controls that work

Adam, after deploying 6h-6j: "I can drag the bubble but it always snaps back to
up. Same for the tabs across the top." (Extrude direction Up/Down/Both; the new
panel tabs. Earlier: Combine, edge mode.)

### Found
- Reproduced with an XCUITest on the iOS 26.5 simulator: tapping a tab segment
  left the page on Tool. Same with the swipe gesture gone, with the tab
  `onChange` handlers removed, and with plain `Text` segments instead of icons.
  A plain `Button` in the same panel (rail "Box") worked.
- **Root cause not established.** Every `Picker(.segmented)` in this app ignores
  selection; what in this view hierarchy makes them do so is unknown. My 6h
  explanation (the swipe-to-hide gesture) was wrong -- it was a real hazard but
  not the cause.

### Changed
- `SegmentedButtons`: a segmented control made of Buttons. All seven Pickers
  (panel tabs, extrude direction x2, Result x2, Combine, Edge mode) use it.
- `UITests/PanelTests.swift` + a `CadAppUITests` target in `project.yml`:
  tabs switch, and the Fillet edge-mode segment takes a tap. Both fail with the
  old Pickers, pass now (`xcodebuild test -scheme CadApp -destination ...`).

### Verified / not
- Via the UI tests above, on the simulator. Not yet confirmed on device. The
  extrude-arrow drag (the other "move the extrude thing" reading) is not covered
  by a test.

## [Unreleased] — Phase 6j: Measurements

Adam: "need a way to add measurements"; edit the distance between two objects
to place them exactly; a measurement within one object stays fixed; colour them
differently so you can tell which is which.

### Added
- Measure tool (rail): tap a flat face or an edge, then a second one. Draws a
  dimension line with arrowheads and a value pill. **Orange** = between two
  different bodies, tap the pill to type a distance and the second body moves to
  make it true. **Teal + lock** = both on the same body, fixed. White cross marks
  a first pick waiting for its partner. Measurements are listed (with delete) in
  the Tool page and saved in the document (`Document.measurements`, optional on
  load so old files open).
- Kernel (`Measurement.swift`, 6 new tests, 118 total): `MeasureRef` records a
  place on a body in its node's coordinates; `MeasurementResolver` follows the
  body forward through moves/fillets/booleans (`head`), so the measurement tracks
  the part. Merging two bodies (boolean) makes their measurement fixed. Faces
  measure perpendicular to the plane; face-to-edge uses that plane too; edge-to-edge
  is straight-line between midpoints.
- Moving a body edited in place now shifts references picked on that node
  (`rebaseMeasurements`) -- found by the self-test: without it an edit changed
  nothing.

- Sketch point-to-point dimension: Dimension tool in the Draw group -- tap two
  points of the sketch, get an editable distance label (existing planegcs
  `.distance` constraint); delete from the inspector. Two ends of one line
  select that line's own dimension instead.

### Verified / not
- Sketch dimension driven through the real `AppModel` (temporary self-test,
  removed): 2 lines, points 10 apart-> 20 mm dimension, edited to 25 re-solved
  (planegcs stretched both lines to get there), delete removed it.
- Real `AppModel` on the simulator (temporary self-test, removed): box top to a
  moved cylinder's bottom cap read 10, editing to 25 moved the cylinder and
  re-read 25, a same-body measurement read 20 and was fixed, undo restored.
  Screenshot shows the orange line and pill. Not exercised: tapping the pill and
  the on-screen picking (no touch injection here).
- Limits, not hidden: no vertex picking (edges measure from their midpoint); only
  flat faces; value is plane/midpoint distance, not true minimum distance between
  curved shapes (no OCCT `BRepExtrema` -- see ROADMAP open items); a body already
  merged as a boolean tool can't be moved independently, so its measurements
  become fixed; lines are drawn with depth test, so they can be hidden behind a
  body.

## [Unreleased] — Phase 6i: Move a body

Adam: "Can't move an object after it's been extruded."

### Added
- Move tool (rail, Modify). Tap a body to select it; three axis arrows (X red,
  Y green, Z blue) appear at its bounding box. Drag one to slide along that
  axis (0.1mm steps), or tap its readout to type an exact offset; the Tool page
  also has X/Y/Z fields and Reset. A drag is one undo step.
- Implemented on the existing `Operation.transform`: moving appends a
  translation node (tip) or wraps a staged body in one; moving again edits that
  node in place rather than stacking. `Matrix4.translation` / `.pureTranslation`
  (+ `Matrix4Tests`, 112 kernel tests pass).
- Picks now resolve to a body: the merged mesh records each drawn body's
  face/edge index range (`AppModel.bodyRanges`).

### Verified / not
- Real `AppModel` driven on the simulator (temporary self-test, removed): box
  moved +15 X (handles at the right bounding-box faces), re-move did not add a
  node, a drag then undo worked, a staged cylinder moved +30 Y with no
  evaluation errors and undo restored it.
- Not exercised: the on-screen arrow drag and popover (no touch injection here).
- Known limits: only translation, only the tip and staged bodies (not a body
  already merged by a Join/Cut); the arrows lag the body by a frame while
  dragging (bounds come from the re-tessellated mesh).

## [Unreleased] — Phase 6h: Panel fixes, tabbed inspector, confirm-able numbers

Adam's first real-use feedback: Combine Union/Subtract and the fillet "All
edges / Tap to select" control "just close the side menu"; the right panel is
"too much"; no easy way to confirm a typed number; the extrude number isn't
tappable; no sign the app is in mm.

### Root cause -- first diagnosis was wrong, see the 6h follow-up below
I first blamed the panels' `.simultaneousGesture` swipe-to-hide (removed, and
the edge tab is now the only hide control). On device Adam found the segmented
controls still didn't work (the bubble dragged and snapped back; the new tabs
never switched). The real problem is the SwiftUI segmented `Picker` itself --
see the follow-up.

### Changed
- Right panel is tabbed (Tool / Features / Extrusions / Info); one page at a
  time. Picking a tool, opening a sketch or selecting an extrusion brings its
  page forward.
- `NumberField`: a check button appears beside a focused field; tapping it or
  tapping away commits (and dismisses the keypad).
- Tapping the number under the extrude arrow opens a small popover to type the
  distance.
- "mm" badge at the top of the viewport.

### Verified / not
- App builds and launches on the iPhone 16 Pro simulator; screenshot shows the
  tab strip and badge. Not exercised (no touch injection here): dragging across
  the segmented controls, the keypad check button, the popover. Needs on-device
  confirmation.

## [Unreleased] — Phase 6g: World planes always visible

Adam: "the x-y-z planes should stay visible at all times. It keeps
disappearing."

The only grid/axes were the active *sketch* plane's (`update(sketchDatum:)`),
cleared whenever no sketch was open and replaced by the face's own plane when
sketching on a face.

### Added
- `Renderer.buildReferencePlanes`: faint grids (20mm, +/-100mm) on the XY, XZ
  and YZ planes, plus X (red), Y (green) and Z (blue) axes, drawn every frame
  (`lineKind` 6 in `fragment_edge`). Built once. The active sketch plane's
  denser grid still draws on top of them.

### Verified / not
- Simulator screenshot with no sketch open: three grids and the coloured axes
  visible around the model. Not checked: how busy it looks on the phone's
  smaller screen, or whether the XY grid lines flicker against a part's
  bottom face (they share z=0).

## [Unreleased] — Phase 6f: Choose a surface, then sketch on it

Adam: extruded a cylinder, then couldn't draw on its top face -- selecting it
and drawing landed on the original build area. "I should have to select my
build surface, then I can draw on it once it's selected."

### Root cause
A sketch stayed open after an extrude (Phase 6a, for multi-region sketches),
and while any sketch is open a tap on the model's faces is ignored
(`selectFace`'s `activeSketch == nil` guard). So there was no way to pick the
new top face, and drawing continued on the original plane.

### Changed
- The Sketch tool now starts from an explicit surface. With a face already
  selected, it draws on that face. Otherwise a surface chooser opens: tap a
  flat face and press "Draw on Selected Face", or pick Top (XY) / Front (XZ) /
  Right (YZ). Replaces the separate "New" and "On Face" buttons.
- A sketch closes itself once every closed region in it has been extruded or
  revolved. A sketch with regions left stays open (Phase 6a's one-region-at-a-
  time flow is unchanged); a sketch whose regions can't be built (a stray
  line) also stays open.

### Verified / not
- Drove the real `AppModel` through your scenario (temporary self-test,
  removed): circle extruded to a 20mm cylinder -> sketch closed itself -> top
  face picked (z=20) -> Sketch drew on the face -> smaller circle joined 10mm
  -> model 30mm tall, no errors. Not exercised: the real tap that picks the
  face and the chooser UI on screen.
- Face selection is still only for the tip body, and only flat faces.

## [Unreleased] — Phase 6e: Edit an extrusion (drag arrow, typed distance), slide-away panels

Adam: "When you extrude an item there needs to be an arrow I can drag to
extrude it more, or select an extrusion and modify the extrude amount. The
UI should be something I can slide in and out as well."

### Added
- Drag arrow at the far end of the selected extrusion. Anchored from the
  same sketch plane the evaluator extrudes from (datum normal; symmetric ends
  at +distance/2), projected each frame by `Renderer` like the dimension
  labels. Finger travel along the arrow's on-screen direction becomes mm
  using a scale frozen at drag start (the 5h runaway-drag lesson), rounded to
  0.1, minimum 0.1mm. Symmetric extrusions change by twice the arrow's travel.
- A drag is many live re-evaluations but one undo step
  (`DocumentHistory` coalescing); typed edits and direction changes are one
  step each.
- "Extrusions" list in the inspector: every extrusion, including the
  cutter/joiner a Join or Cut folds into its boolean (previously unreachable
  after creation). Selecting one shows a distance field and direction picker.
  A newly made extrusion is selected automatically.
- Both side panels slide away: edge tab on the viewport, or a swipe toward the
  panel's own edge. State is remembered (`@AppStorage`).

### Fixed (same phase)
- The panel slide tabs were attached to the Metal view, which extends under
  the camera cutout, so a collapsed rail's tab sat behind the cutout and
  couldn't be tapped. They now live on the safe-area-respecting container,
  padded in by the open panel's width. Checked on the simulator with the rail
  collapsed (tab clear of the cutout); not on the phone itself.

### Verified / not
- Drove `AppModel` through extrude, typed distance, an 8-frame drag, undo,
  redo, direction change (temporary self-test, removed): arrow anchored at the
  extrusion end (z = distance), drag undoes in one step, symmetric moves the
  anchor to half. Simulator screenshot shows the arrow, label, editor and
  tabs. Not exercised: the actual finger drag, the swipe-to-hide gesture, the
  panel animation (the viewport resizes while it runs).
- Only extrusions get an arrow; revolves, fillets, chamfers and primitives
  don't. Selecting an extrusion is via the list or by making it, not by
  tapping its body in the view.

## [Unreleased] — Phase 6d: Delete, move, and snap in sketches

Adam: "when I draw a thing then select it there is no way to delete an item.
Also for drawing lines, when you get close to another shape or line end it
should snap to it. Also I need to be able to move selected objects."

### Added
- `Sketch.removeEntities(_:)` (CadKernel): deletes entities plus the
  constraints that mention them, and any point nothing else uses (and
  constraints on those). Points shared with a surviving entity stay. 5 tests.
- Delete (rail + inspector) removes the selected line/circle, or every edge
  of the selected closed shape.
- Move: a one-finger drag that starts on the selection's body (selected
  line/circle, or inside/on the edge of a selected shape) translates it.
  Cheap preview during the drag, real solve on release. Snaps to geometry
  that didn't move are removed (moving is how you detach), same rule as
  pulling a snapped point apart in 5e. A single edge of a rectangle drags
  its neighbours' shared corners with it.
- Snap while drawing: line ends, rectangle corners and circle centres snap
  to existing sketch points, with the snap ring showing live before you lift.
  Rectangle corners that land on a point get a `.coincident` constraint.
  A snapped line end drops the horizontal/vertical/parallel guess so it can't
  push the snapped point off its spot.
- Selected lines/circles are highlighted (same outline path as a selected shape).

### Changed
- Select-mode tap picks a line/circle first, then falls back to the shape it
  is inside. Previously a tap could only select a shape (entities were
  selectable only through their dimension label).
- Snap, grab and tap radii are ~10-14 screen points at any zoom
  (`MetalView` reports mm-per-point on every touch), instead of fixed 2-3mm,
  which was a few pixels on a phone.

### Verified / not
- Drove the real `AppModel` with the same calls the touch layer makes
  (temporary self-test, removed): snap of a line start 2mm off an endpoint,
  tap-select + highlight, move, delete, rectangle select/move/delete,
  rectangle corner snap, tap-empty deselect all behaved. Not exercised: the
  actual touch routing (grab-vs-orbit decision, the zoom-scale measurement).
- Still true: `SketchProfileBuilder.buildRegions` refuses to build any region
  while the sketch contains a dangling/open entity, so with a stray line in
  the sketch tapping inside a closed shape selects nothing. Delete is how to
  clear the stray. Not changed here.
- Snap is to points only, not onto the middle of an edge: there is no
  point-on-line constraint, so an on-edge snap would look attached and
  silently detach on the next edit.

## [Unreleased] — Phase 6c: Sketch reset fixes, left tool rail

Adam, after testing 6b on device: closing the app mid-sketch didn't reset
it; Cancel then New Sketch didn't clear everything from the screen; the UI
was one long sidebar. Wanted every tool on the left, with unavailable ones
ghosted.

### Fixed
- `AppModel.resetSketchSession()` is now the single place all per-session
  sketch state is cleared, and `cancelSketch`, every `beginSketch` path,
  `editSketchFeature` and `editProfile` all go through it. Previously
  `beginSketch`/`cancelSketch` each reset an overlapping subset, and the
  drag-in-progress state (grabbed point/dimension, snap candidate, snap
  highlight) plus `dimensionValue` were in neither, so an interrupted drag
  could leak into the next sketch. Root cause is from reading the code; no
  touch injection here, so it is not reproduced on the simulator.
- An unfinished sketch is discarded when the app leaves the foreground
  (`discardUnfinishedSketch`, via `scenePhase`). Finished profiles and the
  document are autosaved and untouched.

- **Clearing the document (or deleting the last feature) left the old bodies
  to come back.** The empty-document path cleared `mesh`/`edges` but not
  `displayedShapes`, so the next camera move's adaptive re-tessellation
  redrew them; an in-flight tessellation could also land after the clear.
  Fixed by emptying the display state on an empty document and a
  `displayGeneration` counter that drops stale evaluation/tessellation
  results. Reproduced on the simulator with a temporary self-test (add box,
  clear, force re-tessellation): mesh came back with 0 features before the
  fix, stayed empty after. The self-test was removed.

### Added
- Clear button (Document group): empties features, staged bodies and
  profiles as one undo step, behind a confirmation. The document restores
  from autosave on launch, so there was no way back to a blank canvas.

### Changed
- `ContentView`: left tool rail (Sketch / Draw / Solid / Modify / Document
  groups) with every tool always visible and ghosted when unavailable; the
  right panel is now an inspector showing only the active tool's parameters,
  plus features, profiles, selection. Behavior of each tool is unchanged.

## [Unreleased] — Phase 6b: Sketch on a face, extrude or cut with it

Adam: "implement the ability to draw a sketch on top of an extruded surface.
I should then be able to extrude or do subtractions with the new sketch."

This was on the backlog as explicitly-not-v1 (§15 open question 5:
"reintroduces the topological-naming problem the whole document model was
designed to avoid"). It doesn't have to. Naming the face by a *point and a
direction* rather than a persistent topological ID is the same answer
`JunctionRef.nearPoint` already gives for edges and `SketchRegionRef` gives
for sketch regions — nothing stores "face 4 of the box," and every evaluation
re-resolves against the body as it exists then.

### Added
- `CadKernel/Sketch.swift`: `FaceRef` (node + a point on the face + the
  face's outward normal) and `SketchPlaneRef` (`.datum` | `.face`).
  `Sketch.datum: DatumID` became `Sketch.plane: SketchPlaneRef`, with
  hand-written `Codable` that still decodes the pre-6b bare `"datum"` key —
  proven by a test decoding a hand-written legacy sketch, so existing
  autosaves load.
- `CadKernel/SketchPlaneResolver.swift`: the single implementation of
  "`SketchPlaneRef` → `Datum`", shared by `Evaluator` (to place the profile)
  and `AppModel` (to draw the grid/strokes and un-project touches). Two
  implementations that disagreed by even a rotation would mean drawing on one
  plane and extruding from another.
- `KernelBridge`: `k_face_count`, `k_face_plane` (plane of face *i*, fails on
  a curved face), `k_planar_face_at_point` (nearest planar face facing a
  given direction). Surfaced as `Shape.faceCount`, `Shape.planarFace(at:)`,
  `Shape.planarFace(nearestTo:facing:)`, and a `FacePlane` value type.
- `CadKernel/Datum.swift`: `init(origin:normal:)` derives the in-plane axes
  from the normal alone (deterministically — OCCT's own `gp_Pln::XDirection`
  comes from the surface parametrization and doesn't survive a rebuild, so a
  sketch's 2D points would silently rotate), plus `projecting(_:)` and
  `offsetAlongNormal(by:)`.
- `CadKernel/Document.swift`: `dependencies(of:)` — the operation's own
  references *plus* the base body of a face-seated sketch. `Evaluator` hashes
  against this, so resizing the base body re-evaluates everything sketched on
  its faces instead of serving a stale cached solid.
- `AppModel`: `selectedFace`/`faceSelectionProblem` (a tapped face resolved
  to a plane at pick time, so the sidebar can explain *why* it's unusable —
  "that face is curved" — before the button is pressed),
  `beginSketchOnSelectedFace()`, `isSketchingOnAFace`, `evaluatedShapes`,
  `pickableFaceIndexLimit`.
- `extrudeDirection` (Out / Into / Both) and `extrudeResult`
  (New Body / Join / Cut). Join and Cut append the extrude *and* the boolean
  in one gesture, so one undo takes back the whole intent; choosing Cut flips
  the direction into the material, which the user can still override (with a
  warning when the combination would remove nothing).

### Fixed
- **`BRepBuilderAPI_GTransform` was destroying every analytic surface in the
  document.** It runs surfaces through `BRepTools_GTrsfModification`, which
  re-approximates them — so a box's six planes came back as general surfaces
  that `BRepAdaptor_Surface` no longer reports as `GeomAbs_Plane`, *even for
  an identity transform*. Datum placement goes through `k_transform_shape`
  for every primitive and every sketch profile, so nothing in a document had
  an analytic planar face at all and sketch-on-face found no plane to sit on.
  `k_transform_shape` now routes rigid/uniformly-scaled matrices through
  `gp_Trsf` + `BRepBuilderAPI_Transform` (using `gp_Trsf::SetValues`'s own
  throw as the rigidity test), falling back to `GTransform` only for a
  genuinely non-rigid matrix. Measured, not reasoned: a `Shape.box` has 6
  planar faces, the same box through an identity `.placement` had 0.
- **A boolean's tool node was dropped out of the document.**
  `combineWithStagedBody` removed the body from `stagedBodies` without
  putting it anywhere else, and `makeDocument` builds `nodes` from
  `features + stagedBodies` — so every combine emitted a `.boolean` pointing
  at a `NodeID` that wasn't in `Document.nodes`, failing with `.missingNode`.
  New `consumedBodies` list (rebuilt from the document by
  `nodesOffTheChain`, which now splits off-chain nodes into *staged* — 
  referenced by nothing — and *consumed* — referenced by something).
  Deleting a boolean returns its tool to the staged list.
- **A sketch's own content wasn't in the evaluator's content hash.** Only the
  `Operation` was, so re-dimensioning a profile without also changing the
  extrude's parameters produced an identical hash and served the previous
  solid from cache. `Sketch` is now `Hashable` and folded into the hash.
- `Matrix4.placement(origin:datum:)` used the passed-in origin as the
  translation and ignored the datum's own. Every built-in datum sits at the
  world origin, so this was invisible until a face datum had a real one.
  New `placement(datum:)` for the sketch-profile case.

### Verified
- Screenshots from the iPad Pro 11" (M4) simulator via a temporary seeded
  path (removed before commit), since this environment has no touch
  injection. Three states: a sketch open *on* the box's top face (grid seated
  on the face, green region highlight, dimension labels, no z-fighting
  against the face triangles it sits on); Join → a fused boss; Cut → a
  rectangular pocket.
- Numbers, not just pixels — dumped from the running app: box 40×30×20 with a
  16×12 region centred on the top face. Join at 12mm → bbox z 0..32, 11
  faces. Cut at 8mm → bbox unchanged at z 0..20 (outer envelope preserved),
  11 faces. No evaluation errors or diagnostics in either, and no leftover
  staged bodies or unconsumed profiles — which also demonstrates the
  boolean-tool-node fix above, since the boolean actually evaluated.
- `swift test`: 104/104 (83 existing + 21 new `FaceSketchTests`), covering
  face-plane resolution, the direction filter's tie-break, the derived
  `Datum` frame, legacy sketch decoding, the new dependency edge, and the
  evaluator end-to-end including "resize the base body, the boss rides the
  top face up."
- Clean simulator and device builds, no new warnings.
- **Not** verified: nobody has tapped a face on a real device yet — in
  particular whether picking the face you meant is comfortable at typical
  zoom.

### Known limits
- Rotating the base body (`.transform`) past 15° would fail to re-resolve a
  face reference rather than following it. `.transform` has no user-facing UX
  in v1, so nothing can currently trigger this; the failure is loud, not
  silent.
- Only the *tip* is sketchable. A staged body's faces are drawn but not
  offered, the same rule that already keeps fillets off staged bodies.
- Nesting is still not holes (Phase 6a limit, unchanged): a circle drawn
  inside a rectangle is a second region, not a hole in the first.

## [Unreleased] — Phase 6a: Multi-region sketches, face selection, sidebar extrude tool

### Added
- `CadKernel/SketchProfileBuilder.swift`: `buildRegions(sketch:solved:)`
  returns *every* closed loop in a sketch, not just a lone one. New
  `SketchRegionRef` (a seed point inside the region, re-resolved against
  current geometry each evaluation — same fuzzy-reference idea as
  `JunctionRef.nearPoint`), `buildProfile(sketch:solved:region:)`,
  `contains(point:region:)`, and `flattened(_:)` (shared by the hit-test and
  the App layer's highlight, so tap and highlight agree exactly).
- `CadKernel/Operation.swift`: `.extrude`/`.revolve` gained
  `region: SketchRegionRef?`. `nil` = the sketch's only region, which is
  both the old behavior and what an older document decodes to.
- `App/CadApp/Document/AppModel.swift`: `stagedBodies: [FeatureStep]`
  (was a single optional slot), per-body combine/discard/preview,
  `selectedRegion`/`selectedRegionOutline`/`regionCount`,
  `extrudeSelectedRegion()`/`revolveSelectedRegion()`,
  `canExtrudeSelectedRegion`, `sketchTapped(_:)`.
- Tip *and* every staged body are now drawn together: a display-only
  document copy roots each drawn body (`Evaluator` only walks out from
  `roots`, so a staged body rooted nowhere was never evaluated), and their
  meshes/edges are concatenated with renumbered face/edge IDs.
- `lineKind == 5` in `Shaders.metal` draws the selected region's boundary in
  green, with a `.lessEqual` depth state so it isn't lost to the identical
  sketch stroke underneath it.

### Changed
- The Extrude/Revolve control moved from a pill floating in the 3D view to
  the sidebar's Sketch section, ghosted until a region is selected, with a
  hint saying which reason it's disabled.
- Extruding no longer ends the sketch — extruding a second region requires
  the sketch to still be open. "Finish Sketch" is the way out now.

### Removed
- `sketchProfileOutline`, `profileSelected`, `ProfileOutlineOverlay`,
  `onProfileOutlineProjected`, and the per-frame profile-outline projection
  in `Renderer.draw` — all of it existed only to place the in-view pill.

### Verified
- Screenshot from the iPhone 16 Pro simulator via a temporary seeded sketch
  (removed): two faces extruded to 10mm and 30mm render as separate solids
  at their own depths; the selected face highlights green; with nothing
  selected the tool is greyed with the "tap inside a face" hint.
- A legacy `extrude` JSON with no `region` key still decodes (test), so
  existing autosaves survive the `Operation` change.
- `swift test`: 83/83 (70 existing + 13 new `SketchRegionTests`).
- **Not** verified: nobody has tapped a face on a real device yet.

## [Unreleased] — Phase 5j: The label drag was never wired up at all

### Fixed
- `App/CadApp/Rendering/MetalView.swift`, `App/CadApp/ContentView.swift`:
  **label dragging did nothing because the unprojection closure was nil for
  the whole session.** Phase 5h delivered it by calling `onUnprojectReady?`
  from inside `makeUIView` — i.e. during SwiftUI's view update — into a
  `@State` property, where the write is undefined behavior and gets dropped.
  Every drag frame then hit `unproject?(...)` → nil → early return; tapping
  was unaffected since it never uses it. Proven with a temporary on-screen
  readout of the value, screenshotted on the simulator (`DIAG unproject NIL`
  before, `DIAG unproject OK` after), not inferred. Replaced with a plain
  `SketchPlaneUnprojector` reference box written by `updateUIView` and read
  lazily at gesture time; `onUnprojectReady` removed.

### Changed
- `App/CadApp/ContentView.swift`: `SketchDimensionLabelButton` is now a
  `Text` pill with one `DragGesture(minimumDistance: 0)` that tells tap from
  drag by distance, replacing `Button` + `.simultaneousGesture`. Defensive,
  not diagnosed: two gestures racing for one touch is version- and
  style-dependent and couldn't be ruled out from here, but it was never
  shown to be broken.

### Note
- Phase 5i's two drag fixes (anchor the drag, use `.global` translation)
  were real bugs but downstream of a value that never arrived, which is why
  they changed nothing observable on device.
- Still unexercised here: nobody has yet watched a label actually move under
  a finger. No touch injection for the simulator in this environment.

No `CadKernel` changes; 70/70 tests unchanged and passing.

## [Unreleased] — Phase 5i: Dimension label placement, drag, and `|<--->|` render

### Fixed
- `App/CadApp/ContentView.swift`: **the label-not-on-its-line bug Phase 5h
  left open.** Root cause is a SwiftUI coordinate-space mismatch, not the
  geometry math (which Phase 5h correctly cleared): `.ignoresSafeArea()` sat
  *above* `.overlay(...)`, so it expanded only the Metal view while the
  overlay stayed laid out in the un-expanded safe-area rectangle, and every
  label drew shifted by the safe-area inset. Measured on the iPhone 16 Pro
  simulator in landscape: `MTKView` at `(0, 0, 512, 402)` in window
  coordinates vs. the overlay at `(62, 0, 450, 381)` — a 62pt rightward
  shift, matching Adam's screenshot, and inset-sized (so device-dependent,
  which is why it read as "worse on the phone"). Moving `.ignoresSafeArea()`
  below `.overlay` makes both expand together; re-measured as identical.
  The same shift moved the "Extrude / Revolve" pill, and is fixed with it.
- `App/CadApp/ContentView.swift`: **dragging a label ran away.** Phase 5h's
  `currentSketchPoint` added the gesture's cumulative translation to the
  label's *live* screen position, which the drag itself was moving — so each
  frame re-applied the whole translation from an already-moved position and
  the dimension shot off. Now anchored to the label's position at drag
  start. The gesture also switched to `coordinateSpace: .global`: a `.local`
  translation is measured in the moving view's own space, so it cancels
  itself out exactly as fast as the label tracks the finger.

### Added
- `App/CadApp/Document/AppModel.swift`: `DimensionPlacement` (perpendicular
  offset + `alongFraction`) replaces the bare `dimensionOffsets` `Double`,
  so one drag both offsets the annotation and slides the number along it,
  clamped to the segment — "moved around inside the line".
  `updateDimensionOffset` → `updateDimensionPlacement`.
- `App/CadApp/Document/AppModel.swift`: perpendicular terminator bars at
  both ends of an inline dimension line (`dimensionTickHalfLength`), so it
  renders as `|<------28.8------>|`. An offset dimension already draws its
  extension lines there and gets no extra tick.
- `App/CadApp/ContentView.swift`: the label pill is opaque (was
  `.thinMaterial`) with a tinted border, so it *breaks* the line it sits on
  instead of letting it show through the digits.

### Verified
- Label placement and the `|<--->|` render confirmed by screenshot from the
  iPhone 16 Pro simulator, via a temporary seeded sketch (removed).
- Drag behaviour is **not** verified end-to-end: this environment has no
  touch injection for the simulator, so the two drag fixes are reasoned and
  compiled, not exercised. Needs Adam's hands.

No `CadKernel` changes — dimension placement is display-only; 70/70 tests
unchanged and passing.

## [Unreleased] — Phase 5h: Drag via the dimension label too

### Added
- `App/CadApp/Rendering/MetalView.swift`: `Coordinator.unprojectToSketchPlane(at:)`
  (public wrapper around the existing private `sketchPoint(at:in:)`) and a
  new `onUnprojectReady` closure handing it to `ContentView` once at setup.
- `App/CadApp/ContentView.swift`: new `SketchDimensionLabelButton` wraps
  each dimension label with a `DragGesture` that reuses the exact raw-touch
  unprojection to drive the same `AppModel.sketchTouchMoved`/`sketchTouchEnded`
  a line-grab already uses, via new `AppModel.beginDimensionDrag(for:)`.
  Fixes "can only drag via the line, not the label."

### Investigating
- Label-not-on-line misalignment reported on simulator (and, per Adam,
  worse on his phone — unconfirmed by screenshot, no screenshot tooling
  for a physical device here). Code review found no divergence between the
  label's and the line's position math or update timing; genuinely
  unresolved. See `ROADMAP.md`'s Phase 5h item 2.

## [Unreleased] — Phase 5g: Draggable dimension offset

### Added
- `App/CadApp/Document/AppModel.swift`: `dimensionOffsets: [SketchEntityID: Double]`
  (session-scoped, signed perpendicular offset per line entity). New
  `SketchGrabTarget` enum (`.point`/`.dimension`) replaces the Phase 5e
  `SketchPointID?` grab parameter. `updateDimensionOffset(for:towardTouch:)`
  live-updates the offset with no solver call. `dimensionLines`/
  `dimensionLabels` resurrect the offset-dimension-line shape (extension
  lines + offset line) for a non-zero offset, gated so offset-0 is exactly
  today's inline code path. New `activeDimensionLinePositions`,
  `lineOffsetEndpoints`.
- `App/CadApp/Rendering/MetalView.swift`: `grabbablePoint` → `grabbableTarget`,
  checking sketch points first (unchanged Phase 5e logic) then dimensions
  (new point-to-segment hit-test against each dimension's current,
  possibly-offset line) — same `shouldReceive:`/`touchesBegan` widening
  pattern as Phase 5e, generalized to a second grabbable kind.

No `CadKernel` changes — dimension position is display-only.

## [Unreleased] — Phase 5f: Remove the extrude-area fill

### Fixed
- `App/CadApp/ContentView.swift`: the translucent profile-outline fill
  behind a finished sketch (Phase 5c/5d, meant as a visual "this area is
  extrudable" hint) sat on top of the Phase 5d inline dimension arrows and
  read as "a blue box behind the rectangle" obscuring them — confirmed by
  screenshot. Deleted; the small pill button was always the actual tap
  target, so nothing about the extrude/revolve flow itself changes.

## [Unreleased] — Phase 5e: Draggable sketch points with snap/unsnap

### Added
- `App/CadApp/Document/AppModel.swift`: `sketchTouchBegan` gains a
  `grabbedPoint: SketchPointID?` parameter; grabbing, solve-free live
  preview during drag, snap (`.coincident` constraint, same idiom
  `SketchInference` already uses) and unsnap (removing it past a movement
  threshold) on drag/release. New `activeSketchPointPositions`,
  `nearestOtherSolvedPoint`, `removeCoincidentConstraints`,
  `updateDragPreviewGeometry`, `commitPointDrag`, `sketchSnapHighlight`.
  `entitySelectionRadius` widened from `private` to internal, reused by
  `MetalView.Coordinator`'s grab hit-test.
- `App/CadApp/Rendering/MetalView.swift`: `Coordinator.gestureRecognizer(_:shouldReceive:)`
  now also rejects a touch for `orbitRecognizer` when it lands on an
  existing sketch point in Select mode — the first change in this arc to
  touch actual gesture-recognizer-vs-raw-touch arbitration rather than only
  adding overlay/rendering on top of it. `SketchCapableMTKView.touchesBegan`'s
  capture gate widens correspondingly (same hit-test,
  `grabbablePoint(at:in:)`). Pencil behavior is unchanged.
- `App/CadApp/Rendering/Renderer.swift`/`Shaders.metal`: fifth
  `Uniforms.lineKind = 4` (cyan) for the live snap-candidate highlight ring,
  same wide-line-pipeline pattern as the three prior additions.

No `CadKernel` changes — confirmed during planning that
`SketchConstraint.coincident` and `SketchInference`'s existing snap-while-
drawing idiom cover snap/unsnap without any new solver plumbing.

## [Unreleased] — Phase 5d: On-device fixes from Adam's first real test pass

### Fixed
- `App/CadApp/Document/AppModel.swift`: dimension lines rendered visibly
  wrong on a rectangle — a fixed perpendicular offset direction per segment
  offset every side toward the same side, crossing the shape's interior on
  some sides of any closed loop. Dimension arrowheads now sit inline with
  the entity itself (`<---12.0--->`, no perpendicular offset), matching how
  the original single-line case already looked before Phase 5c added the
  offset. `lineDimensionOffset` and the standoff constant are deleted.
- `App/CadApp/ContentView.swift`: tapping back into the 3D view didn't
  dismiss a numeric field's keyboard at all (`MetalView` is a raw
  `UIViewRepresentable` capturing its own touches, so SwiftUI's default
  tap-outside dismissal never fired) — new `hideKeyboard()`, called from
  `onPick`/`onSketchTouchBegan`.

- `App/CadApp/Document/AppModel.swift`: new `suppressedParallelDuplicateLines`
  — a rectangle's opposite sides are always equal by construction (not a
  bug, confirmed with Adam), so showing a dimension on both was redundant;
  groups line entities by (solved length, sign-canonicalized direction) and
  hides all but one per group from `dimensionLabels`/`dimensionLines`.
  Display-only — no `CadKernel`/constraint-model change, and the hidden
  side is still editable indirectly through the one still shown.

### Discussed, not yet implemented
See `ROADMAP.md`'s Phase 5d "still genuinely open" list: draggable/snapping
line endpoints is a substantial new feature getting its own planning pass
(Phase 5e) rather than being built speculatively here; "select two sides,
specify the distance between them" is superseded by the dedup fix above
unless that heuristic proves insufficient in practice.

## [Unreleased] — Phase 5c: Sketch interaction redesign (implemented, pending on-device validation)

### Added
- `App/CadApp/Document/AppModel.swift`: `selectTool(_:)` toggles the active
  tool back to `.none` (Select) on re-tap; `beginSketch()`/
  `editSketchFeature`/`editProfile` default to `.none` instead of `.line`.
  `sketchTouchEnded` returns `toolMode` to `.none` after a real entity
  commit (one-shot tools) — `commitEntity` now reports success so a
  degenerate drag doesn't trigger it. New `dimensionLines(sketch:solved:datum:)`
  (published as `sketchDimensionLines`): extension lines, an offset
  dimension line, and outward arrowhead chevrons per line entity
  (`<------12.0------>`), plus a radial line + arrowhead for circle/arc.
  New `sketchProfileOutline`/`profileSelected` + `profileOutline(sketch:solved:datum:)`
  (flattens `SketchProfileBuilder.buildProfile`'s result, correctly
  respecting `ProfileSegment.arc`'s `reversed` traversal-order flag) and
  `extrudeActiveSketch()`/`revolveActiveSketch()`, collapsing the old
  `finishSketch()` + by-ID-extrude two-step into one contextual action.
- `App/CadApp/ContentView.swift`: new "Select" tool button; a translucent,
  non-interactive profile-outline fill plus a tappable pill (reusing the
  Phase 5b dimension-label capsule pattern) that opens a floating
  Extrude/Revolve card — shown only once drawing has stopped and only for a
  fresh/reopened profile. "Profiles" sidebar section trimmed to
  entity-count + Edit + Delete (its Extrude/Revolve buttons/fields are gone,
  superseded by the contextual popup).
- `App/CadApp/Rendering/Renderer.swift`/`Shaders.metal`: a fourth
  `Uniforms.lineKind = 3` for dimension annotations (warm amber), reusing
  the wide-line pipeline the grid/axes already use. `onProfileOutlineProjected`
  re-projects `sketchProfileOutline` to screen space every frame, same
  no-new-GPU-work pattern as the existing dimension-label projection.
- `App/CadApp/Rendering/MetalView.swift`: forwards `sketchDimensionLines`/
  `sketchProfileOutline`/`onProfileOutlineProjected` through to `Renderer`.

### Removed
- `AppModel.extrudeProfile(_:)`/`revolveProfile(_:)` (Phase 5b) — dead code
  once nothing called them any more; `editProfile` + the new contextual
  `extrudeActiveSketch()`/`revolveActiveSketch()` fully replace the by-ID
  path.

No `CadKernel` changes — confirmed `SketchProfileBuilder` only ever supports
one simple closed loop per sketch, so "select the area to extrude" never
needs region disambiguation.

## [Unreleased] — Phase 5b: Independent workflow rework (implemented, pending on-device validation)

### Added
- `App/CadApp/Document/AppModel.swift`: `finishSketch()` replaces
  `commitSketchOperation()` — finishing a sketch now only saves the profile
  into `sketches`, no longer forcing an immediate extrude/revolve decision
  except when re-editing an already-committed feature. New
  `finishedSketches`/`unconsumedSketchOrder` (mirrors the existing
  `findOrphanNode` "leftover" pattern, applied to sketches instead of
  nodes), `extrudeProfile`/`revolveProfile`/`editProfile`/`deleteProfile` —
  independent, user-invoked actions on a finished-but-unattached profile.
  New `sketchDimensionLabels` (computed alongside the existing
  `updateSketchRenderGeometry`'s polylines) and `selectSketchEntity(_:)`,
  sharing dimension-seeding logic with the existing `selectNearestEntity`
  geometric tap-to-select.
- `App/CadApp/Document/AppModel.swift`: removed `defaultFeatures()` (the
  hardcoded Box 40×30×20 + Fillet r=3 seeded into every brand-new document,
  and silently re-seeded on relaunch whenever the feature list legitimately
  emptied out) — a fresh/emptied document now stays genuinely empty.
- `App/CadApp/ContentView.swift`: new always-visible "Profiles" section
  listing `finishedSketches`, each with its own Extrude/Revolve/Edit/Delete
  buttons; `sketchSection` simplified so the Extrude/Revolve picker + typed
  distance/angle field only appear while re-editing an already-committed
  feature. New SwiftUI `.overlay` on `MetalView` rendering every sketch
  entity's current dimension as an always-visible, tappable capsule label.
- `App/CadApp/Rendering/Renderer.swift`/`Shaders.metal`: `update(sketchDatum:)`
  draws the active sketch plane's grid + red X-axis/green Y-axis, generated
  from the sketch's own `Datum.origin/xAxis/yAxis`, reusing the existing
  wide-line edge pipeline (`Uniforms.isSketch: UInt32` widened to
  `Uniforms.lineKind`: 0 = B-Rep edge, 1 = sketch stroke, 2 = grid/axis).
  `sketchDimensionLabels`/`onLabelsProjected`/`ProjectedLabel`: re-projects
  every dimension label's world position to screen space each frame (via
  the already-present, previously-unused `Renderer.project(_:viewSize:)`),
  alongside the existing `onDistanceChanged` hook, so `ContentView`'s label
  overlay tracks the camera with no extra plumbing.
- `App/CadApp/Rendering/MetalView.swift`: forwards `sketchDatum` to the new
  `renderer.update(sketchDatum:)`, and the new `sketchDimensionLabels`/
  `onLabelsProjected` props through to `Renderer`.

No `CadKernel` changes — `Document.sketches` was already a side table
independent of the feature DAG, and `FeatureTimeline.linearize` never
touches it, so a finished-but-unattached sketch already survived undo/redo/
autosave with zero kernel plumbing.

## [Unreleased] — Phase 5: Full operations & failure UX (implemented, pending on-device validation)

### Added
- `Packages/CadKernel/Sources/COCCTBridge/KernelBridge.mm`/`.h`:
  `k_fillet_edges`/`k_chamfer_edges` append a heuristic, hedged diagnosis to
  their failure message (`appendFilletChamferDiagnosis` — oversized-radius
  and converging-edges-at-a-vertex checks, via a new vertex→edge adjacency
  map and a new `GCPnts_AbscissaPoint`-based edge-length helper). `k_boolean`
  gains a `fuzzyValue` parameter (`SetFuzzyValue`, via the
  default-constructor + `SetArguments`/`SetTools` split the two-shape
  constructors' internal auto-`Build()` otherwise prevents) and a
  `BRepExtrema_DistShapeShape`-based "faces are nearly touching" hint on
  failure. New `k_max_tolerance`/`k_fix_shape` (`BRep_Tool::Tolerance` walk +
  `ShapeFix_Shape` wrapper, cad-app-design.md SS8.2).
- `Shape.swift`: `boolean(_:target:tool:)` is now a fuzzy-retry-ladder
  wrapper (0 → 1e-6 → 1e-5 → 1e-4, cad-app-design.md SS8.1) returning which
  value succeeded; new `maxTolerance`/`fixed()`.
- `Evaluator.swift`: `EvaluationResult.diagnostics: [NodeID: String]`, a
  soft-warning channel distinct from hard failures — populated when a
  boolean needed a coarser fuzzy value, or a shape's tolerance crosses the
  new `Evaluator.toleranceWarningThreshold` (0.01mm), gated by a new
  `Operation.canInflateTolerance` (boolean/fillet/chamfer only).
- `Packages/CadKernel/Sources/CadKernel/FeatureTimeline.swift`: `FeatureStep`
  + a pure `linearize(_ document:) -> [FeatureStep]` reconstructing the
  linear build order from a `Document`'s single tip. Lives in CadKernel, not
  the App target, despite being app-facing — pure logic, headlessly
  testable, and there's no App-level XCTest target to put it in instead.
- `App/CadApp/Document/AppModel.swift`: rewritten around the feature
  timeline (`features`/`stagedBody`, replacing the fixed
  `boxID`/`filletID`/`extrudeNodeID` fields) — box/cylinder primitives,
  sketch extrude/revolve, boolean union/subtract/intersect (staged-body
  combine), and fillet/chamfer (all-edges or a tapped edge via
  `EdgeSelectionMode.tapToSelect` + `JunctionRef.nearPoint`) are all now
  user-appendable. Sketch dimensioning (tap an entity, type an exact
  length/radius via `.distance`/`.radius` constraints) and re-editing an
  already-committed sketch feature (`editSketchFeature`) close the "sketch
  it roughly, then resize precisely" gap Adam flagged directly. Autosave now
  persists/restores the whole `Document`, not two scalar params.
- `App/CadApp/ContentView.swift`: rebuilt around the timeline — a Features
  list (per-step label, inline error/diagnostic, "Try chamfer instead" on a
  failed fillet, delete-last), Add Body, a Staged Body section (preview +
  combine), and a Fillet/Chamfer section.
- 12 new `Packages/CadKernel` tests: fuzzy-ladder order/default, oversized-
  radius and corner-blend heuristic-message content, tolerance/fix
  round-trip, 5 `FeatureTimeline.linearize` fixtures, boolean subtract/
  intersect golden-shape cases, one end-to-end `.boolean` Evaluator case —
  70/70 passing headlessly on macOS.

### Decided
- **Scope expanded beyond the roadmap paragraph, by Adam's explicit
  direction.** Investigation found the kernel/evaluator layer already
  supported extrude/revolve/boolean/chamfer/cylinder in full (Phases 2/4)
  but nothing in the UI exposed them — "wired end-to-end" meant building the
  real feature-timeline UI the design doc's core operation set always
  assumed, not just this phase's failure-UX half. See ROADMAP.md's Phase 5
  section for the full reasoning and the trims that came with it
  (delete-last-only, sketch-only re-edit, no simultaneous staged-body
  display, no angle-chamfer UI).
- **A genuine `IsDone() == false` boolean failure proved unreproducible**
  with simple primitive geometry against this OCCT 8.x build, even at
  near-tangent box/cylinder configurations designed to trigger it — OCCT's
  boolean algorithm is more robust here than cad-app-design.md SS8.1's own
  framing assumes for simple shapes. The fuzzy ladder's mechanism (order,
  default pass-through) is unit-tested; actually watching it engage is left
  to on-device modeling with real geometry, same "feel over correctness"
  pattern already established for hover/inference-quality in prior phases.

### Fixed (found by the build, not by inspection)
- `Operation` (CadKernel) collided with `Foundation.Operation` (`NSOperation`)
  once `AppModel`/`ContentView` started naming the type explicitly in
  function signatures — qualified as `CadKernel.Operation` at the ambiguous
  call sites.
- `AppModel.init()` read `self.features` while `history` (a later stored
  property) was still unassigned — Swift only unlocks full `self` access
  once every stored property has a value, so even reading back an
  already-assigned property earlier in the same initializer is illegal.
  Fixed by building every seed value (`initialFeatures`/`initialSketches`/
  `initialStagedBody`/`seedDocument`) as a local `let` first, the same
  pattern every prior phase's own `init()` already used for exactly this
  reason.

### Verified
- `swift test`: 70/70 passing headlessly (no device/simulator needed).
- Regenerated `CadApp.xcodeproj` via `xcodegen generate` and built the App
  target for the iPad Pro 11" (M4) simulator via `xcodebuild`; installed and
  launched — the default 40×30×20mm/r3 box renders correctly through the new
  feature-timeline path, with the Features/Add Body/Fillet-Chamfer sidebar
  sections all present (screenshot taken during this build). No touch-
  injection tooling was available in this environment to drive an actual
  Add-Cylinder → combine, edge-tap → fillet, or sketch-dimension pass through
  the simulator, so that full interactive checklist is still owed — see
  ROADMAP.md's Phase 5 section. The validation gate is **not** closed on
  this pass.

## [Unreleased] — Phase 4 validation gate closed

### Decided
- **Phase 4 validation gate: closed.** Manual: Adam built, installed, and
  launched on his physical iPhone 14 Pro (via `devicectl`, same device as
  Phases 1–3). "Seems to work" — accepted as validated for now. Phase 5 is
  unblocked.
- **Still genuinely open** (not resolved, just not blocking): everything
  actually exercised so far is the finger-only fallback path (§7.6) — the
  iPhone 14 Pro has no Apple Pencil, so SS7.1's Pencil-draws/fingers-
  navigate routing and hover-before-commit (§7.3) have never fired against
  real sketch geometry. No iPad testing at all yet. Inference-quality feel
  per entity type wasn't specifically part of the confirmation. The
  interactive arc tool, ghosted-glyph reject gesture, and `predictedTouches`
  gaps from the implementation pass are still open too. See ROADMAP.md's
  Phase 4 section for the carried-forward checklist.

## [Unreleased] — Phase 4: Sketching (implemented, pending on-device validation)

### Added
- `Vendor/planegcs` (submodule, Salusoft89's standalone extraction of
  FreeCAD's planegcs solver, pinned `1.2.0`) + `Vendor/eigen` (submodule,
  pinned `5.0.1`). `Vendor/build-planegcs.sh` compiles the 5 real solver
  `.cpp` files directly with `clang++` (no CMake) into
  `Vendor/planegcs.xcframework`, same 3-slice pattern as `build-occt.sh`.
  `Vendor/planegcs-shim`: hand-written `boost::connected_components`/
  `adjacency_list` (union-find backed) and a native `Console.h`, replacing
  the 2 real Boost.Graph algorithms and 1 Emscripten-only header the
  compiled sources actually use (confirmed by grep, not guessed) instead of
  vendoring Boost itself. All of the shim/Eigen/FreeCAD-macro headers get
  bundled into the xcframework's own `Headers/`, not left to a `swift
  build`-only `unsafeFlags -I` fallback (see Fixed).
- `Packages/CadKernel/Sources/CSketchBridge`: new kernel-bridge target
  (`KSketchSystem`/`KSketchResult`, same fallible-transaction conventions as
  `COCCTBridge`) wrapping `GCS::System` — entity/constraint construction via
  a `KPointRef`/`KRadiusEntityRef` tagged-addressing scheme, `k_sketch_solve`
  running `declareUnknowns`/`initSolution`/`solve`/`applySolution` in
  sequence.
- `Packages/CadKernel/Sources/CadKernel`: real `Sketch`/`SketchEntity`/
  `SketchConstraint` (SS5.1/5.3) replacing the Phase 1 placeholder,
  `SketchConstructionHelpers.rectangle`, `SketchSolver` (`Sketch` ->
  `SolvedSketch`), `SketchInference` (SS5.4's 4 rules, pure geometry, no
  solver/kernel involved), `SketchProfileBuilder` (chains a sketch's
  unordered entities into one ordered closed loop by matching *solved*
  endpoint positions). `Datum.localCoordinates(of:)`/`worldPoint(from:)`.
- `Packages/CadKernel/Sources/COCCTBridge`: `k_make_face_from_profile`/
  `k_extrude_face`/`k_revolve_face` — a solved sketch profile to an OCCT
  planar face/solid. `Evaluator`'s `.extrude`/`.revolve` cases are real now
  (were `.notYetImplemented` since Phase 1).
- `App/CadApp`: `AppModel.ToolMode` (line/rectangle/circle) drives a raw-
  `UITouch` sketch tool (`MetalView`'s new `SketchCapableMTKView` —
  `coalescedTouches`, `preciseLocation(in:)`, Pencil-always-wins routing)
  with a new 2-finger `UIRotationGestureRecognizer` taking over orbit while
  a tool is active (SS7.6's finger-only fallback — 1-finger orbit disables,
  2-finger pan/pinch unchanged). `MathUtils.unprojectRay`/`intersectRayPlane`
  turn a screen touch into a sketch-plane point. `Renderer.update(sketchPolylines:)`
  + `Uniforms.isSketch` reuse the existing wide-line edge pipeline to render
  sketch strokes (tinted, kept out of the ID-buffer picking space). An
  extruded sketch becomes a second document root shown instead of the
  box+fillet chain while present (`AppModel.extrudeNodeID`/"Clear
  Extrusion"), riding the existing `DocumentHistory` for undo/redo.
- 26 new tests (`SketchSolverTests`, `SketchInferenceTests`, `DatumTests`,
  plus extrude/revolve/profile cases in `EvaluatorTests`/`KernelBridgeTests`)
  — 58/58 passing headlessly on macOS.

### Decided
- **No Boost dependency, even though planegcs's own sources `#include`
  it.** Grepping the actual compiled sources (not the WASM `bindings.cpp`,
  which isn't compiled) found the real usage was 2 graph algorithms plus one
  dead include — small enough to hand-implement rather than vendor all of
  Boost.Graph's wide transitive dependency footprint for.
- **An arc's start/end are derived, not stored.** `SketchEntity.arc` is
  purely parametric (center/radius/start/end angle); planegcs itself ties an
  arc's start/end points to those via its own ArcRules constraint, so
  storing them as independent `SketchPointID`s would just be a second place
  for the two to drift apart. Referencing "this arc's start point" from a
  constraint uses `SketchPointRef.arcStart`/`.arcEnd` instead of a stored ID.
- **`SketchProfileBuilder` chains by solved position, not shared ID.**
  Handles both a rectangle's structurally-shared corner points and an arc
  tied to a line via an *inferred* coincident constraint (not literal ID
  sharing) the same way, without needing to special-case which kind of
  coincidence produced the match.
- **Extrude builds locally then places; revolve places then builds.**
  Extrude's direction lives in the sketch's own local plane and transforms
  consistently under any rigid datum placement, so it builds-then-places
  like box/cylinder already do. Revolve's axis is a separate world-space
  input (`AxisRef`) not expressible in the sketch's local frame, so it
  places the face onto its datum first and revolves directly in world
  space instead.
- **An extruded sketch replaces the box+fillet display, not adds to it.**
  Combining multiple shapes' meshes for simultaneous display needs
  face/edge-ID-space offsetting to avoid picking collisions — real, but
  more machinery than this pass's actual point (proving sketch -> solve ->
  extrude -> render end to end). `AppModel.displayNodeID` toggles instead;
  the box+fillet chain stays live underneath, unevaluated for display,
  so "Clear Extrusion" has something to fall back to.
- **Scoped down from the phase's original description, explicitly:** no
  interactive arc-drawing tool (the arc *type* is fully implemented/tested
  end to end, just not its drag-to-draw UI gesture), no ghosted-glyph
  accept/reject (inference auto-commits on lift instead), `predictedTouches`
  unused (nothing renders a live ink trail to hide latency for yet), sketch
  entities aren't part of ID-buffer picking. See ROADMAP.md's Phase 4
  section for the full list and reasoning.

### Fixed (found by tests/build, not by inspection)
- **A driving constraint's target value was wired into `declareUnknowns` as
  a free unknown instead of a fixed constant.** `addConstraintCircleRadius`
  etc. are literally `addConstraintEqual(entityParam, target)` in planegcs —
  with `target` *also* registered as a solver unknown, the system satisfied
  e.g. "radius = 8" by moving the *target* down to the geometry's existing
  radius instead of moving the geometry to 8, silently, with no error. Only
  caught because `SketchSolverTests` asserted the actual solved radius
  rather than just checking `status == .success`. Fixed by a separate
  `newConstant` (stable storage, not registered in `unknowns`) alongside
  `newParam` in `SketchBridge.mm`.
- **Xcode's SwiftPM package integration doesn't honor a target's
  `unsafeFlags -I` cxxSettings the way plain `swift build` does.**
  `CSketchBridge` built clean via `swift test` (58/58) but failed via
  `xcodebuild` with `Geo.h: 'boost/math/constants/constants.hpp' file not
  found` — the shim/Eigen headers were only reachable via the unsafe-flag
  fallback, which Xcode's package-integration build apparently drops for a
  *consumer* target (`CadKernel`) importing another target's (`CSketchBridge`'s)
  module, even though the same flags work compiling `CSketchBridge` itself
  directly. Fixed by bundling those headers into `planegcs.xcframework`'s
  own `Headers/` (`Vendor/build-planegcs.sh`), the same auto-propagation
  path OCCT's headers already use — not by trusting the fallback flag.

### Verified
- `swift test`: 58/58 passing headlessly on macOS (no device/simulator
  needed for any of the above — matches every prior phase's automated bar).
- Built for the iPad Pro 11" (M4) simulator via `xcodebuild`; installed and
  launched via `simctl` — the existing box+fillet demo renders with no
  regression (screenshot taken during this build) and the new "Sketch"
  panel is present. No touch-injection tooling was available in this
  environment to drive an actual draw/extrude pass through the simulator,
  so the manual on-device checklist (inference feel, finger-fallback feel,
  hover-with-Pencil, smallest-supported-iPhone) is still fully owed — see
  ROADMAP.md's Phase 4 section. The validation gate is **not** closed on
  this pass.

## [Unreleased] — Phase 3 validation gate closed

### Decided
- **Phase 3 validation gate: closed.** Manual: Adam built, installed, and
  launched on his physical iPhone 14 Pro (via `devicectl`). "Yep, worked as
  far as I can tell." Phase 4 is unblocked.
- **Still genuinely open** (not resolved, just not blocking): hover-before-
  commit (§7.3) has never actually fired, since the iPhone 14 Pro has no
  Apple Pencil — only tap-select has been exercised on device. No iPad
  testing at all yet. And whether the rim-shading silhouette effect reads
  as an outline (vs. just shading) on a real curved surface hasn't been
  specifically judged. See ROADMAP.md's Phase 3 section for the carried-
  forward checklist.

## [Unreleased] — Phase 3: Renderer completion

### Added
- `Packages/CadKernel/Sources/COCCTBridge`: `k_tessellate` now tags every
  vertex with its owning face's index (`KMeshOut.faceIds`), and a new
  `k_edge_polylines`/`k_free_edge_polylines` pulls each edge's polyline from
  `BRep_Tool::PolygonOnTriangulation` against one adjacent face's
  triangulation (§6.1 — "the single biggest visual-quality lever"),
  falling back to direct curve sampling for the rare edge with no such
  polygon. Both use the same deterministic face/edge enumeration as every
  other bridge function.
- `Packages/CadKernel/Sources/CadKernel`: `Mesh.faceIds`, new
  `EdgePolylines`/`EdgePolylines.Polyline`, `Shape.edgePolylines(deflection:)`.
- `App/CadApp/Rendering`: `Renderer`/`Shaders.metal` rewritten with MRT face
  + edge pipelines sharing one depth attachment and a second `r32Uint`
  color attachment (the ID buffer, §6.2's "picking is a single texel
  read"). Faces render with per-vertex face ids (flat-interpolated); edges
  render as vertex-shader-expanded screen-space quads (§6.2's wide-line
  requirement — Metal has no line width) with a small clip-space z-nudge to
  win depth ties against the coincident face triangle. `Renderer.pick(at:viewSize:)`
  decodes the ID texel (0 = background, low bits = face id + 1, top bit set
  = edge id + 1) from a `storageModeShared` texture gated by an
  `idTextureReady` flag flipped in the frame's completion handler.
  `Renderer.onDistanceChanged` drives adaptive tessellation
  (`AppModel.updateAdaptiveTessellation`, deflection clamped 0.02–0.5mm,
  re-tessellates off-main-thread on a >20% relative change).
- `MetalView` adds `UITapGestureRecognizer` (finger tap-select) and
  `UIHoverGestureRecognizer` (Pencil/pointer hover-highlight, §7.3) beside
  the existing camera-only pan/pinch recognizers. `AppModel.selectionLabel`
  and `ContentView`'s new "Selection" row surface what was picked (e.g.
  "Edge 7") as a manual-testing signal only.
- 5 new `KernelBridgeTests` cases covering the new face-id/edge-polyline
  bridge surface — 32/32 tests passing headlessly on macOS.

### Decided
- **Silhouette edges are a fragment-shader rim effect, not new geometry.**
  `fragment_main` darkens fragments whose per-triangle flat normal is
  near-perpendicular to the view direction — exactly where a cylinder's
  rounded side needs an outline it has no BREP edge for. A separate
  silhouette-geometry pass would need a new kernel-bridge surface (shared
  mesh-edge adjacency + per-triangle normals, recomputed every camera move)
  for the same readability win; the rim effect gets there with no bridge
  changes at all. Revisit only if manual testing shows the rim reads as
  shading rather than outline.
- **Picking is wired into the UI, not into documents.** Tap-select and
  hover both work and report a valid `Shape`-API edge/face index, but
  nothing consumes that index yet (no fillet-on-selected-edge, no sketch
  entity). That wiring is Phase 5's "full operations" scope.
- **Hover uses `UIHoverGestureRecognizer`, not raw `UITouch`.** §7.2's
  `coalescedTouches`/`predictedTouches`/touch-type-based finger-vs-Pencil
  routing is real ink/sketch input plumbing and stays Phase 4 scope, once
  there's sketch geometry for it to matter to. `UIHoverGestureRecognizer`
  is a coarser, separate iPadOS API (pointer/Pencil proximity only) that's
  sufficient to exercise §7.3's hover-highlight now.

### Fixed (found by the build, not by inspection)
- Three Swift 6 strict-concurrency errors surfaced building the App target
  for the first time this phase (the `CadApp` target isn't covered by
  `swift test`, which only builds the `CadKernel` package): a command-buffer
  completion handler's `[weak self]` capture racing against a nested
  `DispatchQueue.main.async` closure, and `Renderer`/`MetalView.Coordinator`
  needing `@MainActor` since both are only ever touched from the main
  thread via SwiftUI/MTKView/UIKit gesture callbacks. None were logic bugs
  — all isolation annotations, fixed by marking both types `@MainActor` and
  hopping via `Task { @MainActor in ... }` instead of nesting dispatch
  closures.
- Hand-verified (via a throwaway `swift -` REPL check, not assumption) that
  `SIMD3<Float>`'s Swift memory layout is size=16/stride=16/align=16, not
  the naively-expected size=12 — meaning `MemoryLayout<SomeStruct>.offset(of:)`-equivalent
  hand-computed vertex-attribute offsets using `MemoryLayout<SIMD3<Float>>.stride`
  (not `.size`) as the per-field spacing are correct. Worth knowing before
  hand-rolling any more interleaved Metal vertex buffers.

### Verified
- Built for the iPad Pro 11" (M4) simulator via `xcodebuild` (arm64,
  matching the OCCT xcframework's simulator slice — an `x86_64` destination
  fails to link since that slice was never built, per Phase 1's toolkit
  notes). Installed and launched: the default 40×30×20mm/r3 box renders
  with clean wide-line edges visible on the fillets (screenshot taken
  during this build), confirming the MRT pipeline, interleaved vertex
  buffers, and the hand-verified struct layouts above are correct end to
  end, not just compiling. Picking/hover feel itself — the part that
  actually needs a finger and a Pencil — is still open; see ROADMAP.md's
  Phase 3 on-device checklist.

## [Unreleased] — Phase 2 validation gate closed

### Decided
- **Phase 2 validation gate: closed.** Automated: 29/29 `swift test` passing
  (headless, macOS). Manual: Adam built, installed, and hand-tested the app
  on his physical iPhone (14 Pro, via `devicectl`) — changed box/fillet
  parameters, exercised Undo/Redo, exported a file. "Yep it worked." Phase 3
  is unblocked.
- Along the way, `ContentView`'s sidebar was made scrollable
  (`ScrollView` wrapping the parameter/button `VStack`) — on a small screen
  in landscape, the fixed-width sidebar's content (box fields, fillet field,
  Undo/Redo, export buttons) could exceed the available height and clip the
  lower controls.

## [Unreleased] — Phase 2: Document model & evaluator

### Added
- `Packages/CadKernel/Sources/CadKernel`: the real multi-root DAG `Document`
  (§3.1), full `Operation` enum (§3.3, minus backlog-only `shell`),
  `JunctionRef`/`EdgeFilter` (§3.4), `Datum`/`Sketch`/`Matrix4`/`Point3`
  support types, `JunctionResolver`, and `DocumentHistory` (undo/redo with
  drag-coalescing support, §10). `Evaluator` rewritten as an actor with
  Merkle-style content-hash memoization (§4.6) — was a stateless
  re-evaluate-everything `enum` in Phase 1.
- `Packages/CadKernel/Sources/COCCTBridge`: `k_make_cylinder`,
  `k_transform_shape` (general affine, also backs box/cylinder datum
  placement), `k_boolean` (with mandatory `ShapeUpgrade_UnifySameDomain`,
  §4.4 step 4), edge-query functions for every `EdgeFilter` case
  (convexity, parallel-to, nearest-to-point, tangent-chain), `k_fillet_edges`/
  `k_chamfer_edges` on explicit edge-index lists (replacing Phase 1's
  all-edges-only `k_fillet_all_edges`).
- `App/CadApp`: `AppModel` now runs through the real `Document`/`Evaluator`/
  `DocumentHistory` stack (async evaluation off the main thread) instead of
  Phase 1's synchronous rebuild-the-chain shortcut; autosaves to a sandboxed
  `Autosave.icad` after every evaluation and restores parameter values on
  next launch. `ContentView` gained Undo/Redo buttons.
- 21 new tests (`EvaluatorTests`, `DocumentHistoryTests`,
  `JunctionResolutionTests`, expanded `KernelBridgeTests`/`DocumentTests`) —
  29/29 passing headlessly on macOS.

### Fixed (found by the test suite, not by inspection)
- Edge enumeration via a plain `TopExp_Explorer` walk double-counted every
  edge (once per adjacent face) — a box reported 24 edges, not 12. Fixed by
  switching to `TopExp::MapShapes` (an indexed map, dedupes by `TShape`
  identity).
- Convexity classification: a cross-product-of-normals approach was
  antisymmetric in face order, and OCCT's per-edge ancestor-face list order
  isn't canonical, so it silently flipped convex/concave for an arbitrary
  subset of edges. A second attempt (probe along the *sum* of the two
  outward normals) was order-independent but structurally wrong — that
  direction always lands in the one quadrant that's empty *by definition*
  of "outward," regardless of actual convexity, so it always said "convex."
  Fixed by probing along the normals' *difference* instead (the "mixed"
  quadrant that actually differs between a 90°-material/convex and a
  270°-material/concave edge), validated against both a plain box (12/12
  convex) and a two-box "chimney" fixture with genuine concave step edges.

### Notes
- `.between`'s resolution via `BRepAlgoAPI_BooleanOperation::SectionEdges()`
  — flagged as this phase's single highest-uncertainty item when planned —
  worked on the first real attempt once matched back onto the returned
  (post-`UnifySameDomain`) shape by geometric midpoint proximity rather than
  `TopoDS_Shape` identity.
- Two boxes with matching cross-sections, shifted along only one axis, fuse
  into a plain box with *no* surviving seam at all (`UnifySameDomain` merges
  the now-coplanar shared faces away entirely) — not a usable fixture for
  exercising concave-edge/section-edge detection. The "chimney" fixture
  (mismatched footprints) used throughout `JunctionResolutionTests` exists
  because of this.
- `extrude`/`revolve` type-check (full `Operation` enum per §3.3) but throw
  `EvaluationError.notYetImplemented` — no sketch geometry exists until
  Phase 4 vendors planegcs.
- Autosave restores parameter *values* only, not node identity — the
  current two-field UI has nothing that depends on a `NodeID` surviving a
  relaunch. Full Files.app-backed documents with real persistent identity
  are Phase 6 scope.

## [Unreleased] — Phase 1 validation gate closed; OCCT version locked in

### Decided
- **Phase 1 validation gate: closed.** Adam confirmed the on-device manual
  test — built, installed, launched, and exported STEP/STL on a physical
  device — with export producing a file as the accepted bar for now
  ("the fact that it exports is all I care about atm"). Two threads stay
  explicitly open, not resolved: opening the exported `.step` in FreeCAD/
  Fusion 360 to check fidelity (deferred, Adam will check later), and the
  same physical test specifically on an iPad (only iPhone tested so far;
  not blocking, since iPad/iPhone share the validated binary and code
  paths). Phase 2 is unblocked.
- **OCCT version pin: locked in.** `V8_0_1` confirmed by Adam, no longer
  just a default. A future version bump is a deliberate, scoped decision —
  it needs re-validating the toolkit-name/API deviations already logged
  below (Data Exchange toolkit renames, the `BRepPrimAPI_MakeBox` timing
  bug) against whatever version replaces it.
- All three Phase 0 "open decisions" (file extension, app license, OCCT
  version) are now resolved.

## [Unreleased] — Platform target: ship on iOS + iPadOS, shared UI

### Changed
- **Decision:** ship on both iPhone and iPad going forward, sharing one UI
  and one interaction codebase rather than a separate iPhone build.
  `cad-app-design.md` updated: title, target line, §1 Goals, new §7.6
  ("Devices without a Pencil"), §11 risks (two new rows), §15 open question
  #7 (minimum supported iPhone, left open on purpose). `ROADMAP.md` gained a
  "Platform target" section explaining the decision and folded the
  finger-only interaction fallback into Phase 4 as required scope, not a
  deferred nice-to-have. iPad + Pencil remains the primary, flagship
  experience and the formal §1 success-criterion gate (Phase 7); iPhone is a
  secondary parity check.
- `project.yml`: `TARGETED_DEVICE_FAMILY` is now `"1,2"` permanently (was
  `"2"`, iPad-only). Landscape-only orientation now applies via a single
  non-suffixed `INFOPLIST_KEY_UISupportedInterfaceOrientations` — tried
  idiom-suffixed keys (`~ipad`/`~iphone`) first, but `GENERATE_INFOPLIST_FILE`
  silently dropped them (verified via `plutil` on the built Info.plist: no
  orientation key at all showed up). A single key is correct here anyway
  since both idioms want the same restriction.

### Verified
- Builds successfully for both an iPad and an iPhone simulator with the
  widened device family.
- Landscape-only restriction actually takes effect on iPhone: confirmed by
  screenshot showing the app's UI rotated into landscape within the
  simulator's (unrotated) portrait hardware framebuffer — the rotated text
  labels are the proof, not a rendering bug.
- Same `ContentView`/`MetalView` code renders sensibly at iPhone dimensions
  with no per-idiom UI branching, per the "keep the UI the same" intent.

## [Unreleased] — Phase 1: on-device smoke test on Adam's iPhone

### Added
- `project.yml`: `CODE_SIGN_STYLE: Automatic` + `DEVELOPMENT_TEAM: S2S63V4EZ9`,
  needed for any physical-device build (iPad included) going forward.

### Verified
- Built, installed, and launched successfully on Adam's iPhone (a physical
  device, connected over Wi-Fi via `devicectl`) — confirmed the process
  stays running post-launch (no immediate crash). This was a one-off
  temporary widen of `TARGETED_DEVICE_FAMILY` to `"1,2"` for the test build
  only; the committed `project.yml` stays iPad-only (`"2"`) per
  cad-app-design.md's target. Real iPad hardware still hasn't been tested —
  this only confirms the OCCT xcframework's device (arm64, non-simulator)
  slice links and runs correctly on real hardware, which iPad and iPhone
  share, and rules out any code-signing/provisioning problems for physical
  deployment going forward.

## [Unreleased] — Phase 1: Tracer bullet (implemented, pending on-device validation)

### Added
- `Vendor/build-occt.sh`: builds OCCT for macOS arm64 (native) + iOS device
  arm64 + iOS simulator arm64, each trimmed to the toolkits in
  cad-app-design.md §4.1, merged into one `libOCCTKernel.a` per platform and
  packaged as `Vendor/OCCT.xcframework` (gitignored build output; the script
  is the checked-in artifact per §4.2).
- `Packages/CadKernel`: local SwiftPM package.
  - `COCCTBridge` (C/Objective-C++ target): `KernelBridge.h`/`.mm` — the
    hand-written C API from §4.3 (`k_make_box`, `k_fillet_all_edges`,
    `k_tessellate`, `k_export_step`, `k_export_stl`, `k_release_shape`),
    linked against the OCCT xcframework as a binaryTarget.
  - `CadKernel` (Swift target): `Shape`, `Mesh`, `KernelError` wrapping the C
    API; `Document`/`Node`/`Operation` (Phase 1 scope: box + fillet only);
    `Evaluator` (straight re-evaluate, no memoization yet).
  - `CadKernelTests`: 7 tests, all passing headlessly via `swift test` on
    macOS — document JSON round-trip, box→fillet→tessellate→STEP/STL export,
    and an excessive-fillet-radius failure case. This is the automated half
    of the design doc's M1 go/no-go gate.
- `App/CadApp`: SwiftUI app target (iPad-only). Metal renderer
  (tessellate→`MTLBuffer`→draw, flat shading via screen-space derivatives,
  finger-only turntable camera per §7.1), `ContentView` with typed numeric
  fields for box size and fillet radius (§7.5), STEP/STL export via the
  system share sheet.
- `project.yml` (xcodegen spec, source of truth for the generated
  `CadApp.xcodeproj`, which is gitignored) and `README.md` with build steps.

### Verified
- Full app builds and runs on an iPad Pro 11" (M4) simulator: a filleted
  40×30×20mm box renders correctly via the real OCCT→Metal pipeline, with
  working typed parameter fields.
- `swift test` in `Packages/CadKernel`: 7/7 passing, headless, no
  device/simulator/CI needed.

### Notes / deviations from the design doc found while building
- OCCT 8.x (pinned version `V8_0_1`) renamed the Data Exchange toolkits
  §4.1's table lists under 7.x names —
  `TKSTEPBase`/`TKSTEP`/`TKSTEPAttr`/`TKSTEP209`/`TKSTL` collapsed into
  `TKDE` + `TKDESTEP`/`TKDESTL`. `TKXSBase` unchanged.
  `Vendor/build-occt.sh` uses the current names.
- `BRepPrimAPI_MakeBox`'s constructor doesn't build the shape —
  `Done()`/`IsDone()` isn't set until `.Build()` runs. Caught by
  `CadKernelTests`, not by inspection; exactly the failure mode §4.4's
  "every kernel call is a fallible transaction" discipline exists for.
- `typedef struct KShape KShape;` (an intentionally-opaque C struct) imports
  into Swift as `OpaquePointer`, not `UnsafeMutablePointer<KShape>` — same
  convention as `sqlite3*`. `KShape` itself isn't a nameable Swift type.
- Xcode 26's Metal compiler is a separately-downloaded component
  (`xcodebuild -downloadComponent MetalToolchain`, ~690MB) — not bundled by
  default.
- OCCT's own build system degrades gracefully when a module is disabled
  (e.g. `TKXCAF` is silently skipped when `ApplicationFramework` is off,
  rather than a hard configure error) — the trimmed-module build worked on
  the first real attempt, which was the main source of budgeted risk in
  §4.2's "budget a full week."

### Not yet done
- On-device validation (ROADMAP.md's Phase 1 validation gate, manual half):
  running on a physical iPad, and opening the exported `.step` in FreeCAD or
  Fusion 360 to confirm selectable faces and measurable geometry. This
  environment has neither a physical iPad nor CAD software installed.
- Touch-testing the camera gestures (orbit/pan/zoom) on a physical device —
  wired and confirmed *not to crash* in the simulator, but simulator mouse
  input doesn't exercise real multi-touch.

## [Unreleased] — Phase 0: Repo & toolchain bootstrap

### Added
- Initialized this directory as a git repository, no remote.
- `.gitignore` for Xcode/SwiftPM/CMake build output and `.xcframework`
  artifacts (build outputs are never committed — only the build script that
  produces them, per the design doc §4.2).
- Vendored OCCT as a git submodule at `Vendor/OCCT`, pinned to release tag
  `V8_0_1` on a local branch `ipad-build`, so any iOS-build patches we make
  are tracked and publishable (required by LGPL-2.1, §13 of the design doc).
- `ROADMAP.md`: validated `cad-app-design.md` and sequenced it into phases,
  restructuring the design doc's M0–M7 milestones (bottom-up, full-layer
  build) into a Phase 1 tracer bullet (thin end-to-end slice: OCCT build → C
  bridge → minimal document model → minimal Metal renderer → minimal SwiftUI
  shell → STEP/STL export) validated on-device before the remaining phases
  build out sketching, full operations, failure UX, and renderer polish in
  depth.
- This changelog.

### Decided
- Document file extension: `.icad`. Full UTI registration (Info.plist
  exported type, icon, `conforms-to`, `UIDocumentBrowserViewController`
  document types) stays deferred to Phase 6; only the extension string was
  needed now, for Phase 1's document JSON round-trip tests.
- App license: Apache-2.0 (`LICENSE` added at repo root). Chosen over LGPL
  for the app's own code — LGPL's relink/reverse-engineering obligations
  are meant for libraries and add nothing here, since planegcs's
  plain-LGPL obligation is already satisfied by publishing full app source
  regardless of that source's own license.

### Notes
- One open decision still flagged for review: OCCT version pin
  confirmation (`V8_0_1`). See "Open decisions" at the bottom of
  `ROADMAP.md`.
