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
