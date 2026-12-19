# CadApp

A touch- and Pencil-first CAD app for iPad and iPhone, for designing parts to
3D-print. It's a real solid modeller, built on [OpenCASCADE](https://dev.opencascade.org/)
with the [planegcs](https://github.com/Salusoft89/planegcs) sketch solver, and
designed around fingers and an Apple Pencil instead of a mouse and keyboard.
You select something, and the app offers what you can do with it.

![A part on iPad: a groove cut across a block, its ends exactly on the block's edges, and two counterbored holes](docs/images/ipad-part.jpg)

## What it does

- **Sketch** on a plane or on any flat face of a part. Draw lines, rectangles, circles, arcs, polygons, slots, points and text.
  - Constrain the sketch: horizontal, vertical, parallel, perpendicular, collinear, coincident, tangent, equal, concentric, centre and line up.
  - Size it with dimensions you can type or drag.
  - Edit it with trim, extend, offset, mirror and construction lines.
  - A sketch on a face brings that face's edges in, so you can dimension and constrain to the part.
- **Build solids**: extrude and revolve sketch shapes, which join onto the part, cut it or make a new body. Boxes, cylinders and planes are one tap each.
- **Modify** with Push/Pull on a face, fillet and chamfer, shell, holes (plain, counterbored, countersunk, sized M2.5 to M6), Split (to print a part in halves), Replace Face, Combine, Mirror and Pattern.
- **Arrange**: a Move gizmo with arrows and rotation rings, copies, folders, and hide and show.
- **History**: every step can be changed later, and the part rebuilds. Undo and redo cover everything.
- **Measure**: distances, a body's volume, surface area and mass (by material), and the gap or overlap between two bodies. There's also a section view.
- **Export** to STL, 3MF and OBJ for slicers, and to STEP for other CAD apps.

| Sketching on a face | Hole |
|---|---|
| ![A sketch on a block's top face: a rectangle's end and the block's edge selected, the Smart menu offering Collinear](docs/images/ipad-sketch.jpg) | ![The Hole tool: an M3 countersunk hole, with its panel](docs/images/ipad-hole.jpg) |
| **Move** | **Measure** |
| ![The Move gizmo: arrows and rotation rings on a block](docs/images/ipad-move.jpg) | ![Measure on a filleted block: volume, surface and mass in PLA](docs/images/ipad-measure.jpg) |

It's the same app on iPhone, laid out for the smaller screen:

![A sketch on iPhone, in landscape](docs/images/iphone-sketch.jpg)

## Using it

### Getting around

| | Pencil draws, fingers navigate | Fingers draw |
|---|---|---|
| Orbit | One-finger drag | One-finger drag (two-finger twist while drawing) |
| Pan / zoom | Two-finger drag / pinch | Two-finger drag / pinch |
| Select | Tap with either | Tap |
| Draw | Pencil | One finger, once a sketch tool is armed |
| Box select | Pencil drag | Press, hold, then drag |
| Look straight at a face | Double-tap it with a finger | Double-tap it |

On **Automatic** (the default), fingers draw until the app sees an Apple Pencil,
and then the Pencil draws. You can pick either one in settings (the menu at the top left). The view controls in the
bottom corner switch between perspective and orthographic, offer standard views
(top, front, right…), and go back Home.

### Select, then act

Tap something (a face, an edge, a body, or a line or region in a sketch), and
the **Smart menu** offers the tools that work on it, most used first. "More"
holds the rest. A tool's panel has its numbers, and most numbers also have an
arrow on the model you can drag. Holding a tool shows what it does.

The rail on the left holds the tools for creating things. The magnifier at the top
searches every command by name. On a keyboard, every tool has a shortcut, and
you can change them.

**Pencil:** hold the Pencil tip still for half a second to open the Smart menu
right there. Double-tap the Pencil to swap back to the last pen you used.

### A first part: a block with a groove

1. **Box** from the rail makes a 40 × 30 × 20 mm box. Type new sizes into its
   panel or drag its arrows, then tap ✓.
2. Tap the box's top face, then **Sketch**. The face's edges come into the
   sketch as fixed reference lines.
3. Draw a **rectangle** across the face.
4. Tap the rectangle's near side, then the face's front edge, and pick
   **Collinear**. The rectangle slides onto the edge. Do the same with its far side and
   the back edge, so the groove runs exactly edge to edge. Tap a side and
   type a length to set its width.
5. Tap inside the rectangle, then **Extrude**. Drag the arrow into the block (or
   pick Cut and type 8), and the groove is cut.
6. Tap the top face where a screw should go, then **Hole**. Pick M3 and
   Counterbore.
7. **Export** (the share button at the top) to 3MF or STL for your slicer.

Every step stays in **History** (sidebar, top right). Tap a step to change it,
and the part rebuilds.

### Projects

Projects save automatically. The menu at the top left lists them, and makes,
renames, duplicates and deletes them.

## Building

Requires Xcode (with the Metal Toolchain component:
`xcodebuild -downloadComponent MetalToolchain` if you haven't already),
[xcodegen](https://github.com/yonaskolb/XcodeGen), CMake, and Ninja.

```sh
# 0. OCCT, planegcs and Eigen are git submodules.
git clone --recursive https://github.com/adickin/CadApp.git   # or: git submodule update --init

# 1. Build OCCT (arm64 macOS + iOS device + iOS simulator) and package it as
#    an xcframework. Slow the first time (~10-15 min per platform); safe to
#    re-run, and you can build a single platform with e.g.
#    `Vendor/build-occt.sh macos-arm64`.
Vendor/build-occt.sh all

# 2. Generate the Xcode project from project.yml (the source of truth --
#    CadApp.xcodeproj itself is gitignored, regenerate after pulling changes
#    to project.yml).
xcodegen generate

# 3. Open it.
open CadApp.xcodeproj
```

The code is in three parts:

- **`Packages/CadKernel`**: geometry and the document, headless (it builds and tests on macOS). It holds the OCCT and planegcs bridges, the operations and their evaluation, sketches and the solver, and the tool registry.
- **`App/CadApp`**: the SwiftUI app. `AppModel` holds the state, a Metal renderer and pick buffer draw the model, and the views are SwiftUI.
- **`Vendor`**: the C++ libraries and their build scripts.

## Tests

Three tiers, fastest first (see [`TESTING.md`](./TESTING.md)):

```sh
scripts/test.sh kernel        # CadKernel, headless on macOS (~1 s)
scripts/test.sh app           # the app in-process: AppModel, real views and pick buffer (~1.5 min)
scripts/test.sh ui            # XCUITest: layout and real gestures only (~5 min)
scripts/test.sh selection     # kernel + app tests for one area (also sketch, tools)
```

The pictures in this README are made by driving the real app on an iPhone and an iPad
simulator. Run `scripts/readme-screenshots.sh` to make them again after the UI changes.

## More

- [`cad-app-design.md`](./cad-app-design.md): the design and spec.
- [`ROADMAP.md`](./ROADMAP.md): the build sequence, phase by phase.
- [`CHANGELOG.md`](./CHANGELOG.md): what changed, and why.

## License

[Apache 2.0](./LICENSE).
