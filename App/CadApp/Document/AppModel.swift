import Foundation
import simd
import CadKernel

/// Which sketch pen (if any) is armed -- `.none` is Select. Since ROADMAP.md
/// Phase U1 this is a view of `InteractionMachine.drawTool`, not state of its
/// own; what a touch *does* with it is `IntentMapper`'s call (per input
/// preset), not this enum's.
enum ToolMode: Equatable {
    case none
    case line
    case rectangle
    case circle
    // ROADMAP.md Phase U9.
    case arc
    case arcCenter
    case polygon
    case slot
    case point
    case trim
    // ROADMAP.md Phase U12.
    case extend
    // ROADMAP.md U13: a tap places text.
    case text

    init(_ tool: SketchDrawTool?) {
        switch tool {
        case nil: self = .none
        case .line?: self = .line
        case .rectangle?: self = .rectangle
        case .circle?: self = .circle
        case .arc?: self = .arc
        case .arcCenter?: self = .arcCenter
        case .polygon?: self = .polygon
        case .slot?: self = .slot
        case .point?: self = .point
        case .trim?: self = .trim
        case .extend?: self = .extend
        case .text?: self = .text
        }
    }

    var drawTool: SketchDrawTool? {
        switch self {
        case .none: return nil
        case .line: return .line
        case .rectangle: return .rectangle
        case .circle: return .circle
        case .arc: return .arc
        case .arcCenter: return .arcCenter
        case .polygon: return .polygon
        case .slot: return .slot
        case .point: return .point
        case .trim: return .trim
        case .extend: return .extend
        case .text: return .text
        }
    }
}

/// A drag glyph's drag in flight (ROADMAP.md U12): the value its anchor
/// stands for, the face anchor and arrow when it began -- snapping measures from these -- and the scale from
/// value to the anchor's travel (1/2 for a symmetric extrusion's far end).
struct GlyphDragState {
    let start: Double
    let anchor: SIMD3<Float>
    let axis: SIMD3<Float>
    let scale: Double
    let targets: [Point3]
}

/// ROADMAP.md Phase 5: which primitive "Add Body" appends.
enum PrimitiveKind: Equatable {
    case box
    case cylinder
}

/// Whether the active sketch's profile becomes an extrude or a revolve
/// feature on commit.
enum SketchOpMode: Equatable {
    case extrude
    case revolve
}

enum FilletChamferKind: Equatable {
    case fillet
    case chamfer
}

/// What an extrude/revolve of a sketch region turns into (ROADMAP.md Phase
/// 6b). `.newBody` is Phase 6a's behavior, kept as the default: the solid is
/// staged, and the user decides later how (or whether) to combine it.
/// `.join`/`.cut` do the boolean in the same action -- the natural thing to
/// want once you can sketch on a face, where "draw a pocket, extrude it into
/// the material, subtract" is three steps for one intent. They append the
/// extrude and the boolean together, so undo takes back the whole gesture.
enum ExtrudeResult: Equatable {
    /// ROADMAP.md Phase U5 (UI design doc SS6: "dragging inward cuts and
    /// dragging outward adds"): on a body's face, out joins and in cuts; on a
    /// plane, a new body either way. The default.
    case auto
    case newBody
    case join
    case cut

    var booleanOp: BooleanOp? {
        switch self {
        case .auto, .newBody: return nil
        case .join: return .union
        case .cut: return .subtract
        }
    }

    /// What `.auto` means for an extrusion going `outward` (along the sketch
    /// plane's normal) from a plane that is or isn't a body's face.
    func resolved(outward: Bool, onFace: Bool) -> ExtrudeResult {
        guard self == .auto else { return self }
        return onFace ? (outward ? .join : .cut) : .newBody
    }
}

/// What a Select-mode touch-down grabbed (ROADMAP.md Phase 5e/5g) -- a
/// sketch point (drag to move it, per Phase 5e) or a line entity's
/// dimension (drag to offset it away from the line, per Phase 5g).
/// `MetalView.Coordinator.grabbableTarget(at:in:)` decides which, if
/// either, a given touch found.
enum SketchGrabTarget: Equatable {
    case point(SketchPointID)
    case dimension(SketchEntityID)
    /// The body of whatever is currently selected (a line, circle, or a whole
    /// closed shape) -- drag to move it.
    case selection
}

/// A line entity's current dimension-line endpoints in local sketch-plane
/// coordinates -- `a`/`b` themselves when its `dimensionPlacements` entry
/// has a 0 perpendicular offset (inline, the default), else offset
/// perpendicular by that amount. Used by `MetalView.Coordinator`'s grab
/// hit-test (`activeDimensionLinePositions`).
struct DimensionLineSegment {
    let a: Point2
    let b: Point2
}

/// Where a line entity's dimension currently sits relative to the line it
/// measures (ROADMAP.md Phase 5g, widened Phase 5i) -- a dragged dimension
/// moves in two independent ways, so both components come out of the one
/// drag: `perpendicular` slides the whole annotation (line, arrows, label)
/// off the geometry for readability, while `alongFraction` slides *just the
/// number* between the two arrowheads, which is what "move the label around
/// inside the line" means. `.inline` (perpendicular 0, centred) is the
/// default for every dimension that has never been dragged.
struct DimensionPlacement: Equatable {
    /// Signed distance (mm, sketch-plane) along the line's left normal.
    var perpendicular: Double
    /// 0...1 along `a`->`b`; 0.5 is the midpoint, the classic centred number.
    var alongFraction: Double

    static let inline = DimensionPlacement(perpendicular: 0, alongFraction: 0.5)
}

/// A sketch entity's current length/radius, positioned in world space for
/// `Renderer.project(_:viewSize:)` to place as an always-visible, tappable
/// on-screen label (ROADMAP.md Phase 5b) -- computed by `AppModel`, fed
/// through `MetalView`/`Renderer` unchanged, projected to screen space every
/// frame in `Renderer.draw(in:)` alongside the existing `onDistanceChanged`
/// hook.
struct SketchDimensionLabel: Equatable {
    let id: SketchEntityID
    let text: String
    let worldPosition: SIMD3<Float>
    /// A dimension the user set: it drives the geometry.
    var driving = true
    /// Driving, or on the selection: drawn at full strength. The rest -- a
    /// line's or circle's current size, shown so it can be tapped -- are
    /// faint (ROADMAP.md U13).
    var emphasized = true
}

/// A constraint's glyph beside the geometry (ROADMAP.md Phase U4), world
/// space. `faint` while it's only inferred, mid-stroke; then `constraint` is nil.
struct SketchGlyph: Identifiable, Equatable {
    let id: String
    let constraint: SketchConstraintID?
    let symbol: String
    let worldPosition: SIMD3<Float>
    let faint: Bool
    /// Fought the last refused edit (HANDOFF 6.6.2): drawn red.
    var conflicting = false
}

/// cad-app-design.md SS3.4's `EdgeFilter.all` (today's only mode through
/// Phase 4) vs `.nearPoint` driven by an actual viewport edge pick (Phase 5).
enum EdgeSelectionMode: Equatable {
    case all
    case tapToSelect
}

/// App state over one `Document` (CadKernel), the sole source of truth.
///
/// ROADMAP.md Phase U6: the document is N first-class bodies (see
/// `CadKernel/Bodies.swift`). Before U6 this class kept three hand-built
/// lists -- the tip's feature chain, "staged" bodies, and "consumed" ones --
/// rebuilt them by elimination after every undo, and gave the tip privileges
/// no other body had (fillet, join, export, move-after-merge). Now it edits
/// `doc` directly through the kernel's body operations, and every body is
/// treated alike.
@MainActor
final class AppModel: ObservableObject {
    /// The working document. Every structural edit mutates this and then
    /// calls `reevaluate()`, which commits it as one undo step; a drag
    /// mutates it repeatedly inside one coalescing run.
    @Published var doc: Document { didSet { docRevision &+= 1 } }
    /// Bumped on every change to `doc` (what per-document caches key on).
    private(set) var docRevision = 0
    private var regionBuiltCache: (key: RegionBuiltKey, built: Bool)?

    /// Every live body, in display order.
    var bodies: [BodySummary] { doc.bodies }

    /// ROADMAP.md Phase U1: the one selection every tool reads, and what the
    /// user is in the middle of. See `AppModel+Selection.swift`.
    @Published var selection = Selection() {
        didSet { if selection != oldValue { selectionDidChange(from: oldValue) } }
    }
    @Published var interaction = InteractionMachine() {
        didSet { if interaction != oldValue { interactionDidChange(from: oldValue) } }
    }
    /// Input preset (UI design doc SS2; ROADMAP.md deviation 1), persisted.
    @Published var inputPresetSetting: InputPresetSetting = AppModel.storedPresetSetting {
        didSet { UserDefaults.standard.set(inputPresetSetting.rawValue, forKey: "inputPreset") }
    }
    @Published var pencilSeen = UserDefaults.standard.bool(forKey: "pencilSeen")
    /// A one-off message under the top bar that isn't an error -- the Pencil
    /// taking over drawing (U13). Shown in a sketch too, unlike
    /// `sketchErrorMessage`'s toast.
    @Published var notice: String?
    /// The unit lengths show and are typed in (round 3; documents stay in
    /// millimetres). Changing it redraws every label and readout.
    @Published var lengthUnit: LengthUnit = .current {
        didSet {
            guard lengthUnit != oldValue else { return }
            UserDefaults.standard.set(lengthUnit.rawValue, forKey: LengthUnit.defaultsKey)
            textContourCache.removeAll()
            updateSketchRenderGeometry()
        }
    }
    /// The Settings sheet (U13: input and panel options moved off the app
    /// menu). `-openSettings` opens it at launch, for UI tests.
    @Published var settingsOpen = ProcessInfo.processInfo.arguments.contains("-openSettings")
    var inputPreset: InputPreset { inputPresetSetting.resolved(pencilSeen: pencilSeen) }
    /// How often each tool has been used -- the registry's ranking input.
    var toolUsage: [ToolID: Int] = AppModel.storedToolUsage
    /// The History step whose settings are open in the tool panel (U7).
    @Published var editingStepID: NodeID?
    /// History shows only the selected body's steps, the rest folded (U7 ⚠).
    @Published var historyFilterOn = UserDefaults.standard.bool(forKey: "historyFilter") {
        didSet { UserDefaults.standard.set(historyFilterOn, forKey: "historyFilter") }
    }
    // Phase U11 -- see AppModel+Modify.swift.

    @Published var mirrorPlane: MirrorPlane = .yz { didSet { if mirrorPlane != oldValue { refreshMirrorSession() } } }
    @Published var mirrorKeepOriginal = true { didSet { if mirrorKeepOriginal != oldValue { refreshMirrorSession() } } }
    /// The Mirror step this session made, kept in step with its settings (U13:
    /// Mirror previews live, like Pattern).
    var mirrorSessionNode: NodeID?
    /// Combine (U13: Union / Subtract / Intersect as one tool): which boolean,
    /// and the steps it made -- re-made in place when the choice changes.
    @Published var combineOp: BooleanOp = .union { didSet { if combineOp != oldValue { refreshCombineSession() } } }
    var combineSessionNodes: [NodeID] = []
    @Published var patternKind: PatternKind = .linear { didSet { if patternKind != oldValue { refreshPatternSession() } } }
    @Published var patternCount = 3 { didSet { if patternCount != oldValue { refreshPatternSession() } } }
    @Published var patternSpacing: Double = 20 { didSet { if patternSpacing != oldValue { refreshPatternSession() } } }
    @Published var patternAngle: Double = 360 { didSet { if patternAngle != oldValue { refreshPatternSession() } } }
    @Published var patternAxis = 0 {
        didSet {
            guard patternAxis != oldValue else { return }
            patternAxisPick = nil
            refreshPatternSession()
        }
    }
    /// A circular pattern's picked axis (U12); nil: the world axis `patternAxis`.
    @Published var patternAxisPick: PatternAxisPick?
    /// Replace Face moves the second face picked onto the first (U12).
    @Published var replaceFaceSwapped = false
    /// The Pattern / Shell / Offset Face step this tool session made, updated
    /// in place while the tool stays open on it.
    var patternSessionNode: NodeID?
    var shellSessionNode: NodeID?
    @Published var shellThickness: Double = 1
    /// Split (HANDOFF 6.6.5): which axis it cuts across, how far from the
    /// body's middle, or the face tapped for it.
    @Published var splitAxis = 2
    @Published var splitOffset: Double = 0
    @Published var splitPickedPlane: SplitPlane?
    /// Hole (HANDOFF 6.6.7): the hole the tool makes, and the screw size
    /// it was picked from ("Custom" once a size is typed).
    @Published var holeSpec = HoleSpec.metric("M3", head: .plain)! { didSet { if holeSpec != oldValue { refreshHoleSession() } } }
    @Published var holeSize = "M3"
    /// The Hole tool's live step.
    var holeSessionNode: NodeID?
    /// Where the last tap met the flat face it picked, world mm -- a hole
    /// goes where the face was tapped, not at the point naming the face.
    var lastFaceTapPoint: Point3?
    var offsetFaceNode: NodeID?
    /// The section view's cut, nil when off (U11; view state, not the document).
    @Published var section: SectionPlane? {
        didSet { if section != oldValue { refreshSectionCaps() } }
    }
    /// The section's true cut faces (U12), computed off the main thread.
    @Published var sectionCaps: SectionCaps?
    var sectionCapsInFlight = false
    var sectionCapsPending = false
    var sectionCapsGeneration = 0

    // Phase U10 -- see AppModel+Reach.swift.

    /// Command search is open (button, X, or Cmd-K).
    @Published var commandSearchOpen = false
    /// Which kinds of model item a tap may pick (persisted).
    @Published var selectionFilter: SelectionFilter = AppModel.storedSelectionFilter {
        didSet {
            if let data = try? JSONEncoder().encode(selectionFilter) { UserDefaults.standard.set(data, forKey: "selectionFilter") }
        }
    }

    /// The user's own tool keys (U12, UI design doc SS12: "remappable").
    @Published var hotkeyMap: HotkeyMap = AppModel.storedHotkeyMap {
        didSet {
            if let data = try? JSONEncoder().encode(hotkeyMap) { UserDefaults.standard.set(data, forKey: "hotkeys") }
        }
    }
    /// `-openHotkeyEditor` opens it at launch, for UI tests (the app menu's
    /// items time out under XCUITest).
    @Published var hotkeyEditorOpen = ProcessInfo.processInfo.arguments.contains("-openHotkeyEditor")

    static var storedHotkeyMap: HotkeyMap {
        guard !ProcessInfo.processInfo.arguments.contains("-freshSettings"),
              let data = UserDefaults.standard.data(forKey: "hotkeys"),
              let map = try? JSONDecoder().decode(HotkeyMap.self, from: data) else { return .defaults }
        return map
    }

    static var storedSelectionFilter: SelectionFilter {
        guard !ProcessInfo.processInfo.arguments.contains("-freshSettings"),
              let data = UserDefaults.standard.data(forKey: "selectionFilter"),
              let filter = try? JSONDecoder().decode(SelectionFilter.self, from: data) else { return .all }
        return filter
    }

    // Phase U9 sketch tools -- see AppModel+SketchTools.swift.

    /// An arc's first stroke, waiting for the touch that gives its third point.
    var pendingArc: PendingArc? {
        didSet { if pendingArc == nil, oldValue != nil { updateSketchRenderGeometry() } }
    }
    /// The Offset just made, while its distance can still change.
    var offsetSession: OffsetSession?
    @Published var polygonSides = 6
    /// The Slot pen's width, mm (HANDOFF 6.6.12).
    @Published var slotWidth: Double = 6
    /// The Rectangle tool draws from its centre out (round 4) -- the centre
    /// snaps to a circle's centre, and the rectangle stays centred on it.
    @Published var rectangleFromCentre = false
    @Published var polygonCircumscribed = false
    @Published var sketchOffsetDistance: Double = 2
    /// Digits typed while a line or circle is being drawn (⚠ prototype).
    @Published var typedStrokeLength: String?
    /// The latest point of the stroke in progress, raw (before snapping).
    var lastStrokePoint: Point2?

    /// A glyph drag in flight (U5): the document it re-applies from, the
    /// region extrusion it has made so far, and that sketch's id.
    var dragSnapshot: Document?
    var regionDragTool: NodeID?
    var regionDragSketchID: SketchID?
    /// The push/pull step this Push/Pull session made, and on which body.
    var pushPullNode: NodeID?
    var pushPullSessionBody: NodeID?
    /// The document as it was when the tool panel's subject opened -- a tool,
    /// an extrusion's editor or a History step. The panel's ✕ goes back to it
    /// (U13: one way to finish, one way to back out, for every tool).
    var panelStartDoc: Document?
    /// The last model tap's item and when -- so a double-tap's second tap
    /// doesn't take out what its first put in (`tapSelect`).
    var lastTapAdded: (item: SelectionItem, time: Date)?
    /// The arc form the Arc tool arms (U13: Arc and Centre Arc are one tool).
    @Published var arcForm: ToolMode = .arc
    /// The grid's spacing for the camera as it is (U13), shown beside the
    /// units -- the same step drags snap to.
    @Published var gridStep: Double = 10
    // Phase U8 sessions -- see AppModel+Handles.swift and AppModel+Move.swift.

    /// The Box/Cylinder tool's live body: in `doc` but not in the undo history
    /// -- Add commits it, ending the tool any other way drops it.
    var primitivePreviewNode: NodeID?
    /// The fillet/chamfer step this Fillet session made (by a radius drag or
    /// Apply), updated in place while the tool stays open on that body.
    var filletSessionNode: NodeID?
    /// Each body's Move pivot (keyed by base), in the body's own unmoved
    /// coordinates, so it travels with the body.
    var movePivots: [NodeID: Point3] = [:]
    /// Move acts on a copy (U8 Copy mode).
    @Published var moveCopyMode = false {
        didSet { if !moveCopyMode { moveCopySession = nil } }
    }
    /// The body this Copy-mode session copied and the copy (both bases), once
    /// it has: further moves in the session move that copy, not another.
    var moveCopySession: (source: NodeID, copy: NodeID)?
    /// The next face or edge tapped sets the Move pivot instead of selecting.
    @Published var pickingMovePivot = false
    /// What a handle drag has snapped to, drawn dotted (U8).
    @Published var snapGuideLines: [[SIMD3<Float>]] = []
    /// The glyph drag in flight (U12): where it started, and what it may snap to.
    var glyphDrag: GlyphDragState?
    /// A Move arrow or ring drag in flight.
    var moveDrag: MoveDragState?

    /// The body a datum-plane sketch's Join/Cut acts on: whatever body was
    /// selected when the sketch opened (the sketch itself clears the selection).
    var sketchTargetBody: NodeID?
    /// Bodies, faces and edges drawn as selected: face-id ranges and edge ids
    /// in the merged mesh (`Renderer.selectionHighlight`).
    @Published var selectionHighlight = SelectionHighlight()
    /// The camera's handle (ROADMAP.md Phase U2): view controls, framing,
    /// and U4's "look at this face".
    let camera = CameraControl()
    /// Whether the last evaluation had anything visible -- `frameFirstModelIfNeeded`.
    var hadVisibleModel = false
    /// The Plane tool's offset from the face or plane it starts from.
    @Published var newPlaneOffset: Double = 10

    @Published var mesh: Mesh? { didSet { meshRevision &+= 1 } }
    /// Bumped whenever `mesh` is replaced -- what per-mesh caches key on.
    private(set) var meshRevision = 0
    /// `pushPullHandle`'s face outline, for one face of one mesh.
    var faceOutlineCache: (meshRevision: Int, faceID: UInt32, outline: [SIMD3<Float>])?
    /// Each drawn body's tessellation at a deflection, by the `Shape` object
    /// it came from (U13). The evaluator hands back the same `Shape` for a
    /// node that didn't change, so only changed bodies are re-meshed -- every
    /// body used to be copied and re-tessellated on every evaluation, i.e.
    /// every frame of a drag on any one of them.
    /// Up to `tessellationLevelsKept` deflection levels per shape (HANDOFF
    /// 6.4.6): zooming in and back out reuses the meshes it made on the way.
    private var tessellationCache: [ObjectIdentifier: (shape: Shape, levels: [(deflection: Double, mesh: Mesh, edges: EdgePolylines)])] = [:]
    private static let tessellationLevelsKept = 3
    @Published var edges: EdgePolylines? { didSet { meshRevision &+= 1 } }
    @Published var canUndo = false
    @Published var canRedo = false

    /// Per-node failure messages/warnings from the last evaluation, keyed by
    /// `FeatureStep.nodeID` -- since evaluating the tip transitively
    /// evaluates every node it depends on, this covers the whole displayed
    /// chain, not just the tip. `evaluationErrors` are hard failures
    /// (`EvaluationError`, SS8.1's "keep the last-good shape, mark the node
    /// failed"); `evaluationDiagnostics` are soft warnings (SS8.1/8.2: a
    /// boolean that needed a coarser fuzzy value, a shape whose tolerance
    /// crossed the warning threshold) -- a node can carry either, both, or
    /// neither.
    @Published var evaluationErrors: [NodeID: String] = [:]
    @Published var evaluationDiagnostics: [NodeID: String] = [:]

    // MARK: - Phase 5: add body / boolean / fillet-chamfer UI state

    @Published var newBoxSize = Vector3(x: 40, y: 30, z: 20) {
        didSet { if newBoxSize != oldValue { updatePrimitivePreview() } }
    }
    @Published var newCylinderDiameter: Double = 10 {
        didSet { if newCylinderDiameter != oldValue { updatePrimitivePreview() } }
    }
    @Published var newCylinderHeight: Double = 20 {
        didSet { if newCylinderHeight != oldValue { updatePrimitivePreview() } }
    }

    @Published var sketchOpMode: SketchOpMode = .extrude

    // MARK: - Editing an existing extrusion (ROADMAP.md Phase 6e)

    /// The extrusion being edited: shows a drag arrow in the view and a
    /// distance/direction editor in the inspector. May be a tip/staged body
    /// or the cutter/joiner of a Join/Cut, which is otherwise hidden.
    @Published var selectedExtrudeID: NodeID?
    /// Typed-distance field's text value, seeded from the selected extrusion.
    @Published var extrudeEditDistance: Double = 10
    @Published var extrudeDistance: Double = 10
    @Published var revolveAngle: Double = 360
    /// Which way an extrude leaves its sketch plane. Only ever `.positive`
    /// before ROADMAP.md Phase 6b, where it became load-bearing: a sketch on
    /// a face extrudes along that face's *outward* normal, so `.positive`
    /// adds a boss and `.negative` drives into the material -- which is what
    /// makes a cut possible at all.
    @Published var extrudeDirection: ExtrudeDirection = .positive
    /// What the extruded solid should *become* (ROADMAP.md Phase 6b).
    /// Choosing `.cut` flips the direction to point into the material, since
    /// that's what "cut" means every time; the user can still override it
    /// afterward for the unusual case.
    @Published var extrudeResult: ExtrudeResult = .auto {
        didSet {
            guard extrudeResult != oldValue else { return }
            extrudeDirection = (extrudeResult == .cut) ? .negative : .positive
        }
    }

    @Published var filletChamferKind: FilletChamferKind = .fillet {
        didSet { if filletChamferKind != oldValue { refreshFilletSession() } }
    }
    @Published var filletChamferValue: Double = 3
    /// Tapped edges are what Fillet rounds; with none, every edge (U13: no
    /// separate "All edges / Tap to select" switch).
    var edgeSelectionMode: EdgeSelectionMode { selection.edges.isEmpty ? .all : .tapToSelect }
    /// The selected edges' midpoints (see `handleTap`) -- become a
    /// `JunctionRef.selection(_:filter: .nearPoint(s)(...))` on
    /// `applyFilletOrChamfer()`, exactly the mechanism `EdgeFilter.nearPoint`'s
    /// own doc comment describes (cad-app-design.md SS3.4).
    var pickedEdgePoints: [Point3] { selection.edges.map(\.point) }

    // MARK: - Phase 4: sketching (+ Phase 5 dimensioning/re-edit)

    /// The armed sketch pen, as `ToolMode` -- see that enum.
    var toolMode: ToolMode {
        get { ToolMode(interaction.drawTool) }
        set {
            let tool = newValue.drawTool
            guard tool != interaction.drawTool else { return }
            // An arc waiting for its third point belongs to the pen that began it.
            pendingArc = nil
            if newValue != .none, newValue != lastArmedTool {
                previousArmedTool = lastArmedTool
                lastArmedTool = newValue
            }
            interaction.send(.armSketchTool(tool))
        }
    }
    /// The last two pens armed, newest first (HANDOFF 6.7: Pencil double-tap swaps them).
    private(set) var lastArmedTool: ToolMode = .none
    private(set) var previousArmedTool: ToolMode = .none

    /// The Pencil's double-tap (Apple Pencil 2's tap on its flat side): in a
    /// sketch, back to the pen used before this one -- draw a line, switch to
    /// Trim, double-tap for Line again (HANDOFF 6.7). With no second pen yet,
    /// Line.
    func pencilDoubleTapped() {
        guard activeSketchIsPresent else { return }
        let target: ToolMode = toolMode == lastArmedTool && lastArmedTool != .none
            ? (previousArmedTool == .none ? .line : previousArmedTool)
            : (lastArmedTool == .none ? .line : lastArmedTool)
        guard target != toolMode else { return }
        toolMode = target
        selection.clear()
    }

    /// Where the Pencil was held still to open the Smart menu (HANDOFF 6.7),
    /// view coordinates -- the menu opens there; nil puts it back at its edge.
    @Published var smartMenuAnchor: CGPoint?

    /// The Pencil held still on the canvas: what's under it is selected (a
    /// tap that would take it out leaves it in), and the Smart menu opens at
    /// the tip -- the stand-in for Pencil Pro's squeeze on Apple Pencil 2.
    func pencilHeld(_ tap: CanvasTap, at location: CGPoint) {
        let before = selection
        handleTap(tap)
        if selection.count < before.count { selection = before }
        smartMenuAnchor = selection.isEmpty ? nil : location
    }
    @Published var sketchErrorMessage: String?
    /// The constraints the last refused edit fought (HANDOFF 6.6.2): their
    /// glyphs and rows show red until an edit goes through.
    @Published var conflictingConstraints: Set<SketchConstraintID> = []
    @Published var sketchPolylines: [[SIMD3<Float>]] = []
    /// The open sketch's letters (U13), apart from its lines: a stroke or a
    /// point drag that doesn't move them doesn't re-send them (HANDOFF 6.2.4).
    @Published var sketchTextPolylines: [[SIMD3<Float>]] = []
    /// The stroke being drawn (its shape, the auto-centre cross) -- the only
    /// sketch geometry that changes on each sample (HANDOFF 6.2.1).
    @Published var sketchPreviewPolylines: [[SIMD3<Float>]] = []
    @Published var sketchDimensionLabels: [SketchDimensionLabel] = []
    /// ROADMAP.md Phase 5d: real dimension lines -- outward arrowheads
    /// inline with each entity itself, alongside the plain strokes in
    /// `sketchPolylines` -- see `dimensionAnnotations`.
    @Published var sketchDimensionLines: [[SIMD3<Float>]] = []
    /// Constraint glyphs: the sketch's own, plus faint inferred ones while
    /// a line is being drawn (ROADMAP.md Phase U4).
    @Published var sketchGlyphs: [SketchGlyph] = []
    /// Every selected sketch region, line, circle and point, world-space,
    /// drawn as a highlight (ROADMAP.md Phase 6a, widened to a multi-
    /// selection in U1) -- so it's obvious what an extrude, Delete or drag
    /// would act on.
    @Published var sketchSelectionOutlines: [[SIMD3<Float>]] = []
    /// The one selected region an extrude/revolve would build its face from.
    /// Exactly one -- an extrude is one region -- is what un-ghosts the
    /// Extrude/Revolve tool.
    var selectedRegion: SketchRegionRef? {
        let regions = selection.regions
        // The region alone (round 3): with a line selected too -- a text and
        // the edge it's measured from -- an extrude isn't what's being asked.
        return regions.count == 1 && selection.count == 1 ? regions[0] : nil
    }
    /// How many closed regions the active sketch currently has -- drives the
    /// sidebar's "tap a region to select it" hint, so the user can tell
    /// "nothing selected yet" from "this sketch has no closed region at all."
    @Published private(set) var regionCount = 0
    /// The one selected line/circle/arc, when exactly one sketch entity (and
    /// nothing else) is selected.
    var selectedSketchEntity: SketchEntityID? {
        let entities = selection.entities
        return entities.count == 1 && selection.count == 1 ? entities[0] : nil
    }
    /// Whether anything in the sketch is selected -- what Delete and Move act on.
    var hasSketchSelection: Bool { selection.hasSketchItems }
    /// What is selected, for the inspector's one-line description.
    var sketchSelectionDescription: String? {
        guard selection.hasSketchItems else { return nil }
        let sig = selection.signature
        var parts: [String] = []
        func add(_ n: Int, _ one: String, _ many: String) { if n > 0 { parts.append(n == 1 ? "1 \(one)" : "\(n) \(many)") } }
        let texts = selection.regions.filter { $0.text != nil }.count
        add(texts, "text", "texts")
        add(sig[.region] - texts, "shape", "shapes")
        add(sig[.line], "line", "lines")
        add(sig[.circle], "circle", "circles")
        add(sig[.point], "point", "points")
        add(sig[.constraint], "constraint", "constraints")
        return parts.joined(separator: ", ")
    }
    @Published var dimensionValue: Double = 0
    /// A small highlight ring at whatever existing point a drag-in-progress
    /// is currently close enough to snap to on release (ROADMAP.md Phase
    /// 5e) -- `nil` outside an active point drag or when nothing's in
    /// range. See `nearestOtherSolvedPoint`.
    @Published var sketchSnapHighlight: [SIMD3<Float>]?

    /// A planar face of any drawn body, picked in the viewport while no
    /// sketch is open (ROADMAP.md Phase 6b, widened 6l): what "Sketch on
    /// Face" seats the next sketch on.
    struct FaceSelection: Equatable {
        let node: NodeID
        /// The face's centroid and outward normal, as resolved right now --
        /// copied into the sketch's `FaceRef` when the sketch starts, and
        /// re-resolved from there on every later evaluation.
        let point: Point3
        let normal: Vector3
    }

    /// The one selected face, if it's flat -- what Sketch seats a sketch on.
    var selectedFace: FaceSelection? {
        guard selection.count == 1, case .face(let base, let point, let normal?) = selection.items[0],
              let body = bodies.first(where: { $0.base == base }) else { return nil }
        return FaceSelection(node: body.head, point: point, normal: normal)
    }
    /// Why the selected face can't be sketched on, if it can't -- so the
    /// sidebar can say "that face is curved" rather than leaving the button
    /// mysteriously greyed out.
    var faceSelectionProblem: String? {
        guard selection.count == 1, case .face(_, _, nil) = selection.items[0] else { return nil }
        return "That face is curved -- a sketch needs a flat one."
    }

    /// Every node's shape from the last evaluation (ROADMAP.md Phase 6b) --
    /// what a face pick queries for its plane, what re-seats a face-sketched
    /// plane when its sketch is re-opened, and what export writes out.
    var evaluatedShapes: [NodeID: Shape] = [:]
    /// Each evaluated shape's bounds, worked out once per evaluation, before
    /// tessellation starts on a background thread -- reading a shape on the
    /// main thread while it's being meshed crashed (found in U7's test run).
    var evaluatedBounds: [NodeID: SceneBounds] = [:]
    /// Every shape currently *drawn* -- each visible body's head (ROADMAP.md
    /// Phase U6) -- what an adaptive-deflection camera change re-tessellates.
    /// Node and shape travel together (ROADMAP.md Phase 6l) so a
    /// tessellation that drops a failed shape can't shift every later body
    /// onto the wrong node.
    private(set) var displayedBodies: [(nodeID: NodeID, shape: Shape)] = []
    /// Which node each drawn body is, which merged face/edge indices belong
    /// to it (ROADMAP.md Phase 6i), and the exact shape those indices were
    /// tessellated from. A pick indexes the mesh on screen, so it has to be
    /// resolved against *that* shape (Phase 6l) -- `evaluatedShapes` moves
    /// on as soon as an evaluation lands, a frame or more before its mesh
    /// does, and a face index read against the newer shape names a
    /// different face.
    struct BodyRange: Sendable {
        let nodeID: NodeID
        let shape: Shape
        let faces: Range<Int>
        let edges: Range<Int>
    }
    private(set) var bodyRanges: [BodyRange] = []
    private let evaluator = Evaluator()
    private(set) var history: DocumentHistory

    var activeSketch: Sketch? { didSet { sketchRevision &+= 1; recordSketchCheckpointIfIdle() } }
    private(set) var solvedSketch: SolvedSketch? { didSet { sketchRevision &+= 1 } }
    /// Bumped whenever the open sketch or its solve changes: the committed
    /// sketch layout is rebuilt only then (or when the view's scale moves it).
    private var sketchRevision = 0
    /// What the committed sketch layout was last built from.
    private struct CommittedSketchLayout: Equatable {
        let revision: Int
        let unitsPerPoint: Double
        let viewMetric: SketchScreenMetric
        let datum: Datum
    }
    private var committedLayout: CommittedSketchLayout?
    /// The last solve of a point drag in progress (HANDOFF 6.3).
    private var dragLiveSolve: SolvedSketch?
    private var centreSnapCache: (revision: Int, candidates: [AppModel.CentreSnapCandidate])?
    /// More of the stroke's preview, drawn apart from its shape (the auto-centre cross).
    private var sketchPreviewExtra: [[Point2]] = []
    /// The committed glyphs (the preview's faint ones go after them).
    private var committedGlyphs: [SketchGlyph] = []
    /// The open sketch's own undo history (U13): Undo mid-sketch steps back
    /// through what was drawn, never past the sketch as it opened. Every
    /// change outside a touch gesture is a step; a gesture (a stroke, a drag)
    /// is one step when it ends.
    private var sketchHistory: ValueHistory<Sketch>?
    private var sketchGestureActive = false
    private var restoringSketch = false
    @Published private(set) var sketchCanUndo = false
    @Published private(set) var sketchCanRedo = false
    /// Where a draw stroke begins *after* snapping to an existing point.
    private var strokeStart: Point2?
    /// Where the finger actually went down -- tap-vs-drag is judged against
    /// this, not the snapped start, which can be a long way from the touch.
    private var strokeRawStart: Point2?
    /// Which existing points the current stroke's start/end snapped onto.
    private var strokeStartSnap: SketchPointID?
    private var strokeEndSnap: SketchPointID?

    /// How many sketch-plane millimetres one screen point covers right now.
    /// Reported by `MetalView` on every touch/tap, so snap and hit radii can
    /// be a fixed *finger-sized* distance on screen whatever the zoom --
    /// the fixed millimetre radii were a few pixels wide on a phone.
    ///
    /// Dimension annotations are sized from this too (ROADMAP.md Phase 6l),
    /// so a zoom that changes it noticeably re-lays them out -- `MetalView`
    /// also reports it from the camera gestures while sketching.
    var sketchPlaneUnitsPerPoint: Double = 0.3 {
        didSet {
            // Against the scale the layout was built at, not the last value
            // reported (HANDOFF 6.2.10): a slow pinch moves it a little at a
            // time, never 10% at once, and the labels kept their old size.
            let laidOut = committedLayout?.unitsPerPoint ?? oldValue
            guard activeSketch != nil, laidOut > 0,
                  abs(sketchPlaneUnitsPerPoint - laidOut) / laidOut > 0.1 else { return }
            updateSketchRenderGeometry()
        }
    }
    /// Snap / hit radii in sketch-plane mm, all a fixed size *on screen*: a
    /// finger is the same size at any zoom. (Until U2 each also had a floor in
    /// millimetres -- 2mm snap, 3mm hit, 1mm tap -- which, zoomed out on a
    /// small feature, made a 4mm circle's inside all "centre point" so its
    /// region couldn't be picked, and zoomed in, made short strokes taps.)
    var snapRadius: Double { 14 * sketchPlaneUnitsPerPoint }
    /// How far from a line or curve a tap still picks it (nearest wins).
    /// Was 10 pt -- too fine for a finger (Adam: "maybe I need a larger
    /// selection area?").
    var selectionRadius: Double { Self.selectionRadiusPoints * sketchPlaneUnitsPerPoint }
    static let selectionRadiusPoints = 14.0

    /// How the sketch plane lies on screen where the last touch landed
    /// (`MetalView`), for measuring picks in screen points.
    var sketchScreenMetric: SketchScreenMetric?
    var screenMetric: SketchScreenMetric { sketchScreenMetric ?? .isotropic(sketchPlaneUnitsPerPoint) }
    /// The same, at the middle of the view, kept current as the camera
    /// moves: glyphs are spaced on screen with it. A turn that changes it
    /// noticeably lays them out again.
    var sketchViewMetric: SketchScreenMetric? {
        didSet {
            guard activeSketch != nil, let new = sketchViewMetric else { return }
            // Against the metric the layout was built with (HANDOFF 6.2.10).
            guard let old = committedLayout?.viewMetric ?? oldValue else { return updateSketchRenderGeometry() }
            // How far a screen point's worth of plane moved, relative to it.
            func drift(_ a: Point2, _ b: Point2) -> Double {
                hypot(a.x - b.x, a.y - b.y) / max(hypot(b.x, b.y), 1e-12)
            }
            if max(drift(new.ex, old.ex), drift(new.ey, old.ey)) > 0.1 { updateSketchRenderGeometry() }
        }
    }
    var viewMetric: SketchScreenMetric { sketchViewMetric ?? .isotropic(sketchPlaneUnitsPerPoint) }
    /// Movement below which a touch is a tap, not a stroke: ~8pt on screen
    /// (ROADMAP.md Phase 6l: a fixed 1mm was a couple of points when zoomed
    /// out, so an unsteady tap with a draw tool armed drew a tiny entity).
    private var tapVsDragDistance: Double { 8 * sketchPlaneUnitsPerPoint }
    /// How far a dragged point must move from its grab position before its
    /// snap constraints come off (Phase 5e): ~10pt on screen.
    private var unsnapDragDistance: Double { 10 * sketchPlaneUnitsPerPoint }

    /// Each selected region resolved against the current solve: its loop
    /// (what a drag-from-inside hit-tests against) and the entities bounding
    /// it (what Delete removes). Rebuilt by `refreshSketchSelectionOutlines`.
    private struct ResolvedRegion {
        let ref: SketchRegionRef
        let segments: [ProfileSegment]
        let entities: Set<SketchEntityID>
        /// A whole text block (U13): its letters' outlines instead of one loop.
        var text: SketchTextID? = nil
        var textContours: [[Point2]] = []
        /// The loops inside it -- holes through it (HANDOFF 6.6.1).
        var holes: [[ProfileSegment]] = []

        /// Every closed outline, local: the loop, or each letter's.
        var loops: [[Point2]] { text == nil ? [SketchProfileBuilder.flattened(segments)] : textContours }

        func contains(_ point: Point2) -> Bool {
            func inside(_ loop: [Point2]) -> Bool {
                var inside = false
                var j = loop.count - 1
                for i in loop.indices {
                    let a = loop[i], b = loop[j]
                    if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
                    j = i
                }
                return inside
            }
            // In a hole isn't in the plate.
            return loops.contains(where: inside) && !holes.contains { inside(SketchProfileBuilder.flattened($0)) }
        }
    }
    private var resolvedSelectedRegions: [ResolvedRegion] = []
    /// Sketch text outlines by text and circle (U13, `AppModel+Text`).
    var textContourCache: [TextContourKey: [[Point2]]] = [:]
    /// The font the last text used: the next one starts in it.
    var lastTextFont: String = UserDefaults.standard.string(forKey: "lastTextFont") ?? TextOutline.defaultFontName {
        didSet { UserDefaults.standard.set(lastTextFont, forKey: "lastTextFont") }
    }

    /// A move of the current selection in flight (drag from its body).
    private struct SelectionMove {
        let start: Point2
        let originals: [SketchPointID: Point2]
        /// Selected text, as it was (U13): it moves with the drag too.
        var texts: [SketchTextID: SketchText] = [:]
        let outlines: [[SIMD3<Float>]]
        var delta = Point2.zero
    }
    private var selectionMove: SelectionMove?

    // MARK: - Phase 5e: dragging an existing sketch point

    private var draggedPointID: SketchPointID?
    /// The dragged point's solved position at grab time -- distance from
    /// this, not from the touch's own start, is what triggers unsnap
    /// (`unsnapDragDistance`), since a grab can land slightly off the
    /// point itself.
    private var dragStartPosition: Point2?
    /// Where the finger went down on a grabbed point or dimension -- a grab
    /// that ends within `tapVsDragDistance` of it was a tap.
    private var dragTouchStart: Point2?
    private var didUnsnapCurrentDrag = false
    /// Which existing point a drag-in-progress is close enough to that
    /// releasing right now would snap to it -- drives `sketchSnapHighlight`
    /// and, unchanged, whatever `commitPointDrag` finds at release.
    private var snapCandidatePointID: SketchPointID? {
        didSet { updateSnapHighlight() }
    }

    // MARK: - Phase 5g/5i: dragging a dimension's placement

    /// Where each line entity's dimension currently sits relative to its own
    /// line -- absent is the inline, centred default (`DimensionPlacement
    /// .inline`); session-scoped (not part of `Document`), but survives
    /// re-opening the same sketch later in the same app run since entity IDs
    /// are stable and this is never explicitly cleared between sessions.
    private var dimensionPlacements: [SketchEntityID: DimensionPlacement] = [:]
    private var draggedDimensionEntityID: SketchEntityID?
    /// Whether the grabbed dimension has actually moved -- a grab that never
    /// moves is a tap, and selects the dimension instead (ROADMAP.md Phase U1).
    private var dimensionDragMoved = false

    /// Every finished sketch, used or not -- `doc.sketches`, in the order
    /// they were made (`Document.sketchOrder`).
    var sketches: [SketchID: Sketch] { doc.sketches }

    /// Set by `editSketchFeature`/`editProfile`: which existing extrude/
    /// revolve node (and its `SketchID`) `finishSketch()` should update
    /// in place rather than append as new. `SketchID` is tracked separately
    /// since a brand-new (not-yet-committed) sketch has no home node yet,
    /// and `editProfile` sets `editingSketchID` alone (a finished-but-unused
    /// profile has no feature node to preserve).
    private var editingNodeID: NodeID?
    private(set) var editingSketchID: SketchID?

    /// Not `@Published` itself -- every path that changes `activeSketch`
    /// also changes `toolMode` (`beginSketch`/`cancelSketch`), which is,
    /// so SwiftUI still re-renders views reading this at the right times.
    var activeSketchIsPresent: Bool { activeSketch != nil }

    /// Whether the open sketch has anything in it -- discarding it then asks first.
    /// Whether the open sketch has anything the user made -- what Cancel
    /// asks before throwing away. Projected references don't count (round 3:
    /// every face sketch starts with them).
    var activeSketchHasContent: Bool {
        guard let sketch = activeSketch else { return false }
        let projected = Set(sketch.projections.flatMap(\.entities))
        return sketch.entities.keys.contains { !projected.contains($0) } || !sketch.texts.isEmpty
    }

    /// Whether the current sketch session is editing an already-committed
    /// feature (Phase 5) rather than building a brand-new one -- lets
    /// `ContentView` show "Update" instead of "Extrude"/"Revolve".
    var isEditingExistingSketch: Bool { editingNodeID != nil }

    /// Whether the active sketch sits on a body's face rather than a datum
    /// plane (ROADMAP.md Phase 6b) -- lets the sidebar label the extrude
    /// direction "Out/Into" (the face's own normal) instead of "Up/Down".
    var isSketchingOnAFace: Bool {
        guard let plane = activeSketch?.plane, case .face = plane else { return false }
        return true
    }

    /// The active sketch's plane in world space, for `MetalView`'s raw-touch
    /// unprojection (SS7.2), the grid/axes, and every world-space stroke --
    /// exposed as a plain `Datum` value so the input layer doesn't need to
    /// resolve a `SketchPlaneRef` itself.
    ///
    /// Resolved once per sketch session rather than computed on demand: for a
    /// face-seated sketch (ROADMAP.md Phase 6b) resolution is a kernel call
    /// over every face of the body, and this is read on every touch sample of
    /// a 240Hz Pencil stroke. Nothing can move the plane mid-session anyway
    /// -- the base body's own parameters aren't editable while a sketch is
    /// open on it.
    var sketchDatum: Datum? { activeSketchDatum }
    private var activeSketchDatum: Datum?

    /// The datum a sketch's 2D points are *drawn* against. Identical to what
    /// `Evaluator` uses for a datum-plane sketch; for a face-seated one it's
    /// the same plane lifted `faceSketchDrawOffset` mm along its own normal,
    /// which changes no local coordinate (see `Datum.offsetAlongNormal`) but
    /// keeps strokes, grid, dimensions, and the region highlight from
    /// z-fighting with the face triangles they sit exactly on top of.
    func resolveSketchDatum(for plane: SketchPlaneRef) -> Datum? {
        let resolved = try? SketchPlaneResolver.datum(
            for: plane,
            datums: doc.datums,
            shapeForNode: { [evaluatedShapes] node in
                guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
                return shape
            })
        guard let resolved else { return nil }
        guard case .face = plane else { return resolved }
        return resolved.offsetAlongNormal(by: SketchPlaneResolver.faceSketchDrawOffset)
    }

    /// Every `Sketch.points` entry's current position (solved when
    /// available, else the raw stored position), for `MetalView.Coordinator`'s
    /// grab-a-point hit-test (ROADMAP.md Phase 5e) -- plain computed, same
    /// as `sketchDatum` above, since it only needs to be current at the
    /// moment `updateUIView` reads it, not drive its own view updates.
    var activeSketchPointPositions: [SketchPointID: Point2] {
        let all = solvedSketch?.points ?? activeSketch?.points ?? [:]
        // A text's anchor sits among its letters: a tap there is a tap on the
        // text, and dragging the text moves it (round 3).
        guard let sketch = activeSketch, !sketch.texts.isEmpty else { return all }
        // Nor do its box's corners: the box's sides are what to pick.
        let hidden = sketch.textAnchors.union(sketch.textBoxCorners)
        return all.filter { !hidden.contains($0.key) }
    }

    /// Every line entity's *current* (possibly offset, ROADMAP.md Phase 5g)
    /// dimension-line endpoints, for `MetalView.Coordinator`'s grab-a-
    /// dimension hit-test -- same plain-computed shape as
    /// `activeSketchPointPositions` above.
    var activeDimensionLinePositions: [SketchEntityID: DimensionLineSegment] {
        guard let sketch = activeSketch, let solved = solvedSketch else { return [:] }
        var result: [SketchEntityID: DimensionLineSegment] = [:]
        for (id, entity) in sketch.entities {
            guard case .line(let p1, let p2) = entity,
                  let a = solved.points[p1], let b = solved.points[p2] else { continue }
            let placement = dimensionPlacements[id] ?? .inline
            guard placement.perpendicular != 0 else {
                result[id] = DimensionLineSegment(a: a, b: b)
                continue
            }
            guard let (offA, offB) = Self.lineOffsetEndpoints(a: a, b: b, offset: placement.perpendicular) else { continue }
            result[id] = DimensionLineSegment(a: offA, b: offB)
        }
        return result
    }

    /// Deflection driving both `mesh` and `edges`, adapted to camera
    /// distance (cad-app-design.md SS6.2 "adaptive deflection") by
    /// `updateAdaptiveTessellation`. Starts at Phase 1/2's fixed 0.1mm.
    private(set) var currentDeflection: Double = 0.125
    private var isRetessellating = false
    private var pendingAutosave: DispatchWorkItem?
    private var pendingAutosaveDocument: Document?

    /// The projects on disk (`ProjectStore`) and the one open -- every edit
    /// autosaves into its file.
    let projects: ProjectStore
    @Published private(set) var projectURL: URL
    var projectName: String { projectURL.deletingPathExtension().lastPathComponent }
    /// Bumped when the project list may have changed on disk.
    @Published var projectsRevision = 0
    @Published var projectsOpen = false
    @Published var projectError: String?
    private static let currentProjectKey = "currentProject"

    /// `store`: where projects live -- the app tests pass an empty one of their own.
    init(store: ProjectStore = .standard()) {
        store.prepare()
        // The project open last time, else the newest, else a new one.
        let remembered = UserDefaults.standard.string(forKey: Self.currentProjectKey)
            .map { store.projectsFolder.appendingPathComponent($0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let url = remembered ?? store.projects().first?.url ?? store.freeURL(for: "Untitled")
        let restored = Self.loadDocument(at: url, store: store) ?? Document()
        self.projects = store
        self.projectURL = url
        self.doc = restored
        self.history = DocumentHistory(initial: restored)
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.currentProjectKey)
        evaluateAndAutosave()
    }

    /// Opens another project: what's on screen is saved first, then the new
    /// one replaces it with a fresh undo history, framed by the camera.
    func loadProject(at url: URL) {
        flushAutosave()
        guard url.standardizedFileURL != projectURL.standardizedFileURL else { return }
        let document = Self.loadDocument(at: url, store: projects) ?? Document()
        if activeTool != nil { endTool() }
        resetSketchSession()
        selection.clear()
        selectedExtrudeID = nil
        dimensionPlacements = [:]
        projectURL = url
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.currentProjectKey)
        doc = document
        history = DocumentHistory(initial: document)
        canUndo = false
        canRedo = false
        hadVisibleModel = false // frame the new model when it appears
        evaluateAndAutosave()
        projectsRevision &+= 1
    }

    /// The open project's file moved (renamed): autosave follows it.
    func projectMoved(to url: URL) {
        flushAutosave()
        projectURL = url
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.currentProjectKey)
        projectsRevision &+= 1
    }

    /// Call after any structural edit to `doc` (append/delete/combine, or a
    /// typed-field change to an existing step's params). Commits one undo
    /// entry -- cad-app-design.md SS10's drag-coalescing is about
    /// gesture-driven params, handled separately.
    func reevaluate() {
        // A live Box/Cylinder preview rides along in `doc` but stays out of
        // the history until the tool commits it.
        if let preview = primitivePreviewNode {
            var committed = doc
            committed.deleteBody(head: preview)
            history.commit(committed)
        } else {
            history.commit(doc)
        }
        canUndo = history.canUndo
        canRedo = history.canRedo
        evaluateAndAutosave()
    }

    /// Empties the document -- every body and finished profile -- as one undo
    /// step, so a mis-tap on Clear is recoverable. The document is autosaved
    /// and restored on launch, so without this there was no way back to a
    /// blank canvas.
    func clearDocument() {
        resetSketchSession()
        doc = Document()
        dimensionPlacements = [:]
        selectedExtrudeID = nil
        selection.clear()
        reevaluate()
    }

    /// With a sketch open, Undo / Redo walk the sketch's own history (U13);
    /// otherwise the document's.
    func undo() {
        if activeSketchIsPresent { stepSketchHistory(back: true); return }
        guard history.canUndo else { return }
        history.undo()
        syncFromHistory()
    }

    func redo() {
        if activeSketchIsPresent { stepSketchHistory(back: false); return }
        guard history.canRedo else { return }
        history.redo()
        syncFromHistory()
    }

    /// What the top bar's Undo / Redo can do now.
    var undoAvailable: Bool { activeSketchIsPresent ? sketchCanUndo : canUndo }
    var redoAvailable: Bool { activeSketchIsPresent ? sketchCanRedo : canRedo }

    private func recordSketchCheckpointIfIdle() {
        guard !restoringSketch, !sketchGestureActive else { return }
        if let sketch = activeSketch {
            if sketchHistory == nil { sketchHistory = ValueHistory(initial: sketch) } else { sketchHistory?.commit(sketch) }
        } else {
            sketchHistory = nil
        }
        sketchCanUndo = sketchHistory?.canUndo ?? false
        sketchCanRedo = sketchHistory?.canRedo ?? false
        pushOpenSketchToFeatures()
    }

    /// Round 3 (Adam: "if I extrude text, then move it, the extrusion
    /// doesn't follow"): an open sketch that already feeds extrusions passes
    /// each finished edit on to them as it's made. Into `doc` without an undo
    /// step -- Finish records the sketch as one -- and Cancel puts it back.
    private func pushOpenSketchToFeatures() {
        guard let id = editingSketchID, let sketch = activeSketch, let stored = doc.sketches[id], stored != sketch else { return }
        doc.setSketch(sketch, id: id)
        evaluateAndAutosave()
    }

    /// The open sketch as it is now is where its undo history starts.
    func resetSketchHistory() {
        sketchHistory = activeSketch.map { ValueHistory(initial: $0) }
        sketchCanUndo = false
        sketchCanRedo = false
    }

    /// A touch gesture on the sketch starts / ends: it's one undo step.
    func noteSketchGesture(active: Bool) {
        sketchGestureActive = active
        if !active { recordSketchCheckpointIfIdle() }
    }

    private func stepSketchHistory(back: Bool) {
        guard var h = sketchHistory, let sketch = back ? h.undo() : h.redo() else { return }
        sketchHistory = h
        restoringSketch = true
        defer { restoringSketch = false }
        pendingArc = nil
        offsetSession = nil
        selection.clear()
        solvedSketch = try? SketchSolver.solve(sketch)
        activeSketch = sketch
        sketchErrorMessage = nil
        updateSketchRenderGeometry()
        refreshSketchSelectionOutlines()
        sketchCanUndo = h.canUndo
        sketchCanRedo = h.canRedo
        pushOpenSketchToFeatures()
    }

    private func syncFromHistory() {
        doc = history.current
        // Undo/redo replaces the document the preview lived in.
        if primitivePreviewNode != nil {
            primitivePreviewNode = nil
            if activeTool == .box || activeTool == .cylinder { interaction.send(.endTool) }
        }
        if let node = filletSessionNode, doc.nodes[node] == nil { filletSessionNode = nil }
        // An undo mid-tool is the user stepping back themselves: the panel's
        // ✕ then only undoes what came after it, never redoes what they undid.
        if panelStartDoc != nil { panelStartDoc = doc }
        if let id = editingStepID, doc.nodes[id] == nil { editingStepID = nil }
        if let selectedExtrudeID, doc.nodes[selectedExtrudeID] == nil { selectExtrude(nil) }
        reconcileOpenSketchWithHistory()
        canUndo = history.canUndo
        canRedo = history.canRedo
        evaluateAndAutosave()
    }

    /// Undo/redo with a sketch open (ROADMAP.md Phase 6l) can take away what
    /// the sketch depends on -- the body whose face it sits on, or the
    /// feature it's re-editing. A sketch left pointing at a node that no
    /// longer exists extrudes into a `.missingNode` failure, so close it and
    /// say why; a re-edit whose feature is gone carries on as a plain profile.
    private func reconcileOpenSketchWithHistory() {
        guard let sketch = activeSketch else { return }
        if case .face(let face) = sketch.plane, doc.nodes[face.node] == nil {
            resetSketchSession()
            sketchErrorMessage = "Undo removed the body this sketch was drawn on, so the sketch was closed."
            return
        }
        if let editingNodeID, doc.nodes[editingNodeID] == nil {
            self.editingNodeID = nil
        }
    }

    // MARK: - Phase 5b: profiles (finished sketches not yet extruded/revolved)

    /// A finished sketch surfaced in `ContentView`'s "Profiles" section,
    /// independent of whatever bodies exist -- finishing a sketch never
    /// forces an immediate extrude/revolve decision (ROADMAP.md Phase 5b).
    struct FinishedSketch: Identifiable {
        let sketchID: SketchID
        var id: SketchID { sketchID }
        let entityCount: Int
    }

    /// Finished sketches not yet extruded/revolved, in creation order.
    var finishedSketches: [FinishedSketch] {
        doc.unusedSketches.compactMap { id in
            sketches[id].map { FinishedSketch(sketchID: id, entityCount: $0.entities.count) }
        }
    }

    /// Bumped when the model is emptied (Clear, the last body deleted). An
    /// evaluation started before that is stale -- applying it would repaint
    /// geometry the document no longer contains.
    private var displayGeneration = 0

    /// U13 round 5 (Adam: "why are extrusions slow on the phone?"): one
    /// evaluation at a time, and only the newest request waits. Each drag
    /// step used to start its own -- the evaluator runs them one after
    /// another, all to the end (~150 ms each for text on a cylinder on the
    /// Mac, more on the phone, 120 steps a second) -- and every result but
    /// the last was thrown away as superseded, so nothing moved until the
    /// queue drained, seconds after the finger stopped.
    private var evaluationRunning = false
    private var pendingEvaluation: (doc: Document, displaying: [NodeID])?
    /// Nothing evaluating or meshing (the app tests wait for this).
    var isIdle: Bool { !evaluationRunning && pendingEvaluation == nil && !isRetessellating }

    func evaluateAndAutosave() {
        // An uncommitted Box/Cylinder preview isn't part of the document yet.
        scheduleAutosave(primitivePreviewNode == nil ? doc : history.current)

        // Every visible body is drawn; a hidden one is still evaluated if a
        // visible one depends on it (the evaluator walks dependencies), but
        // isn't a display root.
        let displayIDs = doc.visibleBodies.map(\.head)
        guard !displayIDs.isEmpty else {
            displayGeneration &+= 1
            pendingEvaluation = nil
            // Without these, the next camera move's adaptive re-tessellation
            // (`updateAdaptiveTessellation`) re-draws the old bodies from
            // `displayedBodies`, and face picks still resolve against them.
            displayedBodies = []
            bodyRanges = []
            evaluatedShapes = [:]
            evaluatedBounds = [:]
            mesh = nil
            edges = nil
            evaluationErrors = [:]
            evaluationDiagnostics = [:]
            return
        }
        var displayDocument = doc
        displayDocument.roots = displayIDs
        runEvaluation(on: displayDocument, displaying: displayIDs)
    }

    /// `displayNodeIDs` are drawn together as one mesh -- a rendering
    /// convenience, never a real shape.
    private func runEvaluation(on doc: Document, displaying displayNodeIDs: [NodeID]) {
        guard !evaluationRunning else {
            pendingEvaluation = (doc, displayNodeIDs) // replaces any older one
            return
        }
        // Evaluation runs off the main thread (SS4.6) via actor isolation;
        // the last-good mesh stays on screen (SS8.1) until this lands.
        evaluationRunning = true
        let evaluator = evaluator
        let generation = displayGeneration
        Task {
            let result = await evaluator.evaluate(doc)
            // Bounding boxes off the main thread too (HANDOFF 6.2.9: ~450 µs
            // for a text body, on every keystroke).
            let shapes = result.shapes.compactMapValues { try? $0.get() }
            let bounds = await Task.detached(priority: .userInitiated) {
                Dictionary(uniqueKeysWithValues: displayNodeIDs.compactMap { id in
                    (try? shapes[id]?.boundingBox()).flatMap { $0 }.map { (id, SceneBounds(min: $0.min, max: $0.max)) }
                })
            }.value
            self.evaluationRunning = false
            if let next = self.pendingEvaluation {
                self.pendingEvaluation = nil
                self.runEvaluation(on: next.doc, displaying: next.displaying)
            }
            // A newer request isn't a reason to drop this: it's the newest
            // finished, and mid-drag there's always a newer one -- shown, the
            // model follows the finger at the pace the kernel can go.
            guard generation == self.displayGeneration else { return } // emptied meanwhile
            self.evaluationErrors = result.shapes.compactMapValues {
                if case .failure(let error) = $0 { return "\(error)" }
                return nil
            }
            self.evaluationDiagnostics = result.diagnostics

            // ROADMAP.md Phase 6b: a face pick needs the *shape* behind the
            // picked face index to ask it for a plane, and re-opening a
            // face-seated sketch needs the shape its plane refers to. Both,
            // and export, read this.
            self.evaluatedShapes = shapes
            self.evaluatedBounds = bounds
            self.refreshModelSelection()
            self.frameFirstModelIfNeeded()

            let drawn = displayNodeIDs.compactMap { id -> (NodeID, Shape)? in
                if case .success(let shape) = result.shapes[id] { return (id, shape) }
                return nil
            }
            // Never lose the user's work (SS8.1): with nothing evaluable,
            // keep the last-good mesh on screen and surface the failure via
            // `evaluationErrors` instead of clearing the view.
            guard !drawn.isEmpty else { return }
            self.displayedBodies = drawn
            self.retessellate(drawn, deflection: self.currentDeflection)
            self.refreshSectionCaps()
        }
    }
    /// Tessellates `shape` (mesh + pulled edge polylines, same deflection)
    /// off the main thread and publishes the results. `Shape` is
    /// `@unchecked Sendable` (see its own doc comment) -- safe to hand into
    /// a detached task. Drops a request that arrives while one is already
    /// in flight rather than queuing it -- a mid-zoom camera can trigger
    /// several in a row, and the *next* significant distance change (still
    /// gated by `updateAdaptiveTessellation`'s 20% threshold) will catch the
    /// mesh up to wherever the camera ends up.
    /// `bodies` is the tip plus any staged bodies (ROADMAP.md Phase 6a);
    /// their meshes and edge polylines are concatenated into one drawable
    /// pair, each body's IDs shifted above the previous one's (see
    /// `merged`). `bodyRanges` records which ID range is which body, so
    /// `handlePick` can tell a tap on a staged body from one on the tip.
    private func retessellate(_ bodies: [(nodeID: NodeID, shape: Shape)], deflection: Double) {
        guard !isRetessellating else { return }
        isRetessellating = true
        // Bodies whose shape is unchanged since they were last meshed at this
        // deflection reuse that mesh; only the rest go to the kernel.
        let cached: [(mesh: Mesh, edges: EdgePolylines)?] = bodies.map { body in
            guard let hit = tessellationCache[ObjectIdentifier(body.shape)], hit.shape === body.shape,
                  let level = hit.levels.first(where: { $0.deflection == deflection }) else { return nil }
            return (level.mesh, level.edges)
        }
        Task.detached(priority: .userInitiated) {
            let tessellated = zip(bodies, cached).compactMap { body, cached -> (body: (nodeID: NodeID, shape: Shape), mesh: Mesh, edges: EdgePolylines)? in
                if let cached { return (body, cached.mesh, cached.edges) }
                // Mesh a copy: meshing writes triangulation into the shape,
                // and the main thread reads the original meanwhile (picks,
                // face lookups) -- the race crashed in U7's test run.
                guard let copy = try? body.shape.copied(),
                      let mesh = try? copy.tessellated(deflection: deflection),
                      let edges = try? copy.edgePolylines(deflection: deflection) else { return nil }
                return (body, mesh, edges)
            }
            let merged = Self.merged(tessellated.map { ($0.mesh, $0.edges) })
            let ranges = merged.map { merged in
                zip(tessellated, zip(merged.faceBounds, merged.edgeBounds)).map {
                    BodyRange(nodeID: $0.body.nodeID, shape: $0.body.shape, faces: $1.0, edges: $1.1)
                }
            } ?? []
            let mesh = merged?.mesh, edges = merged?.edges
            await MainActor.run {
                self.isRetessellating = false
                let current = self.displayedBodies
                let same = current.count == bodies.count
                    && zip(current, bodies).allSatisfy { $0.nodeID == $1.nodeID && $0.shape === $1.shape }
                guard same, deflection == self.currentDeflection else {
                    // Stale: the shapes (or the zoom) changed while this ran.
                    // Drop it and mesh what's current -- a request made
                    // meanwhile was turned away by `isRetessellating`. (Not
                    // a generation count, round 5: mid-drag that changed
                    // every few ms, and no mesh was ever kept.)
                    if !self.displayedBodies.isEmpty {
                        self.retessellate(self.displayedBodies, deflection: self.currentDeflection)
                    }
                    return
                }
                // Only what's drawn now stays cached, so the cache can't grow
                // with every shape a drag has passed through -- each with
                // its last few levels.
                let previous = self.tessellationCache
                self.tessellationCache = Dictionary(tessellated.map { entry in
                    let key = ObjectIdentifier(entry.body.shape)
                    var levels = previous[key].flatMap { $0.shape === entry.body.shape ? $0.levels : nil } ?? []
                    levels.removeAll { $0.deflection == deflection }
                    levels.insert((deflection, entry.mesh, entry.edges), at: 0)
                    return (key, (shape: entry.body.shape, levels: Array(levels.prefix(Self.tessellationLevelsKept))))
                }, uniquingKeysWith: { a, _ in a })
                guard let mesh, let edges else { return }
                self.mesh = mesh
                self.edges = edges
                self.bodyRanges = ranges
                self.refreshSelectionHighlight()
            }
        }
    }

    /// Concatenates several tessellated shapes into one mesh + one edge set,
    /// renumbering face and edge IDs so they stay unique across shapes.
    /// Returns each shape's face and edge ID range in the merged result, in
    /// input order -- `retessellate` turns them into `bodyRanges`.
    nonisolated static func merged(_ tessellated: [(mesh: Mesh, edges: EdgePolylines)])
        -> (mesh: Mesh, edges: EdgePolylines, faceBounds: [Range<Int>], edgeBounds: [Range<Int>])? {
        guard !tessellated.isEmpty else { return nil }
        if tessellated.count == 1 {
            let only = tessellated[0]
            let limit = (only.edges.polylines.map(\.edgeIndex).max()).map { $0 + 1 } ?? 0
            let faceLimit = (only.mesh.faceIds.max()).map { Int($0) + 1 } ?? 0
            return (only.mesh, only.edges, [0..<faceLimit], [0..<limit])
        }

        var vertices: [Float] = []
        var indices: [UInt32] = []
        var faceIds: [UInt32] = []
        var normals: [Float] = []
        var polylines: [EdgePolylines.Polyline] = []
        var vertexOffset: UInt32 = 0
        var faceIdOffset: UInt32 = 0
        var edgeIndexOffset = 0
        var faceBounds: [Range<Int>] = []
        var edgeBounds: [Range<Int>] = []

        for piece in tessellated {
            vertices += piece.mesh.vertices
            indices += piece.mesh.indices.map { $0 + vertexOffset }
            faceIds += piece.mesh.faceIds.map { $0 + faceIdOffset }
            // Every piece's normals, or none: a mix would misalign them.
            normals += piece.mesh.normals.count == piece.mesh.vertices.count
                ? piece.mesh.normals : [Float](repeating: 0, count: piece.mesh.vertices.count)
            polylines += piece.edges.polylines.map {
                EdgePolylines.Polyline(points: $0.points, edgeIndex: $0.edgeIndex + edgeIndexOffset)
            }

            let faceStart = Int(faceIdOffset), edgeStart = edgeIndexOffset
            vertexOffset += UInt32(piece.mesh.vertexCount)
            faceIdOffset += (piece.mesh.faceIds.max() ?? 0) + 1
            edgeIndexOffset += (piece.edges.polylines.map(\.edgeIndex).max() ?? 0) + 1
            faceBounds.append(faceStart..<Int(faceIdOffset))
            edgeBounds.append(edgeStart..<edgeIndexOffset)
        }

        return (
            Mesh(vertices: vertices, indices: indices, faceIds: faceIds, normals: normals),
            EdgePolylines(polylines: polylines),
            faceBounds,
            edgeBounds
        )
    }

    /// Called from the renderer (via `Renderer.onDistanceChanged`, forwarded
    /// through `MetalView`) whenever the camera has moved enough to warrant
    /// a different deflection (cad-app-design.md SS6.2 "adaptive
    /// deflection"). Deflection scales with distance: zoomed out tolerates
    /// coarser (cheaper) triangulation, zoomed in needs finer. Clamped to a
    /// sane range and only actually re-tessellates on a >=20% relative
    /// change, so small camera nudges don't thrash the kernel.
    func updateAdaptiveTessellation(cameraDistance: Float) {
        // Power-of-two levels (HANDOFF 6.4.6): every 20% of zoom used to
        // re-copy and re-mesh every body at a deflection of its own, so no
        // two zooms shared a mesh. Now a level is reused, and kept (three
        // per body).
        let raw = Double(min(max(cameraDistance * 0.0015, 0.02), 0.5))
        let deflection = Self.deflectionLevel(raw)
        guard deflection != currentDeflection else { return }
        currentDeflection = deflection
        guard !displayedBodies.isEmpty else { return }
        retessellate(displayedBodies, deflection: deflection)
    }

    /// The power of two nearest `raw` (in log terms), from 1/64 to 1/2 mm.
    nonisolated static func deflectionLevel(_ raw: Double) -> Double {
        min(max(pow(2, log2(max(raw, 1e-6)).rounded()), 1.0 / 64), 0.5)
    }

    // MARK: - Bodies (ROADMAP.md Phase U6)

    /// Adds a fresh box/cylinder as a body of its own.
    func addPrimitive(_ kind: PrimitiveKind) {
        // The tool's live preview becomes the body; without one (the tool
        // never opened), a fresh one is made.
        let id: NodeID
        if let preview = primitivePreviewNode, doc.nodes[preview] != nil {
            doc.replaceOperation(of: preview, with: primitiveOperation(kind))
            id = preview
        } else {
            id = doc.addBody(primitiveOperation(kind))
        }
        primitivePreviewNode = nil
        // End Box/Cylinder first: the new body is then selected with nothing
        // running, and the Smart menu offers what to do with it.
        interaction.send(.endTool)
        selection.set([.body(id)])
        reevaluate()
    }

    /// Merges `tool` into `target` (both live bodies, by base or head).
    func combine(_ op: BooleanOp, target: BodySummary, tool: BodySummary) {
        guard target.base != tool.base, doc.combine(op, target: target.head, tool: tool.head) != nil else { return }
        selection.set([.body(target.base)])
        reevaluate()
    }

    func deleteBody(_ body: BodySummary) {
        doc.deleteBody(head: body.head)
        selection.remove { $0.body == body.base }
        if let selectedExtrudeID, doc.nodes[selectedExtrudeID] == nil { selectExtrude(nil) }
        reevaluate()
    }

    func setHidden(_ hidden: Bool, body: BodySummary) {
        doc.setHidden(hidden, ofBody: body.base)
        reevaluate()
    }

    func rename(_ body: BodySummary, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != body.name else { return }
        doc.setName(trimmed, ofBody: body.base)
        reevaluate()
    }

    /// Takes one step out of the history -- see `Document.removeStep` for
    /// what happens to everything built on it.
    func removeStep(_ node: NodeID) {
        doc.removeStep(node)
        if let id = editingStepID, doc.nodes[id] == nil { editingStepID = nil }
        if let selectedExtrudeID, doc.nodes[selectedExtrudeID] == nil { selectExtrude(nil) }
        reevaluate()
    }

    /// Every step of every body, for the Features list: each body's own
    /// chain, plus -- under the boolean that consumed it -- nothing more;
    /// a tool's own steps are reachable through the Extrusions list.
    struct BodyRow: Identifiable {
        let body: BodySummary
        let steps: [FeatureStep]
        var id: NodeID { body.base }
    }

    var bodyRows: [BodyRow] {
        bodies.map { body in
            BodyRow(body: body, steps: body.steps.compactMap { id in
                doc.nodes[id].map { FeatureStep(nodeID: id, operation: $0.operation) }
            })
        }
    }

    // MARK: - Phase 5: fillet/chamfer

    /// The body a fillet/chamfer applies to: the one the selection is about
    /// (selected whole, or through its edges).
    var filletTarget: BodySummary? { activeBody }

    /// Applies the Fillet tool's radius to the target body, over all its
    /// edges or the selected ones: this session's step updated in place, or
    /// a new one (ROADMAP.md Phase U8: the radius glyph and the field drive
    /// the same step).
    func applyFilletOrChamfer() {
        if let node = filletSessionNode, doc.nodes[node] != nil,
           let input = FeatureTimeline.primaryInput(of: doc.nodes[node]!.operation),
           let operation = filletOperation(on: input, value: filletChamferValue) {
            guard operation != doc.nodes[node]?.operation else { return }
            doc.replaceOperation(of: node, with: operation)
            reevaluate()
            return
        }
        guard let body = filletTarget, let operation = filletOperation(on: body.head, value: filletChamferValue),
              let id = doc.appendStep(operation) else { return }
        filletSessionNode = id
        reevaluate()
    }

    /// SS8.1's one-tap fillet-failure fallback: "MakeChamfer is materially
    /// more robust than MakeFillet." Rewrites the given step's operation
    /// in place (same `JunctionRef`, radius reinterpreted as a chamfer
    /// distance) rather than appending a new node.
    func convertToChamfer(_ nodeID: NodeID) {
        guard case .fillet(let junction, let radius) = doc.nodes[nodeID]?.operation else { return }
        doc.replaceOperation(of: nodeID, with: .chamfer(junction: junction, distance: radius, angle: nil))
        reevaluate()
    }

    // MARK: - Phase 4/5: sketching

    /// Starts a new sketch on the world-XY plane. Any previous unfinished
    /// sketch (one the user never committed) is discarded.
    func beginSketch() {
        beginSketch(on: .datum(BuiltInDatum.worldXY))
    }

    /// The Sketch tool. Drawing always starts from an explicit surface: a flat
    /// face or a plane that is already selected is used straight away
    /// (selecting it *was* the choice), otherwise the surface chooser opens
    /// (`isChoosingSurface`: the Sketch tool active with nothing to draw on).
    func startSketchFlow() {
        guard activeSketch == nil else { return }
        selectExtrude(nil)
        if selectedFace != nil {
            beginSketchOnSelectedFace()
        } else if selection.count == 1, let datum = selection.planes.first {
            beginSketchOnPlane(datum)
        } else {
            sketchErrorMessage = nil
            interaction.send(.invoke(.sketch))
            // The chooser picks one face; a multi-selection would only confuse it.
            if selection.count > 1 { selection.clear() }
        }
    }

    func cancelChoosingSurface() {
        if isChoosingSurface { interaction.send(.endTool) }
        selection.clear()
    }

    func beginSketchOnPlane(_ datum: DatumID) {
        beginSketch(on: .datum(datum))
    }

    /// Starts a new sketch on the selected flat face (ROADMAP.md Phase 6b).
    /// The sketch stores a `FaceRef` -- the face's centroid and outward
    /// normal, not a face *index* -- so the plane is re-resolved against the
    /// body as it exists at each evaluation, and resizing the base body
    /// carries the sketch (and anything extruded from it) along with the
    /// face it was drawn on.
    func beginSketchOnSelectedFace() {
        guard let face = selectedFace else { return }
        beginSketch(on: .face(FaceRef(node: face.node, point: face.point, normal: face.normal)))
    }

    func beginSketch(on plane: SketchPlaneRef) {
        guard let datum = resolveSketchDatum(for: plane) else {
            sketchErrorMessage = "Couldn't place a sketch on that face -- try picking it again."
            return
        }
        let target = selection.bodies.first
        resetSketchSession()
        // ROADMAP.md Phase U4 (UI design doc SS5: "the Line tool is active
        // when sketch mode starts"). A sketch re-opened for editing starts in
        // Select instead -- there, the next thing is usually a dimension.
        openSketchSession(Sketch(plane: plane), datum: datum, drawTool: .line)
        sketchTargetBody = target
        sketchOpMode = .extrude
        // Round 3 (Adam: "how do I put the text 10 mm from the top edge?"): a
        // sketch on a face brings the face's body's edges in as references
        // (fixed construction lines, following the body) -- tap one and the
        // thing to place, and type the distance. It used to need Project.
        if case .face = plane {
            projectEdges()
            sketchErrorMessage = nil
            resetSketchHistory() // the references are where the sketch starts
        } else if extrudeDirection == .through {
            extrudeDirection = .negative // nothing under a plane to go through
        }
        updateSketchRenderGeometry()
    }

    /// Everything opening a sketch -- new or re-opened -- shares: the model
    /// selection goes (a sketch is edited on its own), and the interaction
    /// state becomes sketching with `drawTool` armed.
    private func openSketchSession(_ sketch: Sketch, datum: Datum, drawTool: SketchDrawTool? = nil) {
        if isChoosingSurface { interaction.send(.endTool) }
        selection.clear()
        // Projected geometry as its body is now (U12) -- what the evaluator
        // builds from, so what's drawn matches what's extruded.
        activeSketch = SketchProjection.refreshed(sketch, datums: doc.datums, shapeFor: { [evaluatedShapes] node in
            guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
            return shape
        })
        activeSketchDatum = datum
        sketchErrorMessage = nil
        interaction.send(.openSketch(drawTool: drawTool))
    }

    /// Re-opens an already-committed extrude/revolve feature's sketch for
    /// editing (Phase 5: "there's no good way to sketch something out and
    /// then resize it" -- this, plus dimensioning below, is the fix).
    /// Downstream features re-evaluate against the edited profile once
    /// `finishSketch()` re-commits, off the same memoized `Evaluator` cache
    /// as any other edit.
    func editSketchFeature(_ step: FeatureStep) {
        let sketchID: SketchID
        switch step.operation {
        case .extrude(let id, _, let distance, let direction):
            sketchID = id
            extrudeDistance = distance
            extrudeDirection = direction
            sketchOpMode = .extrude
        case .revolve(let id, _, _, let angle):
            sketchID = id
            revolveAngle = angle
            sketchOpMode = .revolve
        default:
            return // only sketch-based features are re-editable this phase
        }
        guard let sketch = sketches[sketchID],
              let datum = resolveSketchDatum(for: sketch.plane) else { return }

        resetSketchSession()
        openSketchSession(sketch, datum: datum)
        editingNodeID = step.nodeID
        editingSketchID = sketchID
        resolveActiveSketch()
    }

    /// Re-opens an already-finished-but-unattached profile (`finishedSketches`)
    /// for further editing -- symmetric to `editSketchFeature`, but there's
    /// no feature node to preserve, so `editingNodeID` stays nil (same as a
    /// brand-new sketch session): `finishSketch()` will just re-save the
    /// edited profile back into `sketches`, still unattached.
    func editProfile(_ sketchID: SketchID) {
        guard let sketch = sketches[sketchID],
              let datum = resolveSketchDatum(for: sketch.plane) else { return }
        resetSketchSession()
        openSketchSession(sketch, datum: datum)
        editingNodeID = nil
        editingSketchID = sketchID
        resolveActiveSketch()
    }

    func cancelSketch() {
        // Edits passed on to the sketch's extrusions while it was open go
        // back to the sketch as last committed.
        if let id = editingSketchID, let committed = history.current.sketches[id], doc.sketches[id] != committed {
            doc.setSketch(committed, id: id)
            resetSketchSession()
            evaluateAndAutosave()
            return
        }
        resetSketchSession()
    }

    /// Discards an unfinished sketch when the app leaves the foreground
    /// (Adam: closing the app mid-sketch should not resume with the old
    /// strokes still on screen). Finished profiles and the document itself
    /// are untouched -- they're already autosaved; only the draft goes.
    func discardUnfinishedSketch() {
        guard activeSketch != nil else { return }
        resetSketchSession()
    }

    /// The one place every piece of per-session sketch state is cleared.
    /// `cancelSketch`, `finishSketch`, and every `beginSketch` path all go
    /// through here -- before this, `beginSketch`/`cancelSketch` each reset
    /// their own overlapping subset, and the drag-in-progress state
    /// (`draggedPointID`, `draggedDimensionEntityID`, the snap candidate and
    /// its highlight) was in neither, so an interrupted drag could leak its
    /// highlight and grabbed target into the next sketch.
    private func resetSketchSession() {
        activeSketch = nil
        activeSketchDatum = nil
        solvedSketch = nil
        strokeStart = nil
        strokeRawStart = nil
        strokeStartSnap = nil
        strokeEndSnap = nil
        selectionMove = nil
        sketchErrorMessage = nil
        editingNodeID = nil
        editingSketchID = nil
        sketchTargetBody = nil
        dimensionValue = 0
        draggedPointID = nil
        dragStartPosition = nil
        didUnsnapCurrentDrag = false
        snapCandidatePointID = nil
        sketchSnapHighlight = nil
        draggedDimensionEntityID = nil
        dimensionDragMoved = false
        pendingArc = nil
        offsetSession = nil
        typedStrokeLength = nil
        lastStrokePoint = nil
        if selection.hasSketchItems { selection.clear() }
        resolvedSelectedRegions = []
        sketchSelectionOutlines = []
        if interaction.isSketching {
            if interaction.isDraggingHandle { interaction.send(.endHandleDrag) }
            interaction.send(.closeSketch)
        }
        sketchPolylines = []
        sketchTextPolylines = []
        sketchPreviewPolylines = []
        sketchPreviewExtra = []
        committedLayout = nil
        committedGlyphs = []
        sketchDimensionLabels = []
        sketchDimensionLines = []
        sketchGlyphs = []
        regionCount = 0
    }

    /// ROADMAP.md Phase 5c: tapping the already-armed pen puts it down
    /// (`InteractionMachine` toggles) -- the fix for "I can't unselect a tool
    /// so I can't rotate it." Arming a pen clears the sketch selection:
    /// drawing more and acting on what's selected are separate steps.
    func selectTool(_ mode: ToolMode) {
        guard activeSketch != nil else { return }
        let target: ToolMode = (toolMode == mode) ? .none : mode
        toolMode = target
        if target != .none { selection.clear() }
    }

    /// Ends the active sketch session, saving it as a finished profile --
    /// ROADMAP.md Phase 5b: finishing a sketch no longer forces an
    /// immediate extrude/revolve decision. The one exception is re-editing
    /// an already-committed feature (`editingNodeID != nil`, set by
    /// `editSketchFeature`): that feature already made its extrude-vs-
    /// revolve choice, so re-finishing it re-applies that same choice
    /// rather than leaving it stranded as an unattached profile.
    func finishSketch() {
        guard let sketch = activeSketch, !sketch.entities.isEmpty || !sketch.texts.isEmpty else { return }
        let sketchID = editingSketchID ?? SketchID()
        doc.setSketch(sketch, id: sketchID)

        if let editingNodeID {
            applyExistingOperation(sketchID: sketchID, nodeID: editingNodeID)
        }

        // Not `cancelSketch()`: that puts a sketch's committed copy back.
        resetSketchSession()
        reevaluate() // still needed even when no *feature* changed -- the
                     // (possibly new) sketch is part of Document.sketches
                     // and must be autosaved/undo-tracked regardless.
    }

    private func applyExistingOperation(sketchID: SketchID, nodeID: NodeID) {
        let operation: CadKernel.Operation
        switch sketchOpMode {
        case .extrude:
            operation = .extrude(sketch: sketchID, region: selectedRegion, distance: extrudeDistance, direction: extrudeDirection)
        case .revolve:
            operation = .revolve(sketch: sketchID, region: selectedRegion, axis: .datum(BuiltInDatum.worldXY), angle: revolveAngle)
        }
        doc.replaceOperation(of: nodeID, with: operation)
    }

    /// Discards an unattached profile entirely -- only reachable from the
    /// Profiles list, never while it's referenced by a feature.
    func deleteProfile(_ sketchID: SketchID) {
        guard doc.unusedSketches.contains(sketchID) else { return }
        doc.removeSketch(sketchID)
        reevaluate()
    }

    // MARK: - Phase 5c: contextual extrude/revolve from the active sketch

    /// Whether the sidebar's Extrude/Revolve tool is live (ROADMAP.md Phase
    /// 6a) -- it needs an active sketch with a *selected region*, and won't
    /// act on a re-edit of an already-committed feature (that keeps using
    /// the sidebar's "Update" path, which already made its
    /// extrude-vs-revolve choice). `ContentView` ghosts the tool on this.
    var canExtrudeSelectedRegion: Bool {
        activeSketch != nil && selectedRegion != nil && !isEditingExistingSketch
    }

    /// Extrudes the *selected region* of the sketch currently being
    /// drawn/dimensioned (ROADMAP.md Phase 6a, replacing Phase 5c's
    /// tap-the-area-in-the-viewport popup with a sidebar tool).
    ///
    /// Deliberately does **not** end the sketch: extruding one region and
    /// then another to a different depth is the whole point of region
    /// selection, and that only works if the sketch is still there to select
    /// the second region in. The sketch is committed to `sketches` on the
    /// first extrude and re-used by ID after that, so several regions of one
    /// sketch produce several bodies all referring back to the same sketch.
    /// "Finish Sketch" is what leaves sketch mode now.
    func extrudeSelectedRegion() {
        commitRegionOperation { sketchID, region in
            .extrude(sketch: sketchID, region: region, distance: extrudeDistance, direction: extrudeDirection)
        }
    }

    /// ROADMAP.md U13 round 5 (Adam: "a cut that makes a hole through the
    /// object it's on"): the selected shape cut all the way through the body
    /// under the sketch, in one tap -- and through it still if the body gets
    /// thicker. A one-off: the next extrude is as it was.
    func cutThroughSelectedRegion() {
        let (result, direction) = (extrudeResult, extrudeDirection)
        extrudeResult = .cut
        extrudeDirection = .through
        extrudeSelectedRegion()
        extrudeResult = result
        extrudeDirection = direction
    }

    func revolveSelectedRegion() {
        commitRegionOperation { sketchID, region in
            .revolve(sketch: sketchID, region: region, axis: .datum(BuiltInDatum.worldXY), angle: revolveAngle)
        }
    }

    private func commitRegionOperation(
        _ makeOperation: (SketchID, SketchRegionRef) -> CadKernel.Operation
    ) {
        guard canExtrudeSelectedRegion,
              let sketch = activeSketch, !sketch.entities.isEmpty || !sketch.texts.isEmpty,
              let region = selectedRegion else { return }

        // Re-use the same `SketchID` across repeated extrudes of the same
        // active sketch, so region 2's body references the same sketch
        // region 1's does rather than silently duplicating it.
        let sketchID = editingSketchID ?? SketchID()
        editingSketchID = sketchID
        doc.setSketch(sketch, id: sketchID)

        // Deselect: the next extrude should be a deliberate "pick that face,
        // now this depth", not a second body from a still-armed selection.
        selection.clear()

        let operation = makeOperation(sketchID, region)
        var onFace = false
        if case .face = sketch.plane { onFace = true }
        let inward = extrudeDirection == .negative || extrudeDirection == .through
        let result = extrudeResult.resolved(outward: !inward, onFace: onFace)
        let tool = commitSketchSolid(operation, on: sketch.plane, result: result)
        reevaluate()
        if case .extrude = operation { selectExtrude(tool) }
        finishSketchIfFullyUsed(sketchID)
    }

    /// Adds a sketch-built solid as `result` says (ROADMAP.md Phase 6b, U6):
    /// a body of its own, or joined to / cut from the body it was drawn on.
    /// Returns the solid's own node. Join/cut need a target: the body whose
    /// face the sketch sits on (Phase 6l: the one the user pointed at), else
    /// the body that was selected when the sketch opened, else the most
    /// recently edited one; with no body at all there's nothing to join *to*,
    /// so it falls back to a new body rather than failing silently.
    @discardableResult
    private func commitSketchSolid(_ operation: CadKernel.Operation, on plane: SketchPlaneRef, result: ExtrudeResult) -> NodeID {
        if let existing = existingSolid(for: operation) {
            if let updated = updateSolid(existing, to: operation, result: result) { return updated }
            doc.removeStep(existing) // a different kind of result: made again below
        }
        let target: BodySummary?
        if case .face(let face) = plane {
            target = doc.body(containing: face.node)
        } else {
            target = sketchTargetBody.flatMap { base in bodies.first { $0.base == base } } ?? doc.mostRecentBody
        }
        guard let booleanOp = result.booleanOp, let target else {
            return doc.addBody(operation)
        }
        let tool = doc.addBody(operation, name: result == .cut ? "Cut" : "Join")
        doc.combine(booleanOp, target: target.head, tool: tool)
        return tool
    }

    /// The solid already built from `operation`'s sketch region, if any.
    /// Adam: "If I extrude text then click the text in the sketch again and
    /// extrude it, it extrudes twice and doesn't change the previous
    /// extrude" -- extruding a region again changes its extrusion instead.
    private func existingSolid(for operation: CadKernel.Operation) -> NodeID? {
        guard let (sketchID, region) = Self.sketchRegion(of: operation) else { return nil }
        var regions: [[ProfileSegment]]?
        func sameRegion(_ a: SketchRegionRef?, _ b: SketchRegionRef?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            if a.text != nil || b.text != nil { return a.text == b.text }
            if a.seedPoint == b.seedPoint { return true }
            // Two taps in the same shape land on different seeds.
            if regions == nil {
                regions = activeSketch.flatMap { sketch in
                    solvedSketch.flatMap { try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: $0) }
                } ?? []
            }
            guard let all = regions, let ra = SketchProfileBuilder.region(containing: a.seedPoint, in: all) else { return false }
            return ra == SketchProfileBuilder.region(containing: b.seedPoint, in: all)
        }
        return doc.historySteps.last { id in
            guard let op = doc.nodes[id]?.operation, let (otherSketch, otherRegion) = Self.sketchRegion(of: op) else { return false }
            return otherSketch == sketchID && sameRegion(region, otherRegion)
        }
    }

    private static func sketchRegion(of operation: CadKernel.Operation) -> (SketchID, SketchRegionRef?)? {
        switch operation {
        case .extrude(let id, let region, _, _), .revolve(let id, let region, _, _): return (id, region)
        default: return nil
        }
    }

    /// Changes `node` to `operation` and its boolean to `result`'s, in place
    /// -- or nil when that can't be done in place (a body of its own becoming
    /// a join or cut, or the reverse).
    private func updateSolid(_ node: NodeID, to operation: CadKernel.Operation, result: ExtrudeResult) -> NodeID? {
        // The boolean that took the solid -- or a step built on it -- as its tool.
        let boolean = doc.nodes.values.first { candidate in
            if case .boolean(_, _, let t) = candidate.operation { return doc.chain(endingAt: t).contains(node) }
            return false
        }
        switch (boolean, result.booleanOp) {
        case (nil, nil):
            doc.replaceOperation(of: node, with: operation)
        case (let boolean?, let op?):
            guard case .boolean(_, let target, let t) = boolean.operation else { return nil }
            doc.replaceOperation(of: node, with: operation)
            doc.replaceOperation(of: boolean.id, with: .boolean(op: op, target: target, tool: t))
        default:
            return nil
        }
        return node
    }

    /// A shape already extruded, tapped again: the panel shows its distance
    /// and direction, so Update changes what's there rather than turning a
    /// cut into a join with the last-used settings.
    private func showSelectedRegionSettings() {
        guard let sketchID = editingSketchID, let region = selectedRegion,
              let node = existingSolid(for: .extrude(sketch: sketchID, region: region, distance: 1, direction: .positive)),
              let operation = doc.nodes[node]?.operation else { return }
        switch operation {
        case .extrude(_, _, let distance, let direction):
            sketchOpMode = .extrude
            extrudeDistance = distance
            extrudeDirection = direction
        case .revolve(_, _, _, let angle):
            sketchOpMode = .revolve
            revolveAngle = angle
        default:
            break
        }
    }

    /// Whether the selected region was extruded or revolved already, so its
    /// button changes that rather than making another.
    var selectedRegionIsBuilt: Bool {
        guard let sketchID = editingSketchID, let region = selectedRegion else { return false }
        // Asked twice per tool-panel update, and each answer scanned the
        // history and built the sketch's regions (HANDOFF 6.2.8).
        let key = RegionBuiltKey(sketch: sketchID, region: region, sketchRevision: sketchRevision, docRevision: docRevision)
        if let cached = regionBuiltCache, cached.key == key { return cached.built }
        let built = existingSolid(for: .extrude(sketch: sketchID, region: region, distance: 1, direction: .positive)) != nil
        regionBuiltCache = (key, built)
        return built
    }

    private struct RegionBuiltKey: Equatable {
        let sketch: SketchID
        let region: SketchRegionRef
        let sketchRevision: Int
        let docRevision: Int
    }

    /// Leaves sketch mode once every closed region of the sketch has been
    /// extruded or revolved. The sketch used to stay open for good, and a
    /// sketch that's open ignores taps on the model's faces -- so after
    /// extruding a circle there was no way to pick the new top face to draw
    /// on. A sketch with regions still to do stays open, which is what lets
    /// several regions go to different depths (Phase 6a).
    private func finishSketchIfFullyUsed(_ sketchID: SketchID) {
        guard let sketch = activeSketch, let solved = solvedSketch else { return }
        // A sketch of only text has no regions to build (round 3: such a
        // sketch never closed, so its extrusion's editor never showed).
        let regions: [[ProfileSegment]]
        // Only construction lines (text's boxes) make no shapes, like none.
        if sketch.entities.keys.allSatisfy({ sketch.construction.contains($0) }) {
            regions = []
        } else {
            guard let built = try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved) else { return }
            regions = built
        }
        guard !regions.isEmpty || !sketch.texts.isEmpty else { return }
        let used: [SketchRegionRef] = doc.nodes.values.compactMap { node in
            switch node.operation {
            case .extrude(let id, let region, _, _), .revolve(let id, let region, _, _):
                return id == sketchID ? region : nil
            default:
                return nil
            }
        }
        let remaining = regions.filter { region in
            // A seed means the smallest region round it (round 4): inside
            // a rectangle inside a circle, the rectangle -- not the circle too.
            !used.contains { $0.text == nil && SketchProfileBuilder.region(containing: $0.seedPoint, in: regions) == region }
        }
        let textsLeft = sketch.texts.keys.filter { id in !used.contains { $0.text == id } }
        if remaining.isEmpty && textsLeft.isEmpty { finishSketch() }
    }



    // MARK: - Measurements (ROADMAP.md Phase 6j)

    private var measurements: [MeasurementID: ModelMeasurement] { doc.measurements }
    /// The Measure tool's prompt; the picks themselves are the selection
    /// (`AppModel+Selection.swift`).
    @Published var measureMessage: String?
    /// The gap or overlap of the last two bodies measured (HANDOFF 6.6.4).
    @Published var measuredBodiesReport: [String] = []

    struct MeasureLine {
        let points: [SIMD3<Float>]
        /// 0 = fixed (same body), 1 = editable (between bodies), 2 = pending pick.
        let tag: UInt32
    }

    struct MeasureLabelGeometry: Equatable, Identifiable {
        let id: MeasurementID
        let anchor: SIMD3<Float>
        let text: String
        let editable: Bool
    }

    struct MeasurementRow: Identifiable {
        let id: MeasurementID
        let value: Double
        let editable: Bool
    }

    private var resolvedMeasurements: [(id: MeasurementID, measurement: ModelMeasurement, resolved: ResolvedMeasurement)] {
        let doc = doc
        return measurements.values
            .sorted { $0.id.uuid.isOrdered(before: $1.id.uuid) }
            .compactMap { m in
                guard doc.nodes[m.a.node] != nil, doc.nodes[m.b.node] != nil,
                      let r = MeasurementResolver.resolve(m, in: doc) else { return nil }
                return (m.id, m, r)
            }
    }

    var measurementRows: [MeasurementRow] {
        resolvedMeasurements.map { MeasurementRow(id: $0.id, value: $0.resolved.value, editable: !$0.resolved.isFixed) }
    }

    var measurementLabels: [MeasureLabelGeometry] {
        resolvedMeasurements.map { item in
            let r = item.resolved
            let mid = SIMD3<Float>(Float((r.start.x + r.end.x) / 2), Float((r.start.y + r.end.y) / 2), Float((r.start.z + r.end.z) / 2))
            return MeasureLabelGeometry(id: item.id, anchor: mid, text: LengthUnit.current.formatFixed(r.value), editable: !r.isFixed)
        }
    }

    var measurementLines: [MeasureLine] {
        func f(_ p: Point3) -> SIMD3<Float> { SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) }
        /// A small 3-axis cross marking a picked spot.
        func cross(_ p: Point3, _ size: Double) -> [[SIMD3<Float>]] {
            [[f(Point3(x: p.x - size, y: p.y, z: p.z)), f(Point3(x: p.x + size, y: p.y, z: p.z))],
             [f(Point3(x: p.x, y: p.y - size, z: p.z)), f(Point3(x: p.x, y: p.y + size, z: p.z))],
             [f(Point3(x: p.x, y: p.y, z: p.z - size)), f(Point3(x: p.x, y: p.y, z: p.z + size))]]
        }
        var lines: [MeasureLine] = []
        for item in resolvedMeasurements {
            let r = item.resolved, tag: UInt32 = r.isFixed ? 0 : 1
            lines.append(MeasureLine(points: [f(r.start), f(r.end)], tag: tag))
            // Arrowheads: two short strokes back from each end.
            let u = r.direction
            let helper = abs(u.x) < 0.9 ? Vector3(x: 1, y: 0, z: 0) : Vector3(x: 0, y: 1, z: 0)
            let side = u.cross(helper).normalized
            let size = min(max(r.value * 0.06, 0.8), 4)
            for (tip, sign) in [(r.start, 1.0), (r.end, -1.0)] {
                for s in [-1.0, 1.0] {
                    let back = Point3(
                        x: tip.x + (u.x * sign + side.x * s * 0.4) * size,
                        y: tip.y + (u.y * sign + side.y * s * 0.4) * size,
                        z: tip.z + (u.z * sign + side.z * s * 0.4) * size)
                    lines.append(MeasureLine(points: [f(tip), f(back)], tag: tag))
                }
            }
            // Extension lines from the picked spots, where they differ from the ends.
            let m = item.measurement
            for (ref, end) in [(m.a, r.start), (m.b, r.end)] {
                let o = MeasurementResolver.worldPoint(ref, in: doc)
                if abs(o.x - end.x) + abs(o.y - end.y) + abs(o.z - end.z) > 1e-6 {
                    lines.append(MeasureLine(points: [f(o), f(end)], tag: tag))
                }
            }
        }
        if let first = measureFirst {
            let p = MeasurementResolver.worldPoint(first, in: doc)
            for stroke in cross(p, 1.5) { lines.append(MeasureLine(points: stroke, tag: 2)) }
        }
        return lines
    }

    func deleteMeasurement(_ id: MeasurementID) {
        guard doc.measurements.removeValue(forKey: id) != nil else { return }
        reevaluate()
    }

    /// Edit a between-bodies measurement by moving the second body so it reads
    /// `value`. A fixed (same-body) measurement can't be edited.
    func setMeasurement(_ id: MeasurementID, to value: Double) {
        guard value.isFinite, let m = measurements[id],
              let edit = MeasurementResolver.edit(m, to: value, in: doc),
              let body = bodies.first(where: { $0.head == edit.body }) else { return }
        let move = Matrix4.translation(dx: edit.delta.x, dy: edit.delta.y, dz: edit.delta.z) * doc.trailingMove(of: body.head)
        guard doc.setMove(move, onBody: body.head) != nil else { return }
        reevaluate()
    }

    // MARK: - Drag glyphs (ROADMAP.md Phase U5, every number since U8)

    /// What a drag glyph drives.
    enum DragHandleKind: Hashable {
        /// The selected extrusion's length (Phase 6e).
        case extrudeEdit
        /// The one selected region of the open sketch, not yet extruded.
        case regionExtrude
        /// The selected flat face, pushed or pulled (Push/Pull tool).
        case pushPull
        /// A fillet's radius or a chamfer's distance (U8).
        case filletRadius
        /// A box's width (0), depth (1) or height (2) -- the Box tool's
        /// preview, or a box step open in History (U8).
        case boxSize(axis: Int)
        case cylinderDiameter
        case cylinderHeight
        /// The Plane tool's offset (U8).
        case planeOffset
        /// A linear pattern's spacing, a face's offset, the section plane (U11).
        case patternSpacing
        case offsetFace
        case sectionOffset

        /// The accessibility identifier of its arrow (`<id>.value` is its readout).
        var identifier: String {
            switch self {
            case .extrudeEdit: return "extrudeArrow"
            case .regionExtrude: return "regionArrow"
            case .pushPull: return "pushPullArrow"
            case .filletRadius: return "filletArrow"
            case .boxSize(let axis): return "boxArrow.\(["x", "y", "z"][axis])"
            case .cylinderDiameter: return "cylinderArrow.diameter"
            case .cylinderHeight: return "cylinderArrow.height"
            case .planeOffset: return "planeArrow"
            case .patternSpacing: return "patternArrow"
            case .offsetFace: return "offsetFaceArrow"
            case .sectionOffset: return "sectionArrow"
            }
        }

        /// What its readout's numpad is titled.
        var title: String {
            switch self {
            case .extrudeEdit, .regionExtrude, .pushPull: return "Distance"
            case .filletRadius: return "Radius"
            case .boxSize(let axis): return ["Width (X)", "Depth (Y)", "Height (Z)"][axis]
            case .cylinderDiameter: return "Diameter"
            case .cylinderHeight: return "Height"
            case .planeOffset, .sectionOffset: return "Offset"
            case .patternSpacing: return "Spacing"
            case .offsetFace: return "Distance"
            }
        }

        /// Whether the glyph moves a face square to its arrow, so it can line
        /// that face up with other geometry (U12); a radius only snaps to
        /// round numbers.
        var snapsToGeometry: Bool {
            switch self {
            case .filletRadius, .cylinderDiameter: return false
            default: return true
            }
        }

        /// Whether the glyph's anchor is the face where it started (value 0)
        /// rather than where the value has it now.
        var anchorIsWhereValueIsZero: Bool {
            switch self {
            case .regionExtrude, .pushPull, .offsetFace: return true
            default: return false
            }
        }

        /// Whether a drag edits the document (one undo step) rather than a
        /// tool's own setting or an uncommitted preview.
        var editsDocument: Bool {
            switch self {
            case .planeOffset, .sectionOffset: return false
            default: return true
            }
        }
    }

    /// One glyph on the canvas: dragged along `axis` it sets `value` (mm).
    /// `outline` is the face it drives, world space: the glyph is placed
    /// outside its projection, never on it (U5 item 3; Phase 6l's fixed
    /// standoff put it on the face you'd tap next).
    struct DragHandleGeometry: Equatable {
        let kind: DragHandleKind
        let anchor: SIMD3<Float>
        let axis: SIMD3<Float>
        let symmetric: Bool
        let outline: [SIMD3<Float>]
        /// Signed for push/pull and region extrude (out positive), a length
        /// for an extrusion being edited.
        let value: Double
        /// The smallest value a drag may set, if any (a size can't go negative).
        var minimum: Double? = nil
    }

    var dragHandles: [DragHandleGeometry] {
        if activeSketchIsPresent { return regionHandle.map { [$0] } ?? [] }
        // The section plane's glyph (U11) rides along with whatever else shows.
        return toolHandles + (sectionHandle.map { [$0] } ?? [])
    }

    private var toolHandles: [DragHandleGeometry] {
        switch activeTool {
        case .pushPull?:
            // One tool since U13: a flat face pushes/pulls, a curved one offsets.
            if let face = pushPullFace { return pushPullHandle(face).map { [$0] } ?? [] }
            return offsetFaceHandle.map { [$0] } ?? []
        case .fillet?: return filletToolHandle.map { [$0] } ?? []
        case .box?, .cylinder?: return primitivePreviewHandles
        case .plane?: return planeOffsetHandle.map { [$0] } ?? []
        case .pattern?: return patternSpacingHandle.map { [$0] } ?? []
        default: break
        }
        if let e = extrudeHandleGeometry {
            return [DragHandleGeometry(kind: .extrudeEdit, anchor: e.anchor, axis: e.axis, symmetric: e.symmetric,
                                       outline: extrudeEndOutline ?? [], value: extrudeEditDistance)]
        }
        return editingStepHandles
    }

    func dragHandle(_ kind: DragHandleKind) -> DragHandleGeometry? {
        dragHandles.first { $0.kind == kind }
    }

    // Region extrude

    private var regionHandle: DragHandleGeometry? {
        guard canExtrudeSelectedRegion, resolvedSelectedRegions.count == 1, let datum = sketchDatum else { return nil }
        let points = resolvedSelectedRegions[0].loops.flatMap { $0 }
        guard !points.isEmpty else { return nil }
        func world(_ p: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: p)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        let sum = points.reduce(Point2.zero) { Point2(x: $0.x + $1.x, y: $0.y + $1.y) }
        let centre = world(Point2(x: sum.x / Double(points.count), y: sum.y / Double(points.count)))
        // Only its convex hull (HANDOFF 6.2.7): the outline is only there to
        // size the arrow's clearance -- the farthest point on screen -- and
        // that's always a hull corner. A text's ~5k points were converted
        // here on every update, then all projected on every frame.
        let outline = SketchGeometry.convexHull(points).map(world)
        let n = datum.normal
        let live: Double
        if let tool = regionDragTool, case .extrude(_, _, let d, let dir)? = doc.nodes[tool]?.operation {
            live = dir == .negative ? -d : d
        } else {
            live = 0
        }
        return DragHandleGeometry(kind: .regionExtrude, anchor: centre,
                                  axis: SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)), symmetric: false,
                                  outline: outline, value: live)
    }

    // Push/pull

    /// The face Push/Pull acts on: the one selected flat face.
    var pushPullFace: (base: NodeID, point: Point3, normal: Vector3)? {
        guard selection.count == 1, case .face(let base, let point, let normal?) = selection.items[0] else { return nil }
        return (base, point, normal)
    }

    /// The push/pull distance currently on the selected face's body, if this
    /// tool session made one.
    var pushPullDistance: Double {
        guard let node = pushPullNode, case .pushPull(_, _, _, let d)? = doc.nodes[node]?.operation else { return 0 }
        return d
    }

    private func pushPullHandle(_ face: (base: NodeID, point: Point3, normal: Vector3)) -> DragHandleGeometry? {
        let n = face.normal
        var outline: [SIMD3<Float>] = []
        // The arrow sits at the face's middle; the selection names the face by
        // a point on it, which can be anywhere on it.
        var anchor = face.point
        if let body = bodies.first(where: { $0.base == face.base }),
           let range = bodyRanges.first(where: { $0.nodeID == body.head }), let mesh,
           let plane = try? range.shape.planarFace(nearestTo: face.point, facing: face.normal) {
            let local = plane.faceIndex
            anchor = plane.origin
            let id = UInt32(range.faces.lowerBound + local)
            // U13: this ran a pass over every vertex of the whole model each
            // time the handles were read -- several times per SwiftUI update
            // and every frame of a drag. Kept until the mesh or the face changes.
            if let cached = faceOutlineCache, cached.meshRevision == meshRevision, cached.faceID == id {
                outline = cached.outline
            } else {
                for v in 0..<mesh.vertexCount where mesh.faceIds[v] == id {
                    outline.append(SIMD3<Float>(mesh.vertices[v * 3], mesh.vertices[v * 3 + 1], mesh.vertices[v * 3 + 2]))
                }
                faceOutlineCache = (meshRevision, id, outline)
            }
        }
        return DragHandleGeometry(kind: .pushPull, anchor: f(anchor),
                                  axis: SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)), symmetric: false,
                                  outline: outline, value: pushPullDistance)
    }

    /// Re-applies a push/pull of `distance` from the snapshot: the session's
    /// step updated in place, or one appended to the face's body.
    private func applyPushPull(_ distance: Double) {
        guard let face = pushPullFace else { return }
        if let node = pushPullNode, case .pushPull(let input, let p, let nrm, _)? = doc.nodes[node]?.operation {
            doc.replaceOperation(of: node, with: .pushPull(node: input, point: p, normal: nrm, distance: distance))
        } else if abs(distance) >= Self.minExtrudeDistance, let body = bodies.first(where: { $0.base == face.base }) {
            pushPullNode = doc.appendStep(.pushPull(node: body.head, point: face.point, normal: face.normal, distance: distance))
            pushPullSessionBody = face.base
        }
    }

    /// The push/pull step belongs to the face that made it: picking another
    /// face, or putting the tool down, starts afresh.
    func endPushPullSessionIfNeeded() {
        guard pushPullNode != nil else { return }
        if activeTool != .pushPull || pushPullFace?.base != pushPullSessionBody || doc.nodes[pushPullNode!] == nil {
            pushPullNode = nil
            pushPullSessionBody = nil
        }
    }

    // One drag, one undo step

    /// Starts a glyph drag: the document as it is now is the base every
    /// update re-applies from, so a drag that crosses zero (join turning into
    /// cut, push into pull) is just a different result, not an edit of one.
    func beginDragHandle(_ kind: DragHandleKind) {
        guard let handle = dragHandle(kind) else { return }
        dragSnapshot = doc
        glyphDrag = GlyphDragState(start: kind.anchorIsWhereValueIsZero ? 0 : handle.value, anchor: handle.anchor, axis: handle.axis,
                                   scale: handle.symmetric ? 0.5 : 1,
                                   targets: kind.snapsToGeometry ? glyphSnapTargets() : [])
        if kind == .regionExtrude { regionDragSketchID = editingSketchID ?? SketchID() }
        if kind.editsDocument && primitivePreviewNode == nil { history.beginCoalescing() }
        interaction.send(.beginHandleDrag(.extrude))
    }

    /// `speed` (pt/s) and `pointsPerMM` come from a finger drag, which snaps
    /// (U12); a typed value (`speed` nil) is taken as it is.
    func updateDragHandle(_ kind: DragHandleKind, value rawValue: Double, speed: Double? = nil, pointsPerMM: Double = 2) {
        guard let handle = dragHandle(kind), let snapshot = dragSnapshot else { return }
        let snappedValue = speed.map { snappedGlyph(rawValue, speed: $0, pointsPerMM: pointsPerMM) } ?? rawValue
        let value = handle.minimum.map { max($0, snappedValue) } ?? snappedValue
        switch kind {
        case .extrudeEdit:
            let clamped = max(Self.minExtrudeDistance, value)
            guard mutateSelectedExtrude({ d, _ in d = clamped }) else { return }
            extrudeEditDistance = clamped
        case .regionExtrude:
            doc = snapshot
            regionDragTool = nil
            applyRegionExtrude(value)
        case .pushPull:
            doc = snapshot
            if let node = pushPullNode, snapshot.nodes[node] == nil { pushPullNode = nil }
            applyPushPull(value)
        case .filletRadius:
            doc = snapshot
            applyFilletHandle(value)
        case .boxSize, .cylinderDiameter, .cylinderHeight:
            applySizeHandle(kind, value: value)
        case .planeOffset:
            newPlaneOffset = value
            return
        case .sectionOffset:
            section?.offset = value
            return
        case .patternSpacing:
            doc = snapshot
            if let node = patternSessionNode, snapshot.nodes[node] == nil { patternSessionNode = nil }
            patternSpacing = value
            if let node = patternSessionNode, case .pattern(let input, _)? = doc.nodes[node]?.operation {
                doc.replaceOperation(of: node, with: .pattern(node: input, pattern: patternSpec))
            } else if let body = modifyBody {
                patternSessionNode = doc.appendStep(.pattern(node: body.head, pattern: patternSpec))
            }
        case .offsetFace:
            doc = snapshot
            if let node = offsetFaceNode, snapshot.nodes[node] == nil { offsetFaceNode = nil }
            applyOffsetFace(value)
        }
        if primitivePreviewNode == nil { history.update(doc) }
        evaluateAndAutosave()
    }

    func endDragHandle(_ kind: DragHandleKind) {
        guard dragSnapshot != nil else { return }
        dragSnapshot = nil
        glyphDrag = nil
        snapGuideLines = []
        if kind.editsDocument && primitivePreviewNode == nil {
            history.endCoalescing()
            canUndo = history.canUndo
            canRedo = history.canRedo
        }
        if interaction.isDraggingHandle { interaction.send(.endHandleDrag) }
        refreshModelSelection() // held still during the drag
        if kind == .regionExtrude { finishRegionDrag() }
    }

    /// Every vertex and edge midpoint drawn (and the origin): what a glyph's
    /// face can line up with (U12). Unlike Move's targets these include the
    /// glyph's own body -- pulling a face flush with another face of the same
    /// part is the commonest case.
    func glyphSnapTargets() -> [Point3] {
        var points: [Point3] = [.zero]
        guard let edges else { return points }
        var seen: Set<[Int]> = []
        for polyline in edges.polylines where polyline.pointCount > 0 {
            for i in [0, polyline.pointCount - 1, polyline.pointCount / 2] {
                let p = Point3(x: Double(polyline.points[i * 3]), y: Double(polyline.points[i * 3 + 1]), z: Double(polyline.points[i * 3 + 2]))
                if seen.insert([Int((p.x * 1000).rounded()), Int((p.y * 1000).rounded()), Int((p.z * 1000).rounded())]).inserted {
                    points.append(p)
                }
            }
        }
        return points
    }

    /// A glyph drag's value snapped (`GlyphSnap`): flush with geometry, else a
    /// round number -- unless the finger is moving slowly (the same hold-off
    /// Move's arrows have), with a dotted guide to what it lined up with.
    private func snappedGlyph(_ raw: Double, speed: Double, pointsPerMM: Double) -> Double {
        snapGuideLines = []
        guard let drag = glyphDrag, speed >= Self.moveSnapHoldOffSpeed else { return raw }
        let anchor = Point3(x: Double(drag.anchor.x), y: Double(drag.anchor.y), z: Double(drag.anchor.z))
        let axis = Vector3(x: Double(drag.axis.x), y: Double(drag.axis.y), z: Double(drag.axis.z))
        let result = GlyphSnap.snap(raw: raw, start: drag.start, anchor: anchor, axis: axis, scale: drag.scale,
                                    targets: drag.targets, threshold: Self.moveSnapPoints / max(pointsPerMM, 0.01),
                                    step: GlyphSnap.step(pointsPerMM: pointsPerMM, unit: .current))
        if let target = result.target {
            let moved = drag.anchor + simd_normalize(drag.axis) * Float((result.value - drag.start) * drag.scale)
            snapGuideLines = Self.dashed(from: f(target), to: moved)
        }
        return result.value
    }

    /// A typed value for the glyph -- one undo step.
    func setDragHandleValue(_ kind: DragHandleKind, _ value: Double) {
        guard value.isFinite, dragHandle(kind) != nil else { return }
        beginDragHandle(kind)
        updateDragHandle(kind, value: value)
        endDragHandle(kind)
    }

    private func applyRegionExtrude(_ value: Double) {
        guard abs(value) >= Self.minExtrudeDistance, let sketch = activeSketch, let region = selectedRegion,
              let sketchID = regionDragSketchID else { return }
        doc.setSketch(sketch, id: sketchID)
        var onFace = false
        if case .face = sketch.plane { onFace = true }
        let outward = value > 0
        let op = CadKernel.Operation.extrude(sketch: sketchID, region: region, distance: abs(value),
                                             direction: outward ? .positive : .negative)
        regionDragTool = commitSketchSolid(op, on: sketch.plane,
                                           result: extrudeResult.resolved(outward: outward, onFace: onFace))
    }

    private func finishRegionDrag() {
        defer { regionDragTool = nil }
        guard let tool = regionDragTool, doc.nodes[tool] != nil, let sketchID = regionDragSketchID else { return }
        editingSketchID = sketchID
        selection.clear()
        selectExtrude(tool)
        finishSketchIfFullyUsed(sketchID)
    }

    /// The far end of the selected extrusion's region, for placing its arrow.
    private var extrudeEndOutline: [SIMD3<Float>]? {
        guard let step = selectedExtrude, let e = extrudeHandleGeometry,
              case .extrude(let sketchID, let region, _, _) = step.operation,
              let sketch = sketches[sketchID], let solved = try? SketchSolver.solve(sketch),
              let regions = try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved),
              let datum = try? SketchPlaneResolver.datum(for: sketch.plane, datums: doc.datums, shapeForNode: { [evaluatedShapes] node in
                  guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
                  return shape
              }) else { return nil }
        let match = region.flatMap { r in SketchProfileBuilder.region(containing: r.seedPoint, in: regions) } ?? regions.first
        guard let match, let base = Self.worldOutline(of: match, datum: datum), !base.isEmpty else { return nil }
        let centre = base.reduce(SIMD3<Float>.zero, +) / Float(base.count)
        let shift = e.anchor - centre
        return base.map { $0 + shift }
    }

    // MARK: - Extrusion editing (ROADMAP.md Phase 6e)

    /// Where an extrusion lives, for the list's label.
    struct ExtrusionRow: Identifiable {
        let step: FeatureStep
        let role: String
        var id: NodeID { step.nodeID }
    }

    /// Every extrusion in the document, including the ones a Join/Cut folded
    /// into a boolean -- they're no body's primary chain. Labelled with the
    /// body each one is part of.
    var extrusions: [ExtrusionRow] {
        let live = bodies
        return doc.historySteps.compactMap { id in
            guard let node = doc.nodes[id], case .extrude = node.operation,
                  let body = doc.body(containing: id) ?? live.first(where: { $0.steps.contains(id) }) else { return nil }
            let role = body.steps.contains(id) ? body.name : "Join / Cut in \(body.name)"
            return ExtrusionRow(step: FeatureStep(nodeID: id, operation: node.operation), role: role)
        }
    }

    var selectedExtrude: FeatureStep? {
        guard let selectedExtrudeID else { return nil }
        return extrusions.first { $0.id == selectedExtrudeID }?.step
    }

    /// Whether the selected extrusion's sketch sits on a body face -- picks
    /// the "Out/Into" vs "Up/Down" wording for its direction.
    var selectedExtrudeIsOnFace: Bool {
        guard let step = selectedExtrude, case .extrude(let sketchID, _, _, _) = step.operation,
              let plane = sketches[sketchID]?.plane, case .face = plane else { return false }
        return true
    }

    func selectExtrude(_ id: NodeID?) {
        if let id, id != selectedExtrudeID { notePanelOpened() }
        selectedExtrudeID = id
        if let step = selectedExtrude, case .extrude(_, _, let distance, _) = step.operation {
            extrudeEditDistance = distance
        }
    }

    /// World-space anchor + unit axis of the selected extrusion's far end,
    /// where the drag arrow sits. Derived from the same sketch plane the
    /// evaluator extrudes from (local +Z of the datum, symmetric ending at
    /// +distance/2), so the arrow is on the geometry it controls.
    struct ExtrudeHandleGeometry: Equatable {
        let anchor: SIMD3<Float>
        let axis: SIMD3<Float>
        let symmetric: Bool
    }

    var extrudeHandleGeometry: ExtrudeHandleGeometry? {
        guard let step = selectedExtrude,
              case .extrude(let sketchID, let region, let distance, let direction) = step.operation,
              direction != .through, // all the way through: no depth to drag
              let sketch = sketches[sketchID],
              let datum = try? SketchPlaneResolver.datum(
                  for: sketch.plane, datums: doc.datums,
                  shapeForNode: { [evaluatedShapes] node in
                      guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
                      return shape
                  })
        else { return nil }

        let local: Point2
        if let seed = region?.seedPoint {
            local = seed
        } else if !sketch.points.isEmpty {
            let all = sketch.points.values
            local = Point2(x: all.map(\.x).reduce(0, +) / Double(all.count),
                           y: all.map(\.y).reduce(0, +) / Double(all.count))
        } else {
            return nil
        }
        let sign: Double = direction == .negative ? -1 : 1
        let reach = distance * (direction == .symmetric ? 0.5 : 1) * sign
        let base = datum.worldPoint(from: local)
        let normal = datum.normal
        return ExtrudeHandleGeometry(
            anchor: SIMD3<Float>(Float(base.x + normal.x * reach), Float(base.y + normal.y * reach), Float(base.z + normal.z * reach)),
            axis: SIMD3<Float>(Float(normal.x * sign), Float(normal.y * sign), Float(normal.z * sign)),
            symmetric: direction == .symmetric)
    }

    /// Changes the selected extrusion in place; false if it isn't an extrusion.
    @discardableResult
    private func mutateSelectedExtrude(_ change: (inout Double, inout ExtrudeDirection) -> Void) -> Bool {
        guard let id = selectedExtrudeID,
              case .extrude(let sketch, let region, var distance, var direction)? = doc.nodes[id]?.operation else { return false }
        change(&distance, &direction)
        doc.replaceOperation(of: id, with: .extrude(sketch: sketch, region: region, distance: distance, direction: direction))
        return true
    }

    static let minExtrudeDistance = 0.1

    /// Typed distance -- one undo step.
    func applyExtrudeDistance(_ distance: Double) {
        guard distance.isFinite else { return }
        let clamped = max(Self.minExtrudeDistance, distance)
        guard mutateSelectedExtrude({ d, _ in d = clamped }) else { return }
        extrudeEditDistance = clamped
        reevaluate()
    }

    func setSelectedExtrudeDirection(_ direction: ExtrudeDirection) {
        guard mutateSelectedExtrude({ _, dir in dir = direction }) else { return }
        reevaluate()
    }

    /// Starts a dimension drag from `ContentView`'s label overlay (ROADMAP.md
    /// Phase 5h) rather than a raw touch grab -- the label is a SwiftUI
    /// view sitting on top of `MetalView` and never receives raw touches at
    /// all, so dragging *it* needs its own entry point into the same
    /// `sketchTouchMoved`/`sketchTouchEnded` machinery `sketchTouchBegan`'s
    /// `.dimension` case already drives for a grab on the line itself.
    func beginDimensionDrag(for entityID: SketchEntityID) {
        noteSketchGesture(active: true) // ends in sketchTouchEnded / Cancelled
        draggedDimensionEntityID = entityID
        dimensionDragMoved = true // the label's own gesture already passed its tap threshold
        interaction.send(.beginHandleDrag(.dimension))
    }

    /// Called from `MetalView`'s raw-touch plumbing (SS7.2) with a point
    /// already un-projected onto the sketch plane and expressed in the
    /// sketch's own local 2D coordinates (`Datum.localCoordinates(of:)`).
    /// `grabbedTarget` (ROADMAP.md Phase 5e, widened Phase 5g) is non-nil
    /// exactly when `MetalView.Coordinator`'s hit-test found an existing
    /// sketch point or dimension under this touch -- the only way this
    /// fires at all while `toolMode == .none`, since raw touches are
    /// otherwise only routed here while a draw tool is armed.
    func sketchTouchBegan(_ point: Point2, grabbedTarget: SketchGrabTarget?) {
        noteSketchGesture(active: true)
        switch grabbedTarget {
        case .point(let pointID):
            draggedPointID = pointID
            dragLiveSolve = nil
            dragStartPosition = activeSketchPointPositions[pointID]
            dragTouchStart = point
            didUnsnapCurrentDrag = false
            interaction.send(.beginHandleDrag(.sketchPoint))
            return
        case .dimension(let entityID):
            draggedDimensionEntityID = entityID
            dimensionDragMoved = false
            dragTouchStart = point
            interaction.send(.beginHandleDrag(.dimension))
            return
        case .selection:
            beginSelectionMove(at: point)
            interaction.send(.beginHandleDrag(.sketchSelection))
            return
        case nil:
            break
        }
        guard activeSketch != nil, toolMode != .none else { return }
        lastStrokePoint = point
        strokeRawStart = point
        let start = snapped(point)
        strokeStart = start.position
        strokeStartSnap = start.pointID
        updateLivePreview(current: point)
    }

    func sketchTouchMoved(_ point: Point2) {
        if selectionMove != nil {
            previewSelectionMove(to: point)
            return
        }
        if let draggedDimensionEntityID {
            if !dimensionDragMoved, let dragTouchStart, dragTouchStart.distance(to: point) <= tapVsDragDistance { return }
            dimensionDragMoved = true
            updateDimensionPlacement(for: draggedDimensionEntityID, towardTouch: point)
            return
        }
        if let draggedPointID {
            if let dragTouchStart, !didUnsnapCurrentDrag,
               dragTouchStart.distance(to: point) <= tapVsDragDistance { return } // not a drag yet -- may still be a tap
            if !didUnsnapCurrentDrag, let dragStartPosition,
               dragStartPosition.distance(to: point) > unsnapDragDistance {
                didUnsnapCurrentDrag = true
                if var sketch = activeSketch {
                    removeCoincidentConstraints(for: draggedPointID, in: &sketch)
                    activeSketch = sketch
                }
            }
            snapCandidatePointID = nearestOtherSolvedPoint(to: point, excluding: draggedPointID, within: snapRadius)
            updateDragPreviewGeometry(draggedPointID: draggedPointID, previewPosition: point)
            return
        }
        guard strokeStart != nil else { return }
        lastStrokePoint = point
        updateLivePreview(current: point)
    }

    /// Whether a pen stroke is being drawn right now.
    var strokeInProgress: Bool { strokeStart != nil }

    /// Redraws the stroke preview where it is (a length was typed).
    func refreshLivePreview() {
        if let lastStrokePoint, strokeStart != nil { updateLivePreview(current: lastStrokePoint) }
    }

    /// Repositions a line entity's dimension by resolving the touch into the
    /// line's own frame (ROADMAP.md Phase 5g, widened Phase 5i): the
    /// perpendicular component moves the whole annotation off the geometry,
    /// the along-the-line component slides the number between the two
    /// arrowheads. The along component is clamped to the segment so the
    /// number can never be flung outside the dimension it belongs to. No
    /// solver involvement (dimension position doesn't affect geometry), so
    /// this can run every `touchMoved` frame at zero cost, unlike
    /// point-dragging's cheap-preview/real-solve split.
    private func updateDimensionPlacement(for entityID: SketchEntityID, towardTouch point: Point2) {
        guard let sketch = activeSketch, let solved = solvedSketch,
              case .line(let p1, let p2) = sketch.entities[entityID],
              let a = solved.points[p1], let b = solved.points[p2] else { return }
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        let len = lengthSquared.squareRoot()
        guard len > 1e-6 else { return }
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        let toTouchX = point.x - a.x, toTouchY = point.y - a.y
        dimensionPlacements[entityID] = DimensionPlacement(
            perpendicular: toTouchX * nx + toTouchY * ny,
            alongFraction: min(1, max(0, (toTouchX * ux + toTouchY * uy) / len)))
        updateSketchRenderGeometry()
    }

    /// A touch that barely moved is a tap, not a drag -- Phase 5 repurposes
    /// that (previously silently-discarded, see the old
    /// `start.distance(to: end) > 1e-6` guard) into "select the nearest
    /// existing entity for dimensioning" instead of drawing a new one.
    func sketchTouchEnded(_ point: Point2) {
        defer { noteSketchGesture(active: false) }
        if selectionMove != nil {
            commitSelectionMove(endingAt: point)
            endSketchHandleDrag()
            return
        }
        if draggedDimensionEntityID != nil {
            // A drag has nothing left to commit -- `updateDimensionPlacement`
            // already wrote the live value on every move. A grab that never
            // moved was a tap -- and an inline dimension lies on its line, so
            // it's a tap on the line, toggling it like any canvas tap. (It used
            // to select the dimension alone, so tapping lines could never build
            // up a multi-selection: found by UI test, U4.)
            if !dimensionDragMoved { sketchTapped(dragTouchStart ?? point) }
            draggedDimensionEntityID = nil
            endSketchHandleDrag()
            return
        }
        if let draggedPointID {
            let moved = dragTouchStart.map { $0.distance(to: point) > tapVsDragDistance } ?? true
            if moved || didUnsnapCurrentDrag {
                commitPointDrag(draggedPointID: draggedPointID, finalPosition: point)
            } else if let start = dragTouchStart, tappablePoint(near: start)?.0 != draggedPointID,
                      let target = sketchTapTarget(at: start), target.isEntityOrText {
                // Grabbed from a little way along a side: a tap there is a
                // tap on the side, not its corner -- and one on a text's
                // letters, grabbing its middle point, is a tap on the text.
                sketchTapped(start)
                updateSketchRenderGeometry()
            } else {
                // A tap on a point toggles it in the selection (two points
                // -> their distance, U1/U4's selection-based dimensions).
                selection.tap(.sketchPoint(draggedPointID))
                updateSketchRenderGeometry()
            }
            self.draggedPointID = nil
            dragStartPosition = nil
            snapCandidatePointID = nil
            sketchSnapHighlight = nil
            endSketchHandleDrag()
            return
        }

        defer {
            strokeStart = nil
            strokeRawStart = nil
            strokeStartSnap = nil
            strokeEndSnap = nil
            snapCandidatePointID = nil
            typedStrokeLength = nil
            lastStrokePoint = nil
        }
        guard let strokeStart, let strokeRawStart, var sketch = activeSketch, toolMode != .none else { return }
        let isTap = strokeRawStart.distance(to: point) <= tapVsDragDistance

        // ROADMAP.md Phase U9: tools that finish on this touch however it went.
        switch toolMode {
        case .point:
            let at = snapped(point)
            placePoint(at: at.position, snapped: at.pointID)
            return
        case .text:
            if isTap { placeText(at: point) }
            return
        case .trim:
            // Stays armed: trimming is usually several taps.
            if isTap { trim(at: point) }
            return
        case .extend:
            if isTap { extend(at: point) }
            return
        case .arc where pendingArc != nil, .arcCenter where pendingArc != nil:
            let third = snapped(point)
            let committed = commitArc(into: &sketch, third: third.position, snap: third.pointID)
            pendingArc = nil
            activeSketch = sketch
            resolveActiveSketch()
            if committed { toolMode = .none }
            return
        default:
            break
        }

        guard !isTap else {
            // A tap with a pen armed selects, the same as in Select.
            sketchTapped(point)
            updateSketchRenderGeometry()
            return
        }

        let end = snapped(point)
        strokeEndSnap = end.pointID
        // An arc's first stroke: its third point comes with the next touch.
        if toolMode == .arc || toolMode == .arcCenter {
            pendingArc = PendingArc(first: strokeStart, second: end.position, firstSnap: strokeStartSnap, secondSnap: end.pointID)
            updateSketchRenderGeometry()
            return
        }
        var finalEnd = typedEnd(from: strokeStart, toward: end.position)
        let centre = rectangleCentreSnap(start: strokeStart, end: finalEnd)
        if let centre { finalEnd = centre.end }
        let before = Set(sketch.entities.keys)
        let committed = commitEntity(into: &sketch, start: strokeStart, end: finalEnd)
        if committed, let centre {
            let edges = Set(sketch.entities.keys).subtracting(before)
            if let point = centre.point {
                if let hold = SketchCentring.constraint(centring: edges, on: .point(point), in: sketch, solved: nil) {
                    sketch.addConstraint(hold)
                }
            } else {
                _ = SketchAlignment.align(.shape(edges), with: .shape(centre.shape), axis: .centre, in: &sketch, solved: solvedSketch)
            }
        }
        activeSketch = sketch
        resolveActiveSketch()
        // ROADMAP.md Phase 5c: one-shot tools -- drawing a shape returns to
        // Select automatically instead of staying armed to draw another.
        if committed {
            toolMode = .none
        }
    }

    private func endSketchHandleDrag() {
        dragTouchStart = nil
        if interaction.isDraggingHandle { interaction.send(.endHandleDrag) }
    }

    func sketchTouchCancelled() {
        defer {
            endSketchHandleDrag()
            noteSketchGesture(active: false)
        }
        strokeStart = nil
        strokeRawStart = nil
        strokeStartSnap = nil
        strokeEndSnap = nil
        if selectionMove != nil {
            selectionMove = nil
            updateSketchRenderGeometry() // drop the preview, restore the highlight
            return
        }
        snapCandidatePointID = nil
        if draggedDimensionEntityID != nil {
            draggedDimensionEntityID = nil
            updateSketchRenderGeometry()
            return
        }
        if draggedPointID != nil {
            draggedPointID = nil
            dragStartPosition = nil
            snapCandidatePointID = nil
            sketchSnapHighlight = nil
            updateSketchRenderGeometry() // restore the last real (solved) geometry, discarding the drag preview
            return
        }
        updateSketchRenderGeometry()
    }

    private func updateSnapHighlight() {
        guard let snapCandidatePointID, let position = solvedSketch?.points[snapCandidatePointID],
              let datum = sketchDatum else {
            sketchSnapHighlight = nil
            return
        }
        sketchSnapHighlight = Self.circlePolyline(center: position, radius: 3).map { local in
            let world = datum.worldPoint(from: local)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }
    }

    /// Nearest *other* solved point within `radius` -- shared by the live
    /// snap highlight (`sketchTouchMoved`) and the actual snap-on-release
    /// decision (`commitPointDrag`), both against the same rendered
    /// (solved) positions the user is actually looking at.
    private func nearestOtherSolvedPoint(to position: Point2, excluding pointID: SketchPointID, within radius: Double) -> SketchPointID? {
        guard let solvedSketch else { return nil }
        var best: (id: SketchPointID, distance: Double)?
        for (id, p) in solvedSketch.points where id != pointID {
            let d = position.distance(to: p)
            if d <= radius, best == nil || d < best!.distance {
                best = (id, d)
            }
        }
        return best?.id
    }

    /// Removes every `.coincident` constraint referencing `pointID` (as
    /// either side) -- the actual "unsnap" (ROADMAP.md Phase 5e). A
    /// structurally-shared point (e.g. a rectangle corner, one point ID
    /// referenced by two entities' endpoint fields directly) has no such
    /// constraint and is untouched by this -- dragging it just moves the
    /// joint, same as before this phase.
    private func removeCoincidentConstraints(for pointID: SketchPointID, in sketch: inout Sketch) {
        let toRemove = sketch.constraints.filter { _, constraint in
            guard case .coincident(let a, let b) = constraint else { return false }
            return a == .point(pointID) || b == .point(pointID)
        }.map(\.key)
        for id in toRemove {
            sketch.constraints.removeValue(forKey: id)
        }
    }

    /// Cheap, solve-free live preview while dragging an existing point --
    /// same "preview during the gesture, real solve only after" shape as
    /// `updateLivePreview` uses for drawing a brand-new entity. Copies the
    /// last real `solvedSketch` (mutating a copy needs no new `CadKernel`
    /// initializer -- `SolvedSketch.points` is already a mutable `var`)
    /// with just the dragged point's position overridden, and feeds that
    /// straight through the existing `committedPolylines`.
    private func updateDragPreviewGeometry(draggedPointID: SketchPointID, previewPosition: Point2) {
        // HANDOFF 6.3: solved as it's dragged -- the point pulled toward the
        // finger as far as the sketch allows, everything joined to it
        // following. Only the dragged point used to move until release, so a
        // rectangle's corner came away from its sides mid-drag. From the last
        // solve each time; ~0.05-0.6 ms at 0-100 entities on a Mac.
        if var sketch = activeSketch, let solvedSketch {
            for (id, p) in solvedSketch.points { sketch.points[id] = p }
            if let live = try? SketchSolver.solve(sketch, dragging: [draggedPointID: previewPosition]) {
                dragLiveSolve = live
                updatePreviewGeometry(solved: live)
                return
            }
        }
        dragLiveSolve = nil
        updatePreviewGeometry(overrides: [draggedPointID: previewPosition])
    }

    /// The open sketch drawn as `solved` has it, mid-drag: lines, letters
    /// (only those whose frame moved are re-made) and dimensions.
    private func updatePreviewGeometry(solved live: SolvedSketch) {
        guard let sketch = activeSketch, let datum = sketchDatum else { return }
        func world(_ local: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: local)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        let lines = Self.committedPolylines(sketch: sketch, solved: live, markSize: 5 * sketchPlaneUnitsPerPoint)
        assignIfChanged(\.sketchPolylines, lines.map { $0.map(world) })
        let moved = sketch.texts.contains { _, text in
            TextOutline.frame(for: text, in: sketch, solved: live) != solvedSketch.flatMap { TextOutline.frame(for: text, in: sketch, solved: $0) }
        }
        if moved {
            assignIfChanged(\.sketchTextPolylines, sketch.texts.keys.flatMap { id in
                textContours(id, solved: live).map { ($0 + [$0[0]]).map(world) }
            })
        }
        let (labels, dimensionLines) = dimensionAnnotations(
            sketch: sketch, solved: live, datum: datum,
            suppressing: Self.suppressedParallelDuplicateLines(sketch: sketch, solved: live))
        assignIfChanged(\.sketchDimensionLabels, labels)
        assignIfChanged(\.sketchDimensionLines, dimensionLines)
    }

    /// Cheap preview of the sketch with some points temporarily elsewhere --
    /// a dragged point, or every point of a selection being moved.
    private func updatePreviewGeometry(overrides: [SketchPointID: Point2]) {
        guard let sketch = activeSketch, let datum = sketchDatum, var previewSolved = solvedSketch else { return }
        for (id, position) in overrides { previewSolved.points[id] = position }
        func world(_ local: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: local)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        let lines = Self.committedPolylines(sketch: sketch, solved: previewSolved, markSize: 5 * sketchPlaneUnitsPerPoint)
        assignIfChanged(\.sketchPolylines, lines.map { $0.map(world) })
        // The letters too (they vanished while a point or the selection was
        // dragged) -- carried along when it's their point that's moving, and
        // left as they are (not re-sent) when it isn't.
        let movingText = sketch.texts.contains { _, text in
            if case .atPoint(let p, _) = text.placement { return overrides[p] != nil }
            return false
        }
        guard movingText else { return }
        var letters: [[SIMD3<Float>]] = []
        for (id, text) in sketch.texts {
            var shift = Point2.zero
            if case .atPoint(let p, _) = text.placement, let to = overrides[p], let from = solvedSketch?.points[p] {
                shift = Point2(x: to.x - from.x, y: to.y - from.y)
            }
            letters += textContours(id).map { contour in
                (contour + [contour[0]]).map { world(Point2(x: $0.x + shift.x, y: $0.y + shift.y)) }
            }
        }
        assignIfChanged(\.sketchTextPolylines, letters)
    }

    /// Commits a point drag on release: writes the final position, snaps
    /// (adds a `.coincident` constraint, same idiom `SketchInference`
    /// already uses for snap-while-drawing) if another point is within
    /// range, then runs the real solve -- this is where a snapped
    /// connection actually pulls into place, and where a dragged rectangle
    /// corner's horizontal/vertical constraints reconcile the drag into
    /// whatever's still geometrically valid.
    private func commitPointDrag(draggedPointID: SketchPointID, finalPosition: Point2) {
        guard var sketch = activeSketch else { return }
        // Where the live solve had everything (HANDOFF 6.3): the release
        // doesn't jump from the preview.
        if let live = dragLiveSolve {
            for (id, p) in live.points { sketch.points[id] = p }
            dragLiveSolve = nil
        }
        sketch.points[draggedPointID] = live(finalPosition, for: draggedPointID, in: sketch)
        if let targetID = nearestOtherSolvedPoint(to: finalPosition, excluding: draggedPointID, within: snapRadius) {
            sketch.addConstraint(.coincident(.point(draggedPointID), .point(targetID)))
        }
        activeSketch = sketch
        resolveActiveSketch()
    }

    /// Where a dragged point lands: the finger's position, or -- when the
    /// sketch holds it back (on a line, a fixed distance) -- as near as the
    /// last live solve got it.
    private func live(_ finger: Point2, for point: SketchPointID, in sketch: Sketch) -> Point2 {
        guard let solved = try? SketchSolver.solve(sketch, dragging: [point: finger]) else { return finger }
        return solved.points[point] ?? finger
    }

    /// `point`, pulled onto the nearest existing sketch point if one is within
    /// `snapRadius` (a finger-sized distance on screen). Points only --
    /// endpoints, corners and circle centres -- because a point is the one
    /// thing a `.coincident` constraint can actually hold.
    private func snapped(_ point: Point2) -> (position: Point2, pointID: SketchPointID?) {
        guard let solvedSketch else { return (point, nil) }
        var best: (id: SketchPointID, position: Point2, distance: Double)?
        for (id, position) in solvedSketch.points {
            let d = point.distance(to: position)
            if d <= snapRadius, best == nil || d < best!.distance { best = (id, position, d) }
        }
        guard let best else { return (point, nil) }
        return (best.position, best.id)
    }

    /// SS5.1 entities from a single start->end drag. Line/circle also run
    /// SS5.4 inference against the sketch's existing geometry and
    /// auto-accept every match (SS5.4 describes ghosted glyphs the user can
    /// reject via shake/tap; this v1 slice commits on lift only -- see
    /// ROADMAP.md's Phase 4 follow-ups). Rectangle already gets its own
    /// horizontal/vertical constraints from `SketchConstructionHelpers`, so
    /// it doesn't run inference separately.
    /// Returns whether an entity was actually added -- lets `sketchTouchEnded`
    /// (ROADMAP.md Phase 5c: one-shot tools) only auto-deselect back to
    /// Select on a real commit, not a degenerate drag (near-zero length/
    /// radius) that silently no-ops below.
    @discardableResult
    private func commitEntity(into sketch: inout Sketch, start: Point2, end: Point2) -> Bool {
        switch toolMode {
        case .none:
            return false

        case .line:
            guard start.distance(to: end) > 1e-6 else { return false }
            let p1 = sketch.addPoint(start)
            let p2 = sketch.addPoint(end)
            let entity = SketchEntity.line(p1: p1, p2: p2)
            let entityID = sketch.addEntity(entity)
            // An end the user snapped onto an existing point is exactly where
            // they meant it -- a horizontal/parallel guess on top could push
            // that point off its spot to satisfy a 3-degree tolerance.
            let snappedEnd = strokeStartSnap != nil || strokeEndSnap != nil
            for hint in SketchInference.inferConstraints(for: entity, newEntityID: entityID, in: sketch) {
                if snappedEnd {
                    switch hint.constraint {
                    case .horizontal, .vertical, .parallel: continue
                    default: break
                    }
                }
                sketch.addConstraint(hint.constraint)
            }
            // A typed length (U9) is a driving dimension straight away.
            if let length = typedLengthValue { sketch.addConstraint(.distance(.point(p1), .point(p2), length)) }
            return true

        case .rectangle:
            let fromCentre = rectangleFromCentre
            let width = abs(end.x - start.x) * (fromCentre ? 2 : 1)
            let height = abs(end.y - start.y) * (fromCentre ? 2 : 1)
            guard width > 1e-6, height > 1e-6 else { return false }
            let corner = fromCentre
                ? Point2(x: start.x - width / 2, y: start.y - height / 2)
                : Point2(x: min(start.x, end.x), y: min(start.y, end.y))
            let existing = sketch.points
            let existingEntities = Set(sketch.entities.keys)
            SketchConstructionHelpers.rectangle(in: &sketch, corner: corner, width: width, height: height)
            if fromCentre {
                // Held on its centre: the point it was drawn from (a circle's
                // centre, when it snapped to one), or a new one there.
                let centre = strokeStartSnap ?? sketch.addPoint(start)
                let edges = Set(sketch.entities.keys).subtracting(existingEntities)
                if let hold = SketchCentring.constraint(centring: edges, on: .point(centre), in: sketch, solved: nil) {
                    sketch.addConstraint(hold)
                }
                return true
            }
            // A corner that landed exactly on an existing point (snapped) is
            // joined to it, not just left sitting on top of it.
            for (newID, position) in sketch.points where existing[newID] == nil {
                if let (otherID, _) = existing.first(where: { $0.value.distance(to: position) < 1e-6 }) {
                    sketch.addConstraint(.coincident(.point(newID), .point(otherID)))
                }
            }
            return true

        case .circle:
            let radius = start.distance(to: end)
            guard radius > 1e-6 else { return false }
            let center = sketch.addPoint(start)
            let entity = SketchEntity.circle(center: center, radius: radius)
            let entityID = sketch.addEntity(entity)
            for hint in SketchInference.inferConstraints(for: entity, newEntityID: entityID, in: sketch) {
                sketch.addConstraint(hint.constraint)
            }
            if let radius = typedLengthValue { sketch.addConstraint(.radius(entityID, radius)) }
            return true

        case .polygon:
            guard start.distance(to: end) > 1e-6 else { return false }
            let center = strokeStartSnap.flatMap { sketch.points[$0] } ?? start
            SketchConstructionHelpers.polygon(in: &sketch, center: center, corner: end,
                                              sides: polygonSides, circumscribed: polygonCircumscribed)
            return true

        case .slot:
            // From one end's centre to the other's (HANDOFF 6.6.12).
            let a = strokeStartSnap.flatMap { sketch.points[$0] } ?? start
            return !SketchConstructionHelpers.slot(in: &sketch, from: a, to: end, width: slotWidth).isEmpty

        case .arc, .arcCenter, .point, .trim, .extend, .text:
            return false // finished in `sketchTouchEnded`
        }
    }

    /// Where a stroke ends once a typed length (U9 ⚠) has its say: that far
    /// from the start, toward the finger.
    private func typedEnd(from start: Point2, toward end: Point2) -> Point2 {
        guard let length = typedLengthValue else { return end }
        let d = start.distance(to: end)
        guard d > 1e-9 else { return Point2(x: start.x + length, y: start.y) }
        return Point2(x: start.x + (end.x - start.x) / d * length, y: start.y + (end.y - start.y) / d * length)
    }

    func resolveActiveSketch() {
        guard var sketch = activeSketch else { return }
        // Straight text from before boxes (or whose box was cut) gets one.
        let unboxed = sketch.texts.filter { if case .atPoint = $0.value.placement { return $0.value.box == nil } else { return false } }
        if !unboxed.isEmpty {
            for id in unboxed.keys { sketch.fitTextBox(id, solved: solvedSketch) }
            activeSketch = sketch
        }
        do {
            solvedSketch = try SketchSolver.solve(sketch)
            sketchErrorMessage = nil
        } catch {
            // SS8.1: keep the last-good solved sketch on screen rather than
            // blanking it when a new stroke makes the system unsolvable.
            sketchErrorMessage = "\(error)"
        }
        updateSketchRenderGeometry()
    }


    // MARK: - Selection-based dimensions (ROADMAP.md Phase U1; was Phase 6j's Dimension mode)

    /// Distance constraints between two points that are *not* the two ends of a
    /// line -- a line's own length is that line's dimension, shown on the line.
    struct PointDimension: Identifiable {
        let id: SketchConstraintID
        let a: SketchPointID
        let b: SketchPointID
        let value: Double
    }

    static func pointDimensions(in sketch: Sketch) -> [PointDimension] {
        var lineEnds: Set<[SketchPointID]> = []
        for case .line(let p1, let p2) in sketch.entities.values {
            lineEnds.insert([p1, p2]); lineEnds.insert([p2, p1])
        }
        return sketch.constraints.compactMap { id, constraint in
            guard case .distance(.point(let a), .point(let b), let value) = constraint,
                  !lineEnds.contains([a, b]) else { return nil }
            return PointDimension(id: id, a: a, b: b, value: value)
        }
        .sorted { $0.id.uuid.isOrdered(before: $1.id.uuid) }
    }

    /// What the dimension field edits, read straight off the selection --
    /// UI design doc SS5: "dimensions are based on selection ... no separate
    /// mode". One line: its length. One circle or arc: its radius. Two
    /// points: the distance between them. Two lines (ROADMAP.md Phase U4):
    /// the distance between them if parallel, else the angle between them. A
    /// dimension label: that dimension.
    enum DimensionTarget: Equatable {
        case length(SketchEntityID)
        case radius(SketchEntityID)
        case distance(SketchPointID, SketchPointID)
        case lineDistance(SketchEntityID, SketchEntityID)
        /// A point and a line (round 3) -- or a text, by its anchor point,
        /// and a line: "the text 10 mm from the top edge".
        case pointLine(SketchPointID, SketchEntityID)
        case angle(SketchEntityID, SketchEntityID)
        case constraint(SketchConstraintID)
    }

    var dimensionTarget: DimensionTarget? {
        guard let sketch = activeSketch, selection.hasSketchItems else { return nil }
        let sig = selection.signature
        if sig.total == 1, let cid = selection.constraints.first, let c = sketch.constraints[cid] {
            switch c {
            case .distance, .radius, .pointLineDistance, .angle: return .constraint(cid)
            default: return nil
            }
        }
        if sig.total == 1, let id = selection.entities.first, let entity = sketch.entities[id] {
            if case .line = entity { return .length(id) }
            return .radius(id)
        }
        if sig.total == 2, sig[.point] == 2 {
            return .distance(selection.points[0], selection.points[1])
        }
        if sig.total == 2, sig[.line] == 1, let line = selection.entities.first {
            if sig[.point] == 1, let p = selection.points.first { return .pointLine(p, line) }
            if sig[.region] == 1, let id = selection.regions.first?.text,
               case .atPoint(let p, _)? = sketch.texts[id]?.placement { return .pointLine(p, line) }
        }
        if sig.total == 2, sig[.line] == 2 {
            let lines = selection.entities
            guard let a = lineDirection(lines[0]), let b = lineDirection(lines[1]) else { return nil }
            let cross = abs(a.x * b.y - a.y * b.x)
            return cross < sin(Double.pi / 180) ? .lineDistance(lines[0], lines[1]) : .angle(lines[0], lines[1])
        }
        return nil
    }

    var dimensionTitle: String {
        switch dimensionTarget {
        case .length?: return "Length"
        case .radius?: return "Radius"
        case .angle?: return "Angle"
        case .constraint(let cid)?:
            switch activeSketch?.constraints[cid] {
            case .radius?: return "Radius"
            case .angle?: return "Angle"
            default: return "Distance"
            }
        default: return "Distance"
        }
    }

    /// "mm", or "°" for an angle.
    var dimensionUnit: String { dimensionTitle == "Angle" ? "°" : "mm" }

    /// A line's solved endpoints and unit direction.
    private func lineEnds(_ id: SketchEntityID) -> (a: Point2, b: Point2, p1: SketchPointID, p2: SketchPointID)? {
        guard let sketch = activeSketch, case .line(let p1, let p2)? = sketch.entities[id],
              let a = solvedSketch?.points[p1] ?? sketch.points[p1],
              let b = solvedSketch?.points[p2] ?? sketch.points[p2] else { return nil }
        return (a, b, p1, p2)
    }

    private func lineDirection(_ id: SketchEntityID) -> Point2? {
        guard let ends = lineEnds(id) else { return nil }
        let len = ends.a.distance(to: ends.b)
        guard len > 1e-9 else { return nil }
        return Point2(x: (ends.b.x - ends.a.x) / len, y: (ends.b.y - ends.a.y) / len)
    }

    /// The signed angle (radians) from line `a`'s direction to `b`'s -- what
    /// planegcs's line-line angle constraint holds.
    private func signedAngle(_ a: SketchEntityID, _ b: SketchEntityID) -> Double? {
        guard let u = lineDirection(a), let v = lineDirection(b) else { return nil }
        return atan2(u.x * v.y - u.y * v.x, u.x * v.x + u.y * v.y)
    }

    /// Distance from `p` to the (unbounded) line through `a`-`b`.
    private static func distance(from p: Point2, toLine a: Point2, _ b: Point2) -> Double {
        let len = a.distance(to: b)
        guard len > 1e-12 else { return p.distance(to: a) }
        return abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / len
    }

    /// The driving constraint the target already has, if any -- so typing a
    /// new number updates it instead of piling up a second one.
    private func existingDimensionConstraint(for target: DimensionTarget, in sketch: Sketch) -> SketchConstraintID? {
        func between(_ a: SketchPointID, _ b: SketchPointID) -> SketchConstraintID? {
            sketch.constraints.first { _, c in
                guard case .distance(.point(let x), .point(let y), _) = c else { return false }
                return (x == a && y == b) || (x == b && y == a)
            }?.key
        }
        switch target {
        case .constraint(let cid):
            return cid
        case .length(let id):
            guard case .line(let p1, let p2)? = sketch.entities[id] else { return nil }
            return between(p1, p2)
        case .radius(let id):
            return sketch.constraints.first { _, c in
                if case .radius(id, _) = c { return true }
                return false
            }?.key
        case .distance(let a, let b):
            return between(a, b)
        case .lineDistance(let l1, let l2):
            return sketch.constraints.first { _, c in
                guard case .pointLineDistance(.point(let p), let line, _) = c,
                      case .line(let a1, let a2)? = sketch.entities[l1],
                      case .line(let b1, let b2)? = sketch.entities[l2] else { return false }
                return (line == l1 && (p == b1 || p == b2)) || (line == l2 && (p == a1 || p == a2))
            }?.key
        case .pointLine(let p, let l):
            return sketch.constraints.first { _, c in
                guard case .pointLineDistance(.point(let q), let line, _) = c else { return false }
                return q == p && line == l
            }?.key
        case .angle(let l1, let l2):
            return sketch.constraints.first { _, c in
                guard case .angle(let a, let b, _) = c else { return false }
                return (a == l1 && b == l2) || (a == l2 && b == l1)
            }?.key
        }
    }

    /// The target's current measured value -- what the field starts at.
    /// Angles in degrees, 0...180.
    private func measuredValue(of target: DimensionTarget) -> Double? {
        guard let sketch = activeSketch else { return nil }
        func position(_ id: SketchPointID) -> Point2? { solvedSketch?.points[id] ?? sketch.points[id] }
        switch target {
        case .length(let id):
            guard let e = lineEnds(id) else { return nil }
            return e.a.distance(to: e.b)
        case .radius(let id):
            switch sketch.entities[id] {
            case .circle(_, let r)?, .arc(_, let r, _, _)?: return solvedSketch?.radii[id] ?? r
            default: return nil
            }
        case .distance(let a, let b):
            guard let pa = position(a), let pb = position(b) else { return nil }
            return pa.distance(to: pb)
        case .lineDistance(let l1, let l2):
            guard let a = lineEnds(l1), let b = lineEnds(l2) else { return nil }
            return Self.distance(from: b.a, toLine: a.a, a.b)
        case .pointLine(let p, let l):
            guard let at = position(p), let e = lineEnds(l) else { return nil }
            return Self.distance(from: at, toLine: e.a, e.b)
        case .angle(let l1, let l2):
            return signedAngle(l1, l2).map { abs($0) * 180 / .pi }
        case .constraint(let cid):
            switch sketch.constraints[cid] {
            case .distance(_, _, let v)?, .radius(_, let v)?, .pointLineDistance(_, _, let v)?: return v
            case .angle(_, _, let v)?: return abs(v) * 180 / .pi
            default: return nil
            }
        }
    }

    /// Whether the selected thing's size is already fixed by a dimension.
    var dimensionIsDriving: Bool {
        guard let target = dimensionTarget, let sketch = activeSketch else { return false }
        return existingDimensionConstraint(for: target, in: sketch) != nil
    }

    func seedDimensionValue() {
        if let target = dimensionTarget, let value = measuredValue(of: target) { dimensionValue = value }
    }

    /// Sets the selected thing's size to `dimensionValue`, adding a driving
    /// dimension or updating the one it has.
    func commitDimension() {
        guard let target = dimensionTarget, var sketch = activeSketch else { return }
        let value = dimensionValue
        let isAngle = dimensionUnit == "°"
        guard isAngle ? (value > 0 && value < 180) : value > 0 else { return }
        let constraint: SketchConstraint
        switch target {
        case .length(let id):
            guard case .line(let p1, let p2)? = sketch.entities[id] else { return }
            constraint = .distance(.point(p1), .point(p2), value)
        case .radius(let id):
            constraint = .radius(id, value)
        case .distance(let a, let b):
            if a == b { return }
            constraint = .distance(.point(a), .point(b), value)
        case .lineDistance(let l1, let l2):
            guard let b = lineEnds(l2) else { return }
            constraint = .pointLineDistance(.point(b.p1), l1, value)
        case .pointLine(let p, let l):
            constraint = .pointLineDistance(.point(p), l, value)
        case .angle(let l1, let l2):
            // Keep the turn direction the lines already have.
            let sign: Double = (signedAngle(l1, l2) ?? 1) < 0 ? -1 : 1
            constraint = .angle(l1, l2, sign * value * .pi / 180)
        case .constraint(let cid):
            switch sketch.constraints[cid] {
            case .distance(let a, let b, _)?: constraint = .distance(a, b, value)
            case .radius(let e, _)?: constraint = .radius(e, value)
            case .pointLineDistance(let p, let l, _)?: constraint = .pointLineDistance(p, l, value)
            case .angle(let a, let b, let old)?: constraint = .angle(a, b, (old < 0 ? -1 : 1) * value * .pi / 180)
            default: return
            }
        }
        if let existing = existingDimensionConstraint(for: target, in: sketch) {
            sketch.constraints[existing] = constraint
        } else {
            sketch.addConstraint(constraint)
        }
        applySketchEdit(sketch)
    }

    /// Takes the selected thing's driving dimension off, freeing its size.
    func removeDimension() {
        guard let target = dimensionTarget, var sketch = activeSketch,
              let existing = existingDimensionConstraint(for: target, in: sketch) else { return }
        sketch.constraints[existing] = nil
        if case .constraint = target { selection.clear() }
        applySketchEdit(sketch)
    }

    /// Commits an edited sketch only if it still solves; otherwise keeps the
    /// sketch as it was and says why (a constraint that fights the others).
    @discardableResult
    func applySketchEdit(_ sketch: Sketch) -> Bool {
        do {
            solvedSketch = try SketchSolver.solve(sketch)
            activeSketch = sketch
            sketchErrorMessage = nil
            conflictingConstraints = []
            updateSketchRenderGeometry()
            seedDimensionValue()
            return true
        } catch {
            // Say what it fights (HANDOFF 6.6.2), where the solver can tell:
            // the ones already in the sketch, which show red.
            let named = (error as? SketchSolverError)?.conflicting ?? []
            let existing = named.filter { activeSketch?.constraints[$0] != nil }
            conflictingConstraints = existing
            let titles = existing.compactMap { activeSketch?.constraints[$0] }.map(Self.title(of:)).sorted()
            sketchErrorMessage = titles.isEmpty
                ? "That conflicts with the rest of the sketch, so it wasn't applied."
                : "That conflicts with \(Self.list(titles)), so it wasn't applied."
            updateSketchRenderGeometry()
            return false
        }
    }

    /// "A", "A and B", "A, B and C".
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    /// How much of the open sketch is still free to move (HANDOFF 6.6.2):
    /// "Fully defined", or the solver's remaining degrees of freedom.
    var sketchFreedom: String? {
        guard let solved = solvedSketch, activeSketch?.entities.isEmpty == false, solved.dof >= 0 else { return nil }
        return solved.dof == 0 ? "Fully defined" : "\(solved.dof) free to move"
    }

    // MARK: - Constraint tools on the sketch selection (ROADMAP.md Phase U1)

    func applyConstraint(_ tool: ToolID) {
        guard var sketch = activeSketch else { return }
        let lines = selection.entities.filter { if case .line? = sketch.entities[$0] { return true } else { return false } }
        let round = selection.entities.filter { if case .line? = sketch.entities[$0] { return false } else { return sketch.entities[$0] != nil } }
        let points = selection.points
        func center(_ id: SketchEntityID) -> SketchPointID? {
            switch sketch.entities[id] {
            case .circle(let c, _)?, .arc(let c, _, _, _)?: return c
            default: return nil
            }
        }
        switch tool {
        case .centre, .lineUpVertical, .lineUpHorizontal:
            // Round 4: a shape centred on a circle's centre or a point.
            // Round 6: any two things, the first tapped lined up with the
            // last -- on it, above or below it, or level with it.
            let axis: SketchAlignment.Axis = tool == .centre ? .centre : tool == .lineUpVertical ? .vertical : .horizontal
            let items = selection.items.compactMap(alignmentItem)
            guard items.count == 2, selection.items.count == 2 else {
                sketchErrorMessage = "Select the thing to move, then what to line it up with."
                return
            }
            guard SketchAlignment.align(items[0], with: items[1], axis: axis, in: &sketch, solved: solvedSketch) else {
                sketchErrorMessage = "That has no middle to line up -- try a rectangle or other even-sided shape, a circle, a line, text or a point."
                return
            }
        case .horizontal:
            for line in lines { sketch.addConstraint(.horizontal(line)) }
        case .vertical:
            for line in lines { sketch.addConstraint(.vertical(line)) }
        case .parallel where lines.count == 2:
            sketch.addConstraint(.parallel(lines[0], lines[1]))
        case .perpendicular where lines.count == 2:
            sketch.addConstraint(.perpendicular(lines[0], lines[1]))
        case .equal:
            for other in lines.dropFirst() { sketch.addConstraint(.equalLength(lines[0], other)) }
            for other in round.dropFirst() { sketch.addConstraint(.equalRadius(round[0], other)) }
        case .collinear where lines.count == 2:
            guard SketchCollinear.apply(lines[0], lines[1], in: &sketch, solved: solvedSketch) else { return }
        case .coincident where points.count == 2:
            sketch.addConstraint(.coincident(.point(points[0]), .point(points[1])))
        case .coincident where points.count == 1 && lines.count + round.count == 1:
            // A point on a line (unbounded) or circle -- a corner on a face's edge.
            sketch.addConstraint(.pointOnEntity(.point(points[0]), (lines + round)[0]))
        case .concentric where round.count == 2:
            guard let a = center(round[0]), let b = center(round[1]) else { return }
            sketch.addConstraint(.coincident(.point(a), .point(b)))
        default:
            return
        }
        applySketchEdit(sketch)
    }

    /// What a selected sketch thing lines up by (round 6): a point, a
    /// text's anchor, or a shape's edges / one line / one circle.
    private func alignmentItem(_ item: SelectionItem) -> SketchAlignment.Item? {
        switch item {
        case .sketchPoint(let p):
            return .point(.point(p))
        case .sketchEntity(let e, _):
            return .shape([e])
        case .sketchRegion(let ref):
            if let id = ref.text {
                // By its box (the letters' middle), else its anchor.
                if let box = activeSketch?.texts[id]?.box { return .shape(Set(box.lines)) }
                guard case .atPoint(let anchor, _)? = activeSketch?.texts[id]?.placement else { return nil }
                return .point(.point(anchor))
            }
            return resolvedSelectedRegions.first { $0.ref == ref }.map { .shape($0.entities) }
        default:
            return nil
        }
    }

    /// A sketch tool picked from the rail or (U3) the Smart menu.
    func invokeSketchTool(_ tool: ToolID) {
        guard activeSketchIsPresent else { return }
        switch tool {
        case .line: selectTool(.line)
        case .rectangle: selectTool(.rectangle)
        case .circle: selectTool(.circle)
        case .arc:
            // One Arc tool (U13): it arms the form last chosen, and either
            // form armed counts as it being on.
            selectTool(toolMode == .arc || toolMode == .arcCenter ? toolMode : arcForm)
        case .polygon: selectTool(.polygon)
        case .slot: selectTool(.slot)
        case .point: selectTool(.point)
        case .trim: selectTool(.trim)
        case .extend: selectTool(.extend)
        case .text: startText()
        case .offset: offsetSelection()
        case .project: projectEdges()
        case .construction: toggleConstruction()
        case .mirrorSketch: mirrorSketchSelection()
        case .extrude: sketchOpMode = .extrude
        case .revolve: sketchOpMode = .revolve
        case .dimension: seedDimensionValue()
        case .deleteSketchItems: deleteSketchSelection()
        default: applyConstraint(tool)
        }
    }

    // MARK: - Hit-testing sketch entities (Phase 5, multi-select since U1)

    /// The nearest committed entity (line/circle/arc) to `point` within the
    /// finger-sized selection radius, from the solved positions on screen.
    private func nearestEntity(to point: Point2) -> SketchEntityID? {
        guard let sketch = activeSketch else { return nil }
        var best: (id: SketchEntityID, distance: Double)?
        for (id, entity) in sketch.entities {
            guard let distance = distance(from: point, to: entity, id: id, in: sketch) else { continue }
            if distance <= Self.selectionRadiusPoints, best == nil || distance < best!.distance {
                best = (id, distance)
            }
        }
        return best?.id
    }

    /// Shortest distance from `point` to an entity's drawn geometry, from the
    /// solved positions the user is looking at.
    /// How far `point` is from an entity's drawn geometry *on screen*, in
    /// points (`SketchScreenMetric`), from the solved positions the user is
    /// looking at.
    private func distance(from point: Point2, to entity: SketchEntity, id: SketchEntityID, in sketch: Sketch) -> Double? {
        func position(_ id: SketchPointID) -> Point2? { solvedSketch?.points[id] ?? sketch.points[id] }
        let metric = screenMetric
        func onScreen(to q: Point2) -> Double { metric.length(Point2(x: q.x - point.x, y: q.y - point.y)) }
        switch entity {
        case .line(let p1, let p2):
            guard let a = position(p1), let b = position(p2) else { return nil }
            return metric.distance(from: point, toSegment: a, b)
        case .circle(let center, let radius):
            guard let c = position(center) else { return nil }
            let r = solvedSketch?.radii[id] ?? radius, d = point.distance(to: c)
            guard d > 1e-12 else { return onScreen(to: Point2(x: c.x + r, y: c.y)) }
            return onScreen(to: Point2(x: c.x + (point.x - c.x) / d * r, y: c.y + (point.y - c.y) / d * r))
        case .arc(let center, let radius, let s, let e):
            // Only along its span; past an end, the distance to that end.
            guard let c = position(center) else { return nil }
            let r = solvedSketch?.radii[id] ?? radius
            let angles = solvedSketch?.arcAngles[id]
            let start = angles?.start ?? s, end = angles?.end ?? e
            let at = SketchGeometry.angle(of: point, around: c)
            if SketchGeometry.ccwSweep(from: start, to: at) <= SketchGeometry.ccwSweep(from: start, to: end) {
                return onScreen(to: Point2(x: c.x + r * cos(at), y: c.y + r * sin(at)))
            }
            let ends = [start, end].map { Point2(x: c.x + r * cos($0), y: c.y + r * sin($0)) }
            return ends.map(onScreen).min()
        }
    }

    /// How close (screen points) a tap inside a shape must be to pick
    /// construction geometry rather than the shape (U12).
    static let constructionTapPoints = 5.0

    /// The line, circle or arc under `point`, finger-sized.
    func nearestSketchEntity(to point: Point2) -> SketchEntityID? { nearestEntity(to: point) }

    /// The selected regions' outlines, as resolved against the current solve.
    var resolvedRegionSegments: [[ProfileSegment]] { resolvedSelectedRegions.map(\.segments) }

    /// The sketch plane (its local coordinates are the drawn plane's too).
    var activeSketchTrueDatum: Datum? { activeSketchDatum }

    /// A tap on a constraint's glyph selects the constraint, alone -- Delete
    /// on the Smart menu then takes it off.
    func selectConstraint(_ id: SketchConstraintID) {
        guard activeSketch?.constraints[id] != nil else { return }
        selection.set([.sketchConstraint(id)])
        updateSketchRenderGeometry()
    }

    /// A tap on a dimension label (ROADMAP.md Phase 5b: every dimension is an
    /// always-visible, directly tappable label): selects what it measures --
    /// the line or circle, or a point-to-point dimension itself (alone, so
    /// the field shows its value).
    ///
    /// A line's or circle's label is the same as a tap on it: it adds to the
    /// selection or takes it off (Adam: "I make a rectangle, then try to
    /// select the edges -- I can't select all of them": two of a rectangle's
    /// sides carry their label right where a finger lands, and a label tap
    /// used to replace the selection, so the fourth edge dropped the other three).
    func selectDimensionLabel(_ id: SketchEntityID) {
        guard let sketch = activeSketch else { return }
        // Labels of dimensions that aren't an entity's own size (point to
        // point, line to line, angles) carry their constraint's id.
        if let cid = sketch.constraints.keys.first(where: { $0.uuid == id.uuid }) {
            selection.set([.sketchConstraint(cid)])
        } else if let entity = sketch.entities[id] {
            selection.tap(.sketchEntity(id, entity.selectionShape))
        }
        updateSketchRenderGeometry()
    }

    static func distance(from p: Point2, toSegment a: Point2, _ b: Point2) -> Double {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lengthSquared = abx * abx + aby * aby
        guard lengthSquared > 1e-12 else { return p.distance(to: a) }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSquared))
        return p.distance(to: Point2(x: a.x + abx * t, y: a.y + aby * t))
    }

    /// A cheap, solve-free preview of the shape being dragged out, shown
    /// alongside the already-committed (solved) sketch geometry -- SS5.4's
    /// "ghosted... during the stroke," simplified to the shape itself
    /// rather than separate inference glyphs.
    private func updateLivePreview(current rawCurrent: Point2) {
        guard let strokeStart else { return }
        // The end of the stroke snaps too, and the ring shows what it will
        // land on -- before lifting, not after.
        let end = snapped(rawCurrent)
        strokeEndSnap = end.pointID
        snapCandidatePointID = end.pointID ?? strokeStartSnap
        let current = typedEnd(from: strokeStart, toward: end.position)
        let preview: [Point2]
        var centreGlyph: [ConstraintGlyphs.Glyph] = []
        var centreOutline: [Point2] = []
        switch toolMode {
        case .none, .point, .trim, .extend, .text:
            preview = []
        case .arc, .arcCenter:
            preview = pendingArc != nil ? pendingArcPreview(to: current) : [strokeStart, current]
        case .polygon:
            preview = polygonPreview(center: strokeStart, corner: current)
        case .slot:
            preview = Self.slotPreview(from: strokeStart, to: current, width: slotWidth)
        case .line:
            preview = [strokeStart, current]
        case .rectangle:
            var current = current
            // Auto-centre: its middle near a centre jumps onto it.
            if let centre = rectangleCentreSnap(start: strokeStart, end: current) {
                current = centre.end
                snapCandidatePointID = centre.point
                centreGlyph = [ConstraintGlyphs.Glyph(constraint: nil, symbol: .centred, location: Point2(
                    x: centre.middle.x + 12 * sketchPlaneUnitsPerPoint, y: centre.middle.y + 12 * sketchPlaneUnitsPerPoint))]
                centreOutline = centre.point == nil ? Self.crossPolyline(at: centre.middle, size: 6 * sketchPlaneUnitsPerPoint) : []
            }
            // From its centre (round 4): the drag is half the rectangle.
            let far = rectangleFromCentre ? Point2(x: 2 * strokeStart.x - current.x, y: 2 * strokeStart.y - current.y) : strokeStart
            let minX = min(far.x, current.x), maxX = max(far.x, current.x)
            let minY = min(far.y, current.y), maxY = max(far.y, current.y)
            preview = [
                Point2(x: minX, y: minY), Point2(x: maxX, y: minY),
                Point2(x: maxX, y: maxY), Point2(x: minX, y: maxY),
                Point2(x: minX, y: minY),
            ]
        case .circle:
            preview = Self.circlePolyline(center: strokeStart, radius: strokeStart.distance(to: current))
        }
        // The cross is its own polyline (it was appended to the rectangle's,
        // joined to its last corner by a stray line).
        if !centreOutline.isEmpty { sketchPreviewExtra = [centreOutline] } else { sketchPreviewExtra = [] }
        updateSketchRenderGeometry(previewPolyline: preview,
                                   previewGlyphs: inferredGlyphs(start: strokeStart, end: current) + centreGlyph)
    }

    /// Auto-centre (Adam: "it needs an auto centre thing so it's easy to
    /// centre things"): a rectangle dragged corner to corner whose middle
    /// comes near a circle's or arc's centre, a placed point, or the middle
    /// of another shape (a face's outline) jumps to be centred on it, and is
    /// held there when the finger lifts. `end` is where the far corner goes;
    /// `point` the point it centres on, nil for a shape's middle.
    struct RectangleCentreSnap {
        let end: Point2
        let middle: Point2
        let point: SketchPointID?
        let shape: Set<SketchEntityID>
    }

    func rectangleCentreSnap(start: Point2, end: Point2) -> RectangleCentreSnap? {
        // A corner snapped onto a point is a rectangle built off that point.
        guard toolMode == .rectangle, !rectangleFromCentre, typedLengthValue == nil, strokeStartSnap == nil, strokeEndSnap == nil,
              let sketch = activeSketch, let solved = solvedSketch,
              // Big enough to mean a rectangle, not a twitch near a point.
              abs(end.x - start.x) > snapRadius, abs(end.y - start.y) > snapRadius else { return nil }
        let middle = Point2(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        var best: (middle: Point2, point: SketchPointID?, shape: Set<SketchEntityID>, distance: Double)?
        for candidate in centreSnapCandidates(sketch: sketch, solved: solved) {
            let d = candidate.middle.distance(to: middle)
            if d <= snapRadius, best == nil || d < best!.distance { best = (candidate.middle, candidate.point, candidate.shape, d) }
        }
        guard let best else { return nil }
        return RectangleCentreSnap(end: Point2(x: 2 * best.middle.x - start.x, y: 2 * best.middle.y - start.y),
                                   middle: best.middle, point: best.point, shape: best.shape)
    }

    /// What a rectangle can centre on: circle and arc centres, placed
    /// points, straight-sided shapes' middles. None of it depends on the
    /// stroke, so it's found once per sketch revision, not on every sample
    /// (HANDOFF 6.2.3: 31/183/350 µs a sample at 18/54/100 entities).
    private func centreSnapCandidates(sketch: Sketch, solved: SolvedSketch) -> [CentreSnapCandidate] {
        if let cached = centreSnapCache, cached.revision == sketchRevision { return cached.candidates }
        var candidates: [CentreSnapCandidate] = []
        var centres = Set(sketch.standalonePoints)
        for entity in sketch.entities.values {
            if case .circle(let c, _) = entity { centres.insert(c) }
            if case .arc(let c, _, _, _) = entity { centres.insert(c) }
        }
        for id in centres { if let p = solved.points[id] { candidates.append(CentreSnapCandidate(middle: p, point: id, shape: [])) } }
        // Other shapes' middles: what Centre would centre on.
        for region in (try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)) ?? [] {
            let outline = SketchProfileBuilder.flattened(region)
            guard let minX = outline.map(\.x).min(), let maxX = outline.map(\.x).max(),
                  let minY = outline.map(\.y).min(), let maxY = outline.map(\.y).max() else { continue }
            let edges = entities(bounding: region, in: sketch, solved: solved)
            // Only shapes whose middle Centre can hold: all straight sides.
            guard !edges.isEmpty, edges.allSatisfy({ if case .line? = sketch.entities[$0] { return true } else { return false } })
            else { continue }
            candidates.append(CentreSnapCandidate(middle: Point2(x: (minX + maxX) / 2, y: (minY + maxY) / 2), point: nil, shape: edges))
        }
        centreSnapCache = (sketchRevision, candidates)
        return candidates
    }

    struct CentreSnapCandidate {
        let middle: Point2
        let point: SketchPointID?
        let shape: Set<SketchEntityID>
    }

    /// A small "+" at `p`, `size` across.
    private static func crossPolyline(at p: Point2, size: Double) -> [Point2] {
        let h = size / 2
        return [Point2(x: p.x - h, y: p.y), Point2(x: p.x + h, y: p.y), Point2(x: p.x, y: p.y),
                Point2(x: p.x, y: p.y - h), Point2(x: p.x, y: p.y + h)]
    }

    /// What drawing this line would infer (`commitEntity` adds the same), as
    /// faint glyphs on the stroke in progress (UI design doc SS5: "Show
    /// inferred constraints as faint glyphs before they are committed").
    private func inferredGlyphs(start: Point2, end: Point2) -> [ConstraintGlyphs.Glyph] {
        guard toolMode == .line, var sketch = activeSketch, start.distance(to: end) > tapVsDragDistance else { return [] }
        let p1 = sketch.addPoint(start), p2 = sketch.addPoint(end)
        let entity = SketchEntity.line(p1: p1, p2: p2)
        let id = sketch.addEntity(entity)
        let snappedEnd = strokeStartSnap != nil || strokeEndSnap != nil
        let hints = SketchInference.inferConstraints(for: entity, newEntityID: id, in: sketch).filter { hint in
            guard snappedEnd else { return true }
            switch hint.constraint {
            case .horizontal, .vertical, .parallel: return false
            default: return true
            }
        }
        var solved = solvedSketch ?? SolvedSketch(unsolved: sketch)
        solved.points[p1] = start
        solved.points[p2] = end
        return ConstraintGlyphs.glyphs(for: hints.map { (id: nil, constraint: $0.constraint) },
                                       in: sketch, solved: solved, offset: 14, screen: viewMetric)
    }

    /// Lays the open sketch out for drawing, in two layers (HANDOFF 6.2.1):
    /// what's committed -- lines, letters, labels, glyphs -- rebuilt only when
    /// the sketch, its solve or the view's scale changed, and the stroke in
    /// progress (`previewPolyline`, `previewGlyphs`), the only part that
    /// changes on each sample. A layout used to cost ~0.75 ms at 54 entities
    /// on a Mac, every sample, mostly for geometry that hadn't moved.
    func updateSketchRenderGeometry(previewPolyline: [Point2]? = nil, previewGlyphs: [ConstraintGlyphs.Glyph] = []) {
        guard let sketch = activeSketch, let datum = sketchDatum else {
            committedLayout = nil
            committedGlyphs = []
            assignIfChanged(\.sketchGlyphs, [])
            assignIfChanged(\.sketchPolylines, [])
            assignIfChanged(\.sketchTextPolylines, [])
            assignIfChanged(\.sketchPreviewPolylines, [])
            assignIfChanged(\.sketchDimensionLabels, [])
            assignIfChanged(\.sketchDimensionLines, [])
            assignIfChanged(\.sketchSelectionOutlines, [])
            resolvedSelectedRegions = []
            assignIfChanged(\.regionCount, 0)
            return
        }
        func world(_ p: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: p)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        let key = CommittedSketchLayout(revision: sketchRevision, unitsPerPoint: sketchPlaneUnitsPerPoint,
                                        viewMetric: viewMetric, datum: datum)
        // A stroke's sample with nothing else changed lays out only the stroke.
        let previewOnly = (previewPolyline != nil || !previewGlyphs.isEmpty) && key == committedLayout
        if !previewOnly {
            committedLayout = key
            var lines: [[Point2]] = []
            if let solvedSketch {
                lines = Self.committedPolylines(sketch: sketch, solved: solvedSketch, markSize: 5 * sketchPlaneUnitsPerPoint)
            }
            assignIfChanged(\.sketchPolylines, lines.map { $0.map(world) })
            // Text (U13): every letter's outline, closed.
            assignIfChanged(\.sketchTextPolylines, sketch.texts.keys.flatMap { id in
                textContours(id).map { ($0 + [$0[0]]).map(world) }
            })
            var glyphs: [SketchGlyph] = []
            if let solvedSketch {
                let suppressed = Self.suppressedParallelDuplicateLines(sketch: sketch, solved: solvedSketch)
                let (labels, dimensionLines) = dimensionAnnotations(sketch: sketch, solved: solvedSketch, datum: datum,
                                                                    suppressing: suppressed)
                assignIfChanged(\.sketchDimensionLabels, labels)
                assignIfChanged(\.sketchDimensionLines, dimensionLines)
                for (i, g) in ConstraintGlyphs.glyphs(in: sketch, solved: solvedSketch, offset: 14, screen: viewMetric).enumerated() {
                    glyphs.append(SketchGlyph(id: "c\(i)-\(g.constraint?.uuid.uuidString ?? "")", constraint: g.constraint,
                                              symbol: g.symbol.rawValue, worldPosition: world(g.location), faint: false,
                                              conflicting: g.constraint.map(conflictingConstraints.contains) ?? false))
                }
            } else {
                assignIfChanged(\.sketchDimensionLabels, [])
                assignIfChanged(\.sketchDimensionLines, [])
            }
            committedGlyphs = glyphs
        }

        var preview: [[Point2]] = []
        if let previewPolyline {
            preview.append(previewPolyline)
            preview += sketchPreviewExtra
        } else if let pendingArc {
            // An arc's first stroke, waiting for its third point (U9).
            preview.append([pendingArc.first, pendingArc.second])
        }
        assignIfChanged(\.sketchPreviewPolylines, preview.map { $0.map(world) })
        assignIfChanged(\.sketchGlyphs, committedGlyphs + previewGlyphs.enumerated().map { i, g in
            SketchGlyph(id: "p\(i)", constraint: nil, symbol: g.symbol.rawValue, worldPosition: world(g.location), faint: true)
        })
        if !previewOnly { refreshSketchSelectionOutlines() }
    }

    /// Publishes `value` only if it differs (HANDOFF 6.2.6): every assignment
    /// to a published property re-runs SwiftUI for ContentView, the tool
    /// panel and MetalView, changed or not.
    func assignIfChanged<T: Equatable>(_ path: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    /// Re-resolves the sketch selection against the current solve and draws
    /// it (ROADMAP.md Phase 6a, multi-select since U1). Re-resolving every
    /// time is what keeps a region's highlight glued to the geometry while
    /// the user drags a corner or retypes a dimension -- and drops an item
    /// the moment it stops existing (a region whose seed point is no longer
    /// inside anything, an entity that was deleted), which correctly
    /// re-ghosts the tools that needed it.
    func refreshSketchSelectionOutlines() {
        guard let sketch = activeSketch, let datum = sketchDatum, let solved = solvedSketch else {
            assignIfChanged(\.sketchSelectionOutlines, [])
            resolvedSelectedRegions = []
            assignIfChanged(\.regionCount, 0)
            return
        }
        let regions = (try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)) ?? []
        assignIfChanged(\.regionCount, regions.count)
        func region(containing point: Point2) -> [ProfileSegment]? {
            SketchProfileBuilder.region(containing: point, in: regions)
        }

        var pruned = selection
        pruned.remove { item in
            switch item {
            case .sketchEntity(let id, _): return sketch.entities[id] == nil
            case .sketchPoint(let id): return solved.points[id] == nil
            case .sketchConstraint(let id): return sketch.constraints[id] == nil
            case .sketchRegion(let ref):
                if let text = ref.text { return sketch.texts[text] == nil }
                return region(containing: ref.seedPoint) == nil
            default: return false
            }
        }
        if pruned != selection {
            selection = pruned
            interaction.send(.selectionChanged(isEmpty: selection.isEmpty))
        }

        resolvedSelectedRegions = selection.regions.compactMap { ref in
            if let text = ref.text {
                return ResolvedRegion(ref: ref, segments: [], entities: [], text: text, textContours: textContours(text))
            }
            return region(containing: ref.seedPoint).map {
                ResolvedRegion(ref: ref, segments: $0, entities: entities(bounding: $0, in: sketch, solved: solved),
                               holes: SketchProfileBuilder.holes(of: $0, in: regions))
            }
        }
        func world(_ local: [Point2]) -> [SIMD3<Float>] {
            local.map { point in
                let w = datum.worldPoint(from: point)
                return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
            }
        }
        var outlines = resolvedSelectedRegions.flatMap { region -> [[SIMD3<Float>]] in
            if region.text != nil { return region.textContours.map { world($0 + [$0[0]]) } }
            // The holes through it are outlined too: they're what it isn't.
            return ([region.segments] + region.holes).compactMap { Self.worldOutline(of: $0, datum: datum) }
        }
        for id in selection.entities {
            if let local = Self.entityPolyline(id, sketch: sketch, solved: solved) { outlines.append(world(local)) }
        }
        for id in selection.points {
            if let p = solved.points[id] {
                outlines.append(world(Self.circlePolyline(center: p, radius: 5 * sketchPlaneUnitsPerPoint, steps: 16)))
            }
        }
        assignIfChanged(\.sketchSelectionOutlines, outlines)
    }

    /// The entities whose geometry makes up `region`'s boundary. A region is
    /// a list of `ProfileSegment`s with no entity IDs, so this matches by
    /// position: an entity belongs if three of its own points (ends and
    /// middle) all lie on the region's flattened outline. That tolerance has
    /// to cover the flattening's own chord error on a circle or arc.
    private func entities(bounding region: [ProfileSegment], in sketch: Sketch, solved: SolvedSketch) -> Set<SketchEntityID> {
        var outline = SketchProfileBuilder.flattened(region)
        guard outline.count >= 2 else { return [] }
        if let first = outline.first, let last = outline.last, first != last { outline.append(first) }
        func onOutline(_ p: Point2, tolerance: Double) -> Bool {
            for i in 0..<(outline.count - 1) where Self.distance(from: p, toSegment: outline[i], outline[i + 1]) <= tolerance {
                return true
            }
            return false
        }
        var result: Set<SketchEntityID> = []
        for (id, entity) in sketch.entities {
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else { continue }
                let mid = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                if [a, mid, b].allSatisfy({ onOutline($0, tolerance: 1e-3) }) { result.insert(id) }
            case .circle(let center, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                let tol = 1e-3 + 0.01 * r
                let samples = [0.0, Double.pi / 2, Double.pi].map {
                    Point2(x: c.x + r * cos($0), y: c.y + r * sin($0))
                }
                if samples.allSatisfy({ onOutline($0, tolerance: tol) }) { result.insert(id) }
            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id] else { continue }
                var end = angles.end
                if end < angles.start { end += 2 * Double.pi }
                let tol = 1e-3 + 0.01 * r
                let samples = [angles.start, (angles.start + end) / 2, end].map {
                    Point2(x: c.x + r * cos($0), y: c.y + r * sin($0))
                }
                if samples.allSatisfy({ onOutline($0, tolerance: tol) }) { result.insert(id) }
            }
        }
        return result
    }

    /// An entity's drawn shape, in local sketch coordinates.
    private static func entityPolyline(_ id: SketchEntityID, sketch: Sketch, solved: SolvedSketch) -> [Point2]? {
        switch sketch.entities[id] {
        case .line(let p1, let p2)?:
            guard let a = solved.points[p1], let b = solved.points[p2] else { return nil }
            return [a, b]
        case .circle(let center, _)?:
            guard let c = solved.points[center], let r = solved.radii[id] else { return nil }
            return circlePolyline(center: c, radius: r)
        case .arc(let center, _, _, _)?:
            guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id] else { return nil }
            return arcPolyline(center: c, radius: r, start: angles.start, end: angles.end)
        case nil:
            return nil
        }
    }

    // MARK: - Delete / move the selection

    /// The entities Delete and Move act on: every selected line or circle,
    /// plus every edge of every selected shape.
    private var selectionEntityIDs: Set<SketchEntityID> {
        var ids = Set(selection.entities)
        for region in resolvedSelectedRegions { ids.formUnion(region.entities) }
        return ids
    }

    /// Removes everything selected: lines, circles and shapes (a shape takes
    /// all of its edges with it), whatever uses a selected point, and
    /// selected dimensions. Points and constraints that only existed for the
    /// removed entities go too (`Sketch.removeEntities`).
    func deleteSketchSelection() {
        guard var sketch = activeSketch, selection.hasSketchItems else { return }
        // A text box's sides go only with their text.
        var ids = selectionEntityIDs.subtracting(sketch.textBoxLines)
        let points = Set(selection.points).subtracting(sketch.textBoxCorners)
        for (id, entity) in sketch.entities where !points.isDisjoint(with: entity.pointIDs) { ids.insert(id) }
        for cid in selection.constraints { sketch.constraints[cid] = nil }
        for ref in selection.regions {
            guard let text = ref.text else { continue }
            sketch.removeText(text)
        }
        for (id, text) in sketch.texts {
            if case .atPoint(let p, _) = text.placement, points.contains(p) { sketch.removeText(id) }
        }
        // Text set along a circle that's going goes with it.
        for (id, text) in sketch.texts {
            if case .alongCircle(let circle, _, _) = text.placement, ids.contains(circle) { sketch.removeText(id) }
        }
        sketch.removeEntities(ids)
        sketch.removePoints(points) // placed points (U9) have no entity to take them
        for id in ids { dimensionPlacements.removeValue(forKey: id) }
        selection.clear()
        activeSketch = sketch
        if sketch.entities.isEmpty && sketch.points.isEmpty && sketch.texts.isEmpty {
            solvedSketch = nil
            sketchErrorMessage = nil
            updateSketchRenderGeometry()
        } else {
            resolveActiveSketch()
        }
    }

    /// Whether `point` is on the selection's body -- on a selected line or
    /// circle, or inside / on the edge of a selected shape. Decides if a
    /// Select-mode touch-down starts moving the selection instead of orbiting.
    /// `radius` is in screen points.
    func isPointOnSketchSelection(_ point: Point2, radius: Double) -> Bool {
        guard let sketch = activeSketch else { return false }
        for region in resolvedSelectedRegions where region.contains(point) {
            return true
        }
        if let id = text(at: point), selection.regions.contains(where: { $0.text == id }) { return true }
        for id in selectionEntityIDs {
            if let entity = sketch.entities[id],
               (distance(from: point, to: entity, id: id, in: sketch) ?? .infinity) <= radius { return true }
        }
        return false
    }

    private func beginSelectionMove(at point: Point2) {
        guard let sketch = activeSketch, let solved = solvedSketch else { return }
        var originals: [SketchPointID: Point2] = [:]
        for id in selectionEntityIDs {
            for pointID in sketch.entities[id]?.pointIDs ?? [] {
                if let position = solved.points[pointID] { originals[pointID] = position }
            }
        }
        for pointID in selection.points {
            if let position = solved.points[pointID] { originals[pointID] = position }
        }
        var texts: [SketchTextID: SketchText] = [:]
        for ref in selection.regions {
            guard let id = ref.text, let text = sketch.texts[id] else { continue }
            texts[id] = text
            if case .atPoint(let p, _) = text.placement, let at = solved.points[p] ?? sketch.points[p] { originals[p] = at }
            for corner in text.box?.corners ?? [] {
                if let at = solved.points[corner] ?? sketch.points[corner] { originals[corner] = at }
            }
        }
        guard !originals.isEmpty || !texts.isEmpty else { return }
        selectionMove = SelectionMove(start: point, originals: originals, texts: texts, outlines: sketchSelectionOutlines)
    }

    /// Shows the selection at its dragged position without touching the
    /// solver -- same cheap-preview / real-solve-on-release split as
    /// dragging a point.
    private func previewSelectionMove(to point: Point2) {
        guard var move = selectionMove, let datum = sketchDatum else { return }
        move.delta = Point2(x: point.x - move.start.x, y: point.y - move.start.y)
        selectionMove = move
        var overrides: [SketchPointID: Point2] = [:]
        for (id, original) in move.originals {
            overrides[id] = Point2(x: original.x + move.delta.x, y: original.y + move.delta.y)
        }
        updatePreviewGeometry(overrides: overrides)

        // The highlight rides along.
        let origin = datum.worldPoint(from: .zero)
        let moved = datum.worldPoint(from: move.delta)
        let shift = SIMD3<Float>(Float(moved.x - origin.x), Float(moved.y - origin.y), Float(moved.z - origin.z))
        sketchSelectionOutlines = move.outlines.map { $0.map { $0 + shift } }
    }

    private func commitSelectionMove(endingAt point: Point2) {
        defer { selectionMove = nil }
        guard let move = selectionMove, var sketch = activeSketch else { return }
        guard move.delta.distance(to: .zero) > tapVsDragDistance else {
            // A tap on the selection, not a move: it toggles what's under it.
            sketchTapped(move.start)
            updateSketchRenderGeometry()
            return
        }
        for (id, text) in move.texts { sketch.texts[id] = movedText(text, from: move.start, by: move.delta) }
        let moved = Set(move.originals.keys)
        for (id, original) in move.originals {
            sketch.points[id] = Point2(x: original.x + move.delta.x, y: original.y + move.delta.y)
        }
        // Snaps to geometry that did NOT move would pull the selection
        // straight back -- moving it is how the user detaches it, same as
        // pulling a snapped point apart (Phase 5e).
        let detached = sketch.constraints.filter { _, constraint in
            guard case .coincident(let a, let b) = constraint,
                  case .point(let pa) = a, case .point(let pb) = b else { return false }
            return moved.contains(pa) != moved.contains(pb)
        }.map(\.key)
        for id in detached { sketch.constraints.removeValue(forKey: id) }

        // Selected regions are remembered by a point inside; it moves too.
        for ref in selection.regions {
            selection.replace(.sketchRegion(ref), with: .sketchRegion(SketchRegionRef(seedPoint: Point2(
                x: ref.seedPoint.x + move.delta.x, y: ref.seedPoint.y + move.delta.y), text: ref.text)))
        }
        activeSketch = sketch
        resolveActiveSketch()
    }

    /// A tap on the sketch plane (ROADMAP.md Phase 6a; toggling since U1):
    /// a line or circle under the finger wins, so it can be picked on its
    /// own; otherwise the closed shape the tap is inside; otherwise -- empty
    /// space -- the sketch selection clears.
    /// What a tap at `point` in the open sketch lands on -- shared by the tap
    /// itself and the Pencil's hover highlight, so what's lit is what a tap
    /// picks. A text box's side, then the text, then the nearest line or
    /// curve, then the shape round the point.
    enum SketchTapTarget {
        case entity(SketchEntityID)
        case text(SketchTextID)
        case region([ProfileSegment], all: [[ProfileSegment]])

        var isEntityOrText: Bool {
            if case .region = self { return false }
            return true
        }
    }

    func sketchTapTarget(at point: Point2) -> SketchTapTarget? {
        guard let sketch = activeSketch else { return nil }
        if let line = textBoxLine(at: point), sketch.entities[line] != nil { return .entity(line) }
        if let id = text(at: point) { return .text(id) }
        let regions = solvedSketch.flatMap { try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: $0) } ?? []
        let match = SketchProfileBuilder.region(containing: point, in: regions)
        if let id = nearestEntity(to: point), let entity = sketch.entities[id] {
            // ROADMAP.md U12: inside a shape, construction geometry (a
            // polygon's spokes) takes a precise tap -- a casual one picks
            // the shape.
            let precise = Self.constructionTapPoints
            if !(match != nil && sketch.construction.contains(id)
                 && (distance(from: point, to: entity, id: id, in: sketch) ?? 0) > precise) {
                return .entity(id)
            }
        }
        return match.map { .region($0, all: regions) }
    }

    func sketchTapped(_ point: Point2) {
        guard let sketch = activeSketch else { return }
        defer { showSelectedRegionSettings() }
        // U13: the Text tool places; a tap on a letter picks the whole text.
        if toolMode == .text {
            placeText(at: point)
            return
        }
        switch sketchTapTarget(at: point) {
        case .entity(let id)?:
            if let entity = sketch.entities[id] { selection.tap(.sketchEntity(id, entity.selectionShape)) }
        case .text(let id)?:
            if let existing = selection.regions.first(where: { $0.text == id }) {
                selection.tap(.sketchRegion(existing))
            } else {
                selection.tap(.sketchRegion(SketchRegionRef(seedPoint: point, text: id)))
            }
        case .region(let match, let regions)?:
            // Each tap inside the same shape lands on a different seed point, so
            // "already selected" means "a selected seed is in this shape".
            if let existing = selection.regions.first(where: {
                $0.text == nil && SketchProfileBuilder.region(containing: $0.seedPoint, in: regions) == match
            }) {
                selection.tap(.sketchRegion(existing))
            } else {
                // The stored reference is the tap point itself rather than, say,
                // the region's centroid: it's already known to be inside, it
                // survives the region being reshaped around it, and it needs no
                // recomputation.
                selection.tap(.sketchRegion(SketchRegionRef(seedPoint: point)))
            }
        case nil:
            selection.clear()
        }
    }

    /// The Pencil hovering over the open sketch: the outline of what a tap
    /// there would pick (Adam: "it's pretty hard to select an edge using the
    /// hover on the iPad" -- the hover lit the model under the sketch).
    func sketchHoverOutline(at point: Point2?) -> [[SIMD3<Float>]] {
        guard let point, toolMode == .none, let sketch = activeSketch, let solved = solvedSketch,
              let datum = sketchDatum else { return [] }
        func world(_ p: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: p)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        // A point a tap would toggle (`sketchTouchEnded`): a small square on it.
        if let (_, p) = tappablePoint(near: point) {
            let h = 4 * sketchPlaneUnitsPerPoint
            return [[Point2(x: p.x - h, y: p.y - h), Point2(x: p.x + h, y: p.y - h), Point2(x: p.x + h, y: p.y + h),
                     Point2(x: p.x - h, y: p.y + h), Point2(x: p.x - h, y: p.y - h)].map(world)]
        }
        switch sketchTapTarget(at: point) {
        case .entity(let id)?:
            return Self.entityPolyline(id, sketch: sketch, solved: solved).map { [$0.map(world)] } ?? []
        case .text(let id)?:
            return textContours(id).map { ($0 + [$0[0]]).map(world) }
        case .region(let match, _)?:
            return Self.worldOutline(of: match, datum: datum).map { [$0] } ?? []
        case nil:
            return []
        }
    }

    /// The point a tap toggles rather than the line through it: only one
    /// right under the finger (`pointTapPoints`) -- a corner is grabbed from
    /// further (12 pt) to drag it, but a tap that far along a side means the
    /// side (Adam: "some edges, when selected, select a different thing").
    func tappablePoint(near point: Point2) -> (SketchPointID, Point2)? {
        let reach = Self.pointTapPoints, metric = screenMetric
        // On a text's letters, its own middle point (Line Up or Centre made
        // it) is the text: the point sits in the middle of the letters, just
        // where a finger picks the text, and took every such tap (found by
        // the app tests: after Line Up a tap on the letters selected "1 point").
        let onLetters = text(at: point) != nil
        let middles = onLetters ? textMiddlePoints : []
        return activeSketchPointPositions
            .filter { !middles.contains($0.key) }
            .map { ($0.key, $0.value, metric.length(Point2(x: $0.value.x - point.x, y: $0.value.y - point.y))) }
            .filter { $0.2 <= reach }
            .min { $0.2 < $1.2 }
            .map { ($0.0, $0.1) }
    }

    /// The points standing for a text's middle: each held midway between two
    /// corners of a text's box (`SketchAlignment.middle`).
    var textMiddlePoints: Set<SketchPointID> {
        guard let sketch = activeSketch else { return [] }
        let corners = sketch.textBoxCorners
        guard !corners.isEmpty else { return [] }
        return Set(sketch.constraints.values.compactMap { constraint -> SketchPointID? in
            guard case .symmetric(.point(let a), .point(let b), about: .point(let mid)) = constraint,
                  corners.contains(a), corners.contains(b) else { return nil }
            return mid
        })
    }

    static let pointTapPoints = 6.0

    /// A region's boundary as a closed world-space polyline for the
    /// selection highlight -- the same flattening the kernel's own
    /// point-in-region test uses, so what's highlighted is exactly what a
    /// tap would hit.
    private static func worldOutline(of region: [ProfileSegment], datum: Datum) -> [SIMD3<Float>]? {
        var local = SketchProfileBuilder.flattened(region)
        guard local.count >= 3 else { return nil }
        if let first = local.first, let last = local.last, first.distance(to: last) > 1e-9 {
            local.append(first)
        }
        return local.map { point in
            let world = datum.worldPoint(from: point)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }
    }

    /// Which line entities to hide from dimension display because a
    /// parallel, equal-length twin already shows it (ROADMAP.md Phase 5d).
    /// A rectangle's opposite sides come out equal purely from
    /// `SketchConstructionHelpers.rectangle`'s shared corners + horizontal/
    /// vertical constraints -- there's no separate "equal length"
    /// constraint doing it -- so showing a dimension on both is always
    /// redundant; editing either still moves both, unaffected by this
    /// (display-only). Groups lines by (rounded length, canonical
    /// direction -- sign-normalized so a line and its reverse-wound twin
    /// still match); within a group of 2+, keeps only one (stable but
    /// arbitrary tie-break) visible.
    private static func suppressedParallelDuplicateLines(sketch: Sketch, solved: SolvedSketch) -> Set<SketchEntityID> {
        struct Key: Hashable {
            let length: Int // rounded to 0.01mm
            let dx: Int // rounded direction components (x1000), sign-canonicalized
            let dy: Int
        }
        var groups: [Key: [SketchEntityID]] = [:]
        for (id, entity) in sketch.entities {
            guard case .line(let p1, let p2) = entity,
                  let a = solved.points[p1], let b = solved.points[p2] else { continue }
            let dx = b.x - a.x, dy = b.y - a.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 1e-6 else { continue }
            var ux = dx / length, uy = dy / length
            if ux < -1e-9 || (abs(ux) < 1e-9 && uy < 0) {
                ux = -ux; uy = -uy
            }
            let key = Key(length: Int((length * 100).rounded()), dx: Int((ux * 1000).rounded()), dy: Int((uy * 1000).rounded()))
            groups[key, default: []].append(id)
        }
        var suppressed: Set<SketchEntityID> = []
        for (_, ids) in groups where ids.count > 1 {
            let sorted = ids.sorted { $0.uuid.isOrdered(before: $1.uuid) }
            suppressed.formUnion(sorted.dropFirst())
        }
        return suppressed
    }

    /// Always-visible length/radius labels for every committed entity, and
    /// the strokes that draw each dimension -- ROADMAP.md Phase 5b's fix for
    /// "how do I select a line to edit its dimension": every entity's current
    /// value is on screen (via `Renderer.project`, in `ContentView`) and
    /// directly tappable (`selectSketchEntity`). Layout -- inline when the
    /// label fits, arrows-outside with the label moved clear when it doesn't,
    /// all sized in screen points -- is `DimensionLayout`'s (Phase 6l); this
    /// only feeds it the sketch and maps the result into world space. A
    /// line's dragged `dimensionPlacements` offset (Phase 5g/5i) is honoured;
    /// `suppressing` (see `suppressedParallelDuplicateLines`) skips a
    /// redundant twin -- a rectangle's opposite sides are always equal by
    /// construction, so there's no need to show both.
    private func dimensionAnnotations(
        sketch: Sketch, solved: SolvedSketch, datum: Datum, suppressing: Set<SketchEntityID>
    ) -> (labels: [SketchDimensionLabel], lines: [[SIMD3<Float>]]) {
        func world(_ p: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: p)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        let scale = sketchPlaneUnitsPerPoint
        let points = Array(solved.points.values)
        let centroid = points.isEmpty ? nil : Point2(
            x: points.map(\.x).reduce(0, +) / Double(points.count),
            y: points.map(\.y).reduce(0, +) / Double(points.count))

        var labels: [SketchDimensionLabel] = []
        var lines: [[SIMD3<Float>]] = []
        // U13: a line's or circle's size is shown strong only when it's a
        // dimension the user set, or it's selected; otherwise faint.
        let selectedEntities = Set(selection.entities)
        func add(_ id: SketchEntityID, _ text: String, _ annotation: DimensionLayout.Annotation?, driving: Bool = true) {
            guard let annotation else { return }
            labels.append(SketchDimensionLabel(id: id, text: text, worldPosition: world(annotation.label), driving: driving,
                                               emphasized: driving || selectedEntities.contains(id)))
            lines += annotation.polylines.map { $0.map(world) }
        }
        // Which lengths and radii are set, once -- not a scan of every
        // constraint for every line (perf sweep: ~1 ms at 100 entities, per layout).
        var drivenPairs: Set<[SketchPointID]> = [], drivenRadii: Set<SketchEntityID> = []
        for constraint in sketch.constraints.values {
            switch constraint {
            case .distance(.point(let x), .point(let y), _): drivenPairs.insert([x, y]); drivenPairs.insert([y, x])
            case .radius(let id, _): drivenRadii.insert(id)
            default: break
            }
        }
        func drivesLength(_ p1: SketchPointID, _ p2: SketchPointID) -> Bool { drivenPairs.contains([p1, p2]) }
        func drivesRadius(_ id: SketchEntityID) -> Bool { drivenRadii.contains(id) }

        // Projected references (round 3: a face sketch brings its body's
        // edges in) carry fixed sizes, not dimensions anyone set -- no labels.
        let projected = Set(sketch.projections.flatMap(\.entities))
        // A text box's sides are sized by its letters: nothing to set.
        let boxed = sketch.textBoxLines, boxOwn = sketch.textBoxConstraints
        for (id, entity) in sketch.entities where !suppressing.contains(id) && !projected.contains(id) && !boxed.contains(id) {
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else { continue }
                // Construction lines (U9) show a length only once it drives them.
                let driving = drivesLength(p1, p2)
                if sketch.construction.contains(id), !driving { continue }
                let placement = dimensionPlacements[id] ?? .inline
                let text = LengthUnit.current.formatFixed(a.distance(to: b))
                add(id, text, DimensionLayout.linear(
                    a: a, b: b, offset: placement.perpendicular, alongFraction: placement.alongFraction,
                    labelWidthPoints: DimensionLayout.labelWidthPoints(for: text), unitsPerPoint: scale,
                    awayFrom: centroid), driving: driving)
            case .circle(let center, _), .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                let text = "R" + LengthUnit.current.formatFixed(r)
                add(id, text, DimensionLayout.radial(
                    center: c, radius: r,
                    labelWidthPoints: DimensionLayout.labelWidthPoints(for: text), unitsPerPoint: scale),
                    driving: drivesRadius(id))
            }
        }
        for dim in Self.pointDimensions(in: sketch) {
            guard let a = solved.points[dim.a], let b = solved.points[dim.b] else { continue }
            let text = LengthUnit.current.formatFixed(a.distance(to: b))
            add(SketchEntityID(uuid: dim.id.uuid), text, DimensionLayout.linear(
                a: a, b: b, labelWidthPoints: DimensionLayout.labelWidthPoints(for: text),
                unitsPerPoint: scale, awayFrom: centroid))
        }
        // ROADMAP.md Phase U4: line-to-line distances and angles.
        for (cid, constraint) in sketch.constraints.sorted(by: { $0.key.uuid.isOrdered(before: $1.key.uuid) })
            where !boxOwn.contains(cid) {
            func ends(_ line: SketchEntityID) -> (Point2, Point2)? {
                guard case .line(let p1, let p2)? = sketch.entities[line],
                      let a = solved.points[p1], let b = solved.points[p2] else { return nil }
                return (a, b)
            }
            switch constraint {
            case .pointLineDistance(.point(let pid), let line, _):
                guard let p = solved.points[pid], let (a, b) = ends(line) else { continue }
                let len = a.distance(to: b)
                guard len > 1e-9 else { continue }
                let t = ((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) / (len * len)
                let foot = Point2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                let text = LengthUnit.current.formatFixed(foot.distance(to: p))
                add(SketchEntityID(uuid: cid.uuid), text, DimensionLayout.linear(
                    a: foot, b: p, labelWidthPoints: DimensionLayout.labelWidthPoints(for: text),
                    unitsPerPoint: scale, awayFrom: centroid))
            case .angle(let l1, let l2, let value):
                guard let (a1, a2) = ends(l1), let (b1, b2) = ends(l2) else { continue }
                // At the lines' intersection (or between their middles if it's
                // far off), with an arc between them.
                let d1 = Point2(x: a2.x - a1.x, y: a2.y - a1.y), d2 = Point2(x: b2.x - b1.x, y: b2.y - b1.y)
                let denom = d1.x * d2.y - d1.y * d2.x
                let mid1 = Point2(x: (a1.x + a2.x) / 2, y: (a1.y + a2.y) / 2)
                let mid2 = Point2(x: (b1.x + b2.x) / 2, y: (b1.y + b2.y) / 2)
                var vertex = Point2(x: (mid1.x + mid2.x) / 2, y: (mid1.y + mid2.y) / 2)
                if abs(denom) > 1e-9 {
                    let t = ((b1.x - a1.x) * d2.y - (b1.y - a1.y) * d2.x) / denom
                    let x = Point2(x: a1.x + d1.x * t, y: a1.y + d1.y * t)
                    if x.distance(to: mid1) < 4 * (a1.distance(to: a2) + b1.distance(to: b2)) { vertex = x }
                }
                // Arms toward each line's middle from the vertex.
                func arm(_ m: Point2, _ d: Point2) -> Double {
                    let dir = m.distance(to: vertex) > 1e-9 ? Point2(x: m.x - vertex.x, y: m.y - vertex.y) : d
                    return atan2(dir.y, dir.x)
                }
                var start = arm(mid1, d1), end = arm(mid2, d2)
                var sweep = end - start
                while sweep > .pi { sweep -= 2 * .pi }
                while sweep < -.pi { sweep += 2 * .pi }
                end = start + sweep
                if sweep < 0 { swap(&start, &end) }
                let r = 28 * scale
                let arc = Self.arcPolyline(center: vertex, radius: r, start: start, end: end, steps: 16)
                let middle = (start + end) / 2
                let label = Point2(x: vertex.x + cos(middle) * (r + 14 * scale), y: vertex.y + sin(middle) * (r + 14 * scale))
                let text = String(format: "%.1f°", abs(value) * 180 / .pi)
                labels.append(SketchDimensionLabel(id: SketchEntityID(uuid: cid.uuid), text: text, worldPosition: world(label)))
                lines.append(arc.map(world))
            default:
                continue
            }
        }
        return (labels, lines)
    }

    /// `a`/`b` offset perpendicular to the line by `offset` (signed, mm) --
    /// shared by `dimensionLabels`/`dimensionLines` (drawing) and
    /// `AppModel.activeDimensionLinePositions` (hit-testing), so both agree
    /// on exactly where a dimension currently renders. `nil` for a
    /// degenerate (near-zero-length) line.
    private static func lineOffsetEndpoints(a: Point2, b: Point2, offset: Double) -> (Point2, Point2)? {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 1e-6 else { return nil }
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        return (
            Point2(x: a.x + nx * offset, y: a.y + ny * offset),
            Point2(x: b.x + nx * offset, y: b.y + ny * offset)
        )
    }

    /// Every entity as strokes -- construction geometry dashed (U9) -- and a
    /// small cross (`markSize` across) at each placed point.
    private static func committedPolylines(sketch: Sketch, solved: SolvedSketch, markSize: Double = 1.5) -> [[Point2]] {
        var result: [[Point2]] = []
        for (id, entity) in sketch.entities {
            guard let polyline = entityPolyline(id, sketch: sketch, solved: solved) else { continue }
            if sketch.construction.contains(id) {
                result += dashed(polyline, dash: markSize * 0.8)
            } else {
                result.append(polyline)
            }
        }
        for id in sketch.standalonePoints {
            guard let p = solved.points[id] else { continue }
            let h = markSize / 2
            result.append([Point2(x: p.x - h, y: p.y - h), Point2(x: p.x + h, y: p.y + h)])
            result.append([Point2(x: p.x - h, y: p.y + h), Point2(x: p.x + h, y: p.y - h)])
        }
        // Round 4: a "+" at every circle's and arc's centre (the part's own
        // too, on a face sketch) -- something to see and tap to centre on.
        var centres: Set<SketchPointID> = []
        for entity in sketch.entities.values {
            switch entity {
            case .circle(let c, _), .arc(let c, _, _, _): centres.insert(c)
            case .line: break
            }
        }
        for c in centres {
            guard let p = solved.points[c] else { continue }
            result.append([Point2(x: p.x - markSize, y: p.y), Point2(x: p.x + markSize, y: p.y)])
            result.append([Point2(x: p.x, y: p.y - markSize), Point2(x: p.x, y: p.y + markSize)])
        }
        return result
    }

    /// A polyline as dashes `dash` long with equal gaps.
    private static func dashed(_ polyline: [Point2], dash: Double) -> [[Point2]] {
        guard dash > 0, polyline.count >= 2 else { return [polyline] }
        var out: [[Point2]] = []
        var current: [Point2] = []
        var drawing = true
        var left = dash
        for i in 0..<(polyline.count - 1) {
            var a = polyline[i]
            let b = polyline[i + 1]
            var segment = a.distance(to: b)
            while segment > 1e-12 {
                let step = min(left, segment)
                let t = step / segment
                let next = Point2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                if drawing {
                    if current.isEmpty { current.append(a) }
                    current.append(next)
                }
                segment -= step
                left -= step
                a = next
                if left <= 1e-12 {
                    if drawing, current.count >= 2 { out.append(current) }
                    current = []
                    drawing.toggle()
                    left = dash
                }
            }
        }
        if drawing, current.count >= 2 { out.append(current) }
        return out
    }

    private static func circlePolyline(center: Point2, radius: Double, steps: Int = 32) -> [Point2] {
        (0...steps).map { i in
            let angle = Double(i) / Double(steps) * 2 * Double.pi
            return Point2(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }

    static func arcPolyline(center: Point2, radius: Double, start: Double, end: Double, steps: Int = 24) -> [Point2] {
        (0...steps).map { i in
            let t = start + (end - start) * Double(i) / Double(steps)
            return Point2(x: center.x + radius * cos(t), y: center.y + radius * sin(t))
        }
    }

    // MARK: - Picking (Phase 3; selection since U1, see AppModel+Selection.swift)

    static func midpoint(of polyline: EdgePolylines.Polyline) -> Point3 { polyline.midpoint }

    /// What export writes: every visible body (ROADMAP.md Phase U6), as one
    /// compound when there's more than one -- before U6 only the tip was
    /// exported, silently leaving staged bodies out of the file.
    private func exportShape() throws -> Shape {
        let shapes = doc.visibleBodies.compactMap { evaluatedShapes[$0.head] }
        guard !shapes.isEmpty else { throw ExportError.noShape }
        return shapes.count == 1 ? shapes[0] : try Shape.compound(shapes)
    }

    /// Exports go to Exports/<project name>.step (or .stl), in Files --
    /// the newest export of a project replaces its last one of that kind.
    /// Each visible body as a part of its own, named as in the Outliner and in
    /// the colour the canvas draws it (HANDOFF 6.4.8: it was one anonymous
    /// shape, so another CAD app or a slicer listed "Unnamed").
    func exportSTEP() throws -> URL {
        let url = projects.exportURL(for: projectName, fileExtension: "step")
        let parts = doc.visibleBodies.compactMap { body in evaluatedShapes[body.head].map { (shape: $0, name: body.name) } }
        guard !parts.isEmpty else { throw ExportError.noShape }
        try Shape.exportSTEP(parts: parts, colour: Self.bodyColour, to: url.path)
        return url
    }

    /// What the canvas draws a body in (`Shaders.metal`'s base colour).
    static let bodyColour = (red: 0.72, green: 0.74, blue: 0.78)

    /// 3MF -- what slicers prefer (HANDOFF 6.6.3): one named object per
    /// visible body, in millimetres, meshed finer than the screen's.
    func export3MF() throws -> URL {
        let url = projects.exportURL(for: projectName, fileExtension: "3mf")
        try MeshExport.threeMF(try exportParts()).write(to: url)
        return url
    }

    func exportOBJ() throws -> URL {
        let url = projects.exportURL(for: projectName, fileExtension: "obj")
        try MeshExport.obj(try exportParts()).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Each visible body, meshed for a file: 0.02 mm, finer than any zoom level.
    private func exportParts() throws -> [MeshExport.Part] {
        let parts = try doc.visibleBodies.compactMap { body -> MeshExport.Part? in
            guard let shape = evaluatedShapes[body.head] else { return nil }
            return MeshExport.Part(name: body.name, mesh: try shape.copied().tessellated(deflection: 0.02))
        }
        guard !parts.isEmpty else { throw ExportError.noShape }
        return parts
    }

    func exportSTL() throws -> URL {
        let url = projects.exportURL(for: projectName, fileExtension: "stl")
        try exportShape().exportSTL(to: url.path, deflection: 0.1)
        return url
    }

    enum ExportError: Error, CustomStringConvertible {
        case noShape
        var description: String { "no valid shape to export yet" }
    }

    /// Autosave, debounced and off the main thread (U13). It used to encode
    /// the whole document as pretty-printed JSON and write it to disk on the
    /// main thread on *every* evaluation -- every frame of every drag.
    /// Now the latest document is written once things go quiet for a moment,
    /// and at once when the app leaves the foreground (`flushAutosave`).
    private static let autosaveQueue = DispatchQueue(label: "CadApp.autosave", qos: .utility)
    private static let autosaveDelay: TimeInterval = 0.5

    private func scheduleAutosave(_ document: Document) {
        pendingAutosave?.cancel()
        let work = Self.autosaveWork(document, to: projectURL)
        pendingAutosave = work
        Self.autosaveQueue.asyncAfter(deadline: .now() + Self.autosaveDelay, execute: work)
        pendingAutosaveDocument = document
    }

    /// Writes any autosave still waiting, before returning.
    func flushAutosave() {
        guard let work = pendingAutosave, let document = pendingAutosaveDocument else { return }
        work.cancel()
        pendingAutosave = nil
        pendingAutosaveDocument = nil
        let url = projectURL
        Self.autosaveQueue.sync { Self.writeAutosave(document, to: url) }
    }

    /// Made outside the main actor: a closure formed in a `@MainActor`
    /// method is main-actor isolated, and Swift traps when it then runs on
    /// the autosave queue (it did -- every launch, in the first UI test run).
    private nonisolated static func autosaveWork(_ document: Document, to url: URL) -> DispatchWorkItem {
        DispatchWorkItem { writeAutosave(document, to: url) }
    }

    private nonisolated static func writeAutosave(_ document: Document, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted] // SS3.5
        guard let data = try? encoder.encode(document) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Restores the full `Document` (every feature, every sketch) of a
    /// project. `-freshDocument` (UI tests) uses an empty temporary
    /// `ProjectStore`, so a test never inherits the last run's work.
    private static func loadDocument(at url: URL, store: ProjectStore) -> Document? {
        guard let data = try? store.read(url) else { return nil }
        return try? JSONDecoder().decode(Document.self, from: data)
    }
}

extension AppModel {
    /// A slot's outline while it's dragged out.
    static func slotPreview(from a: Point2, to b: Point2, width: Double) -> [Point2] {
        let length = a.distance(to: b)
        guard length > 1e-9 else { return [] }
        let r = width / 2, theta = atan2(b.y - a.y, b.x - a.x)
        func arc(_ c: Point2, from start: Double) -> [Point2] {
            (0...16).map { i in
                let t = start + .pi * Double(i) / 16
                return Point2(x: c.x + r * cos(t), y: c.y + r * sin(t))
            }
        }
        let ends = arc(b, from: theta - .pi / 2) + arc(a, from: theta + .pi / 2)
        return ends + [ends[0]]
    }
}
