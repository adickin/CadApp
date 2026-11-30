# CadApp

iPadOS Pencil-first CAD app. See [`cad-app-design.md`](./cad-app-design.md) for
the design/spec and [`ROADMAP.md`](./ROADMAP.md) for the build sequence.

## Building

Requires Xcode (with the Metal Toolchain component --
`xcodebuild -downloadComponent MetalToolchain` if you haven't already),
[xcodegen](https://github.com/yonaskolb/XcodeGen), CMake, and Ninja.

```sh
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

## Tests

Three tiers, fastest first (see `TESTING.md`):

```sh
scripts/test.sh kernel        # CadKernel, headless on macOS (~1 s)
scripts/test.sh app           # the app in-process: AppModel, real views and pick buffer (~1.5 min)
scripts/test.sh ui            # XCUITest: layout and real gestures only (~10 min)
scripts/test.sh selection     # kernel + app tests for one area (also sketch, tools)
```

## Status (2026-10-25)

The kernel, document model, renderer, sketching and operations are in, and
so is the whole touch-first UI from the UI design doc (phases U1-U11):
select-then-act with a Smart menu, drag handles for every number, a Move
gizmo with rotation and copy, a full set of sketch tools and constraints,
command search and hotkeys, selection filters and box select, mirror,
pattern, shell, offset face, folders, section and saved views -- plus the
U12 follow-ups (Replace Face, glyph snapping and a draggable pivot, Extend,
live projection, real section caps, references that follow their geometry,
nested folders, remappable hotkeys). None of the U-phases is confirmed on a
device yet -- that's the next step (Phase D in [`ROADMAP.md`](./ROADMAP.md)),
followed by files and export polish (Phase 6) and the v1 acceptance test
(Phase 7).
[`CHANGELOG.md`](./CHANGELOG.md) has what changed, phase by phase.

