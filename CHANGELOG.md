# Changelog

All notable changes to this project are recorded here, newest first. Loosely
follows [Keep a Changelog](https://keepachangelog.com/); grouped by roadmap
phase (see `ROADMAP.md`) rather than by release, since this project doesn't
have releases yet.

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
