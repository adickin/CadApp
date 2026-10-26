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

The `CadKernel` Swift package (`Packages/CadKernel`) builds and tests
headlessly on macOS with no device/simulator needed:

```sh
cd Packages/CadKernel && swift test
```

UI tests drive the real app in the simulator (about 17-35 minutes for all 49):

```sh
xcodegen generate
xcodebuild test -project CadApp.xcodeproj -scheme CadApp \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:CadAppUITests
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

