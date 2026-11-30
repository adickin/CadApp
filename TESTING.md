# Testing CadApp

Three tiers. Write a test in the fastest one that can show the behaviour.

| Tier | Where | Runs | What goes here |
|---|---|---|---|
| Kernel | `Packages/CadKernel/Tests` | `swift test`, macOS, ~1 s | Geometry, solving, naming, evaluation: anything with no app state. |
| App | `AppTests/` (target `CadAppTests`) | simulator, in-process, ~1 s a test | Anything the app *does*: selection, tools, sketching, history. |
| UI | `UITests/` (target `CadAppUITests`) | simulator, XCUITest, ~30 s a test | Only what needs the real screen: layout, real gestures and recognizers, SwiftUI controls (numpad, text field, drop-downs, search, hotkeys). |

```sh
scripts/test.sh kernel [Filter]
scripts/test.sh app [Class[/test]]...
scripts/test.sh ui [Class[/test]]...
scripts/test.sh selection | sketch | tools    # kernel + app tests for one area
scripts/test.sh all
```

## The app tier (`AppTests/`)

`AppHarness` hosts the real `ContentView` around a fresh `AppModel` (an empty
project in a temporary folder) in a landscape window the size of the
iPhone 17 Pro screen, inside the app's own process. It renders with the real
`Renderer`, so:

- a tap reads the real pick buffer and goes through `MetalView.Coordinator`
  exactly as a finger's does: edge reach, double-tap spread, and the
  raw-stream-or-recognizer routing (`rawStreamClaims`);
- a stroke goes through the same raw-touch entry points
  (`sketchTouchBegan/Moved/Ended(at:)`);
- places on the model are world points projected with the real camera
  (`app.screen(20, 15, 20)` is the top of the default box), so a moved panel
  or a reframed view doesn't break a test.

Tools are run the way their buttons run them (`app.use(.fillet)`,
`app.done()`, `model.setDragHandleValue(...)`), and tests check the model --
`app.selected` (the selection bar's text), `app.history`, `app.bodyNames`,
`app.constraintTitles` -- not text on screen.

`app.settle()` waits until the model has evaluated and meshed, the camera has
landed, and two pick-buffer frames drawn after that have come back from the
GPU. Every tap and drag settles before and after, so there are no `sleep`s.

The app shows an empty window while it hosts these tests
(`CadAppApp.hostingAppTests`), so a run never touches real projects.

### What it doesn't cover

- SwiftUI hit-testing: a tap in the harness always reaches the canvas, even
  where a dimension label or an arrow sits on top of it. Label taps, arrow
  drags and the Smart menu grip are UI tests.
- UIKit's own gesture recognition (that a press-and-drag orbits rather than
  draws in Touch + Pen): UI tests.

## Rules that save time

- One test run per simulator at a time; two on one device collide. A second
  simulator (`xcrun simctl create "CadApp AppTests" "iPhone 17 Pro"`) can run
  the app tests while UI tests run on the first, at some cost in UI-test
  timing.
- Prove a bug fix's test fails on the old code (stash the fix, run, restore).
- Sketch solving isn't deterministic across launches (HANDOFF 6.4.4): when a
  constraint can be met by moving either of two things, measure the result
  rather than assuming which one moved.
