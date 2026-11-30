import MetalKit
import QuartzCore
import simd
import CadKernel

/// Layout must match Shaders.metal's `Uniforms` field-for-field. Both sides
/// are plain, naturally-aligned scalar/vector fields in declaration order,
/// which Swift and Metal happen to lay out identically for structs this
/// simple -- same convention Phase 1 already relied on for the single-field
/// version of this struct.
struct Uniforms {
    var modelViewProjection: float4x4
    var eye: SIMD4<Float>          // xyz used, w padding
    var viewportSize: SIMD2<Float> // drawable size, pixels
    var lineWidthPx: Float
    var highlightId: UInt32
    /// ROADMAP.md Phase 4: sketch strokes reuse `vertex_edge`/`fragment_edge`
    /// wholesale (SS6's wide-line pipeline) rather than a new one -- this
    /// just tints them apart from B-Rep edges and keeps them out of the
    /// face/edge ID-buffer picking space (sketch entities aren't pickable
    /// through that path in v1). Phase 5b widened this from a bool to a
    /// small kind tag so the same pipeline can also draw the active sketch
    /// plane's grid/axes; Phase 5c added dimension annotations, Phase 5e a
    /// point-drag snap highlight (0 = B-Rep edge, 1 = sketch stroke,
    /// 2 = datum grid/axis, 3 = dimension annotation, 4 = snap highlight).
    var lineKind: UInt32
    /// ROADMAP.md Phase U11: the section cut (normal xyz, offset w); zero for none.
    var clipPlane = SIMD4<Float>(0, 0, 0, 0)
}

/// One expanded vertex of a wide-line edge quad (cad-app-design.md SS6.2).
/// Every vertex carries its own endpoint, the segment's *other* endpoint,
/// and a +-1 side -- the vertex shader does the screen-space expansion.
private struct EdgeVertex {
    var ownPosition: SIMD3<Float>
    var otherPosition: SIMD3<Float>
    var side: Float
    var edgeId: UInt32
}

private struct FaceVertex {
    var position: SIMD3<Float>
    /// The surface's normal (U13); zero shades flat (section caps).
    var normal: SIMD3<Float> = .zero
    var faceId: UInt32
}

/// A pick result decoded from the ID-buffer texel at a screen point
/// (cad-app-design.md SS6.2: "picking is a single texel read"). `Int`
/// indices here are the same enumeration every other edge/face-indexed
/// `Shape` API uses, so a picked edge is already a valid fillet/chamfer
/// input -- wiring that up to an actual selection UI is Phase 5 scope
/// (ROADMAP.md), not this phase's.
enum PickResult: Equatable {
    case face(Int)
    case edge(Int)

    fileprivate init?(encodedId: UInt32) {
        guard encodedId != 0 else { return nil }
        if encodedId & Renderer.edgeIdFlag != 0 {
            self = .edge(Int((encodedId & ~Renderer.edgeIdFlag) - 1))
        } else {
            self = .face(Int(encodedId - 1))
        }
    }

    fileprivate var encodedId: UInt32 {
        switch self {
        case .face(let i): return UInt32(i) + 1
        case .edge(let i): return Renderer.edgeIdFlag | (UInt32(i) + 1)
        }
    }
}

/// Phase 3 renderer (ROADMAP.md "Renderer completion"): ID-buffer picking
/// via a second MRT color attachment, wide-line edges via vertex-shader
/// quad expansion, edge polylines pulled from the kernel bridge instead of
/// triangle boundaries, adaptive tessellation on zoom (via
/// `onDistanceChanged`), and hover/tap highlight. Silhouette readability on
/// curved surfaces is a fragment-shader rim effect (see Shaders.metal) --
/// no separate silhouette geometry.
@MainActor
final class Renderer: NSObject, MTKViewDelegate {
    /// Top bit of an ID-buffer texel marks it as an edge id rather than a
    /// face id -- must match Shaders.metal's `kEdgeIdFlag`. `nonisolated`
    /// (it's an immutable constant, safe from any context) so `PickResult`,
    /// which isn't itself `@MainActor`, can reference it.
    nonisolated static let edgeIdFlag: UInt32 = 0x8000_0000

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let facePipelineState: MTLRenderPipelineState
    private let edgePipelineState: MTLRenderPipelineState
    /// `edgePipelineState` with the ID attachment masked off (ROADMAP.md
    /// Phase 6l), for every line that isn't a pickable B-Rep edge -- grids,
    /// axes, sketch strokes, dimensions, measurements, highlights. They used
    /// to write id 0 ("background"), so wherever one crossed in front of a
    /// face, a tap on it picked nothing and cleared the selection.
    private let overlayPipelineState: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    /// `.lessEqual` variant, for overlays drawn deliberately coincident with
    /// geometry already in the depth buffer -- see its creation in `init`.
    private let coincidentDepthState: MTLDepthStencilState

    private var vertexBuffer: MTLBuffer?
    private var indexBuffer: MTLBuffer?
    private var indexCount = 0

    private var edgeVertexBuffer: MTLBuffer?
    private var edgeIndexBuffer: MTLBuffer?
    private var edgeIndexCount = 0

    /// Sketch strokes (ROADMAP.md Phase 4) -- separate buffer/draw call from
    /// `edgeVertexBuffer`'s B-Rep edges, same pipeline, tinted via
    /// `Uniforms.lineKind`. `edgeId` here is a per-entity index local to the
    /// active sketch, not a kernel edge index -- not fed into the ID-buffer
    /// picking space.
    private var sketchVertexBuffer: MTLBuffer?
    private var sketchIndexBuffer: MTLBuffer?
    private var sketchIndexCount = 0

    /// The open sketch's letters and the stroke being drawn, drawn like its
    /// lines but uploaded on their own (HANDOFF 6.2.1, 6.2.4): one buffer for
    /// everything re-uploaded ~5k text points -- ~0.9 MB -- on every sample
    /// of a stroke, for a preview of a few points.
    private var sketchTextLines = WideLines()
    private var sketchPreviewLines = WideLines()

    /// The active sketch plane's grid + X/Y axes (ROADMAP.md Phase 5b) --
    /// same pipeline/buffers shape as `sketchVertexBuffer`, distinguished by
    /// `Uniforms.lineKind == 2`; `EdgeVertex.edgeId` here is repurposed as a
    /// small kind tag (0 = grid line, 1 = X axis, 2 = Y axis) rather than a
    /// per-entity index, read by `fragment_edge` to color axes apart from
    /// plain grid lines. See `update(sketchDatum:)`.
    /// Real CAD-style dimension annotations (ROADMAP.md Phase 5c) --
    /// extension lines, offset dimension lines, and arrowhead chevrons,
    /// same pipeline/buffer shape as `sketchVertexBuffer`, distinguished by
    /// `Uniforms.lineKind == 3`.
    private var dimensionVertexBuffer: MTLBuffer?
    private var dimensionIndexBuffer: MTLBuffer?
    private var dimensionIndexCount = 0

    /// 3D measurement lines (ROADMAP.md Phase 6j), `Uniforms.lineKind == 7`;
    /// `EdgeVertex.edgeId` carries the colour tag.
    private var measureVertexBuffer: MTLBuffer?
    private var measureIndexBuffer: MTLBuffer?
    private var measureIndexCount = 0
    private var lastMeasureSignature: [[Float]] = []

    /// The snap-candidate highlight ring while dragging an existing sketch
    /// point (ROADMAP.md Phase 5e) -- same pipeline/buffer shape again,
    /// `Uniforms.lineKind == 4`.
    private var snapHighlightVertexBuffer: MTLBuffer?
    private var snapHighlightIndexBuffer: MTLBuffer?
    private var snapHighlightIndexCount = 0
    private var selectedRegionVertexBuffer: MTLBuffer?
    private var selectedRegionIndexBuffer: MTLBuffer?
    private var selectedRegionIndexCount = 0
    /// What a Pencil tap would pick in the open sketch, lit as it hovers
    /// (`lineKind == 12`, the model's hover orange).
    private var sketchHoverVertexBuffer: MTLBuffer?
    private var sketchHoverIndexBuffer: MTLBuffer?
    private var sketchHoverIndexCount = 0
    private var lastSketchHover: [[SIMD3<Float>]] = []
    /// Construction planes (ROADMAP.md Phase U2), as outlines; `edgeId` is
    /// 1 for a selected plane, 0 otherwise.
    private var planeVertexBuffer: MTLBuffer?
    private var planeIndexBuffer: MTLBuffer?
    private var planeIndexCount = 0
    private var lastPlaneSignature: [Float] = []

    /// The Move gizmo's rings and pivot, and dotted snap guides (ROADMAP.md
    /// Phase U8), `Uniforms.lineKind == 9`, drawn over everything;
    /// `EdgeVertex.edgeId` carries the colour tag (`AppModel.GizmoLine`).
    private var gizmoVertexBuffer: MTLBuffer?
    private var gizmoIndexBuffer: MTLBuffer?
    private var gizmoIndexCount = 0
    private var lastGizmoSignature: [Float] = []
    private var alwaysDepthState: MTLDepthStencilState!

    /// ROADMAP.md U13: one procedural grid (`vertex_grid`/`fragment_grid`)
    /// instead of line geometry. Before, three fixed 200 mm grids (XY, XZ,
    /// YZ) were always drawn, opaque, with a second 400 mm grid on top while
    /// sketching -- two spacings on one plane, colours that disagreed, and a
    /// grid that never changed with zoom. Now: the ground (XY) grid, or the
    /// open sketch's plane instead of it; XZ/YZ only when looked at square
    /// on; spacing that follows the zoom (`gridSteps`), minor lines that fade
    /// before they crowd, and a fade with distance and at grazing angles.
    private var gridPipelineState: MTLRenderPipelineState!
    private var gridDepthState: MTLDepthStencilState!
    /// The open sketch's plane (nil: the world grid shows instead).
    var sketchDatum: Datum?
    /// The world Z axis (blue), the one axis the ground grid can't draw --
    /// rebuilt only when the grid's size changes a lot.
    private var zAxisVertexBuffer: MTLBuffer?
    private var zAxisIndexBuffer: MTLBuffer?
    private var zAxisIndexCount = 0
    private var zAxisLength: Float = 0
    /// The grid's minor spacing, mm, as last reported.
    var onGridStepChanged: ((Double) -> Void)?
    private var lastGridStep: Double?

    /// What the model's buffers were last built from (U13): `update(mesh:)`
    /// and `update(edges:)` ran on every SwiftUI update and rebuilt the whole
    /// model's vertex buffers each time -- every frame, while anything
    /// overlaid on the canvas was moving. Now they rebuild only when the
    /// model's geometry revision changes.
    private var lastGeometryRevision: Int?
    private var lastSketchPolylines: [[SIMD3<Float>]]?
    private var lastSketchDimensionLines: [[SIMD3<Float>]]?
    private var lastSketchSnapHighlight: [SIMD3<Float>]?
    private var lastSketchSelection: [[SIMD3<Float>]]?
    private var lastProjectedLabels: [ProjectedLabel] = []

    /// The pick buffers (face/edge id per pixel). Picks read `idTexture`, the
    /// newest one the GPU has finished; each frame draws into another one
    /// from the pool that's neither that nor still being drawn. With one
    /// buffer, flagged not-ready while each frame was on the GPU, a pick in
    /// that part of every frame found nothing -- the view redraws all the
    /// time, so taps missed and the hover highlight flickered (perf sweep).
    /// All of this state is main-thread (frames are encoded there, and the
    /// completion hops back).
    private var idTexture: MTLTexture?
    private var idTexturePool: [MTLTexture] = []
    private var idTexturesInFlight: Set<ObjectIdentifier> = []
    private var idTextureSize = CGSize.zero
    private var idTextureReady: Bool { idTexture != nil }

    /// A pick buffer that nothing is reading or drawing into.
    private func freeIDTexture() -> MTLTexture? {
        if let free = idTexturePool.first(where: {
            $0 !== idTexture && !idTexturesInFlight.contains(ObjectIdentifier($0))
        }) { return free }
        guard idTexturePool.count < 5, idTextureSize.width > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Uint, width: Int(idTextureSize.width), height: Int(idTextureSize.height), mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        idTexturePool.append(texture)
        return texture
    }

    var camera = Camera()
    /// Hover preview (SS7.3), drawn over the selection.
    var highlight: PickResult?
    /// What's selected (ROADMAP.md Phase U1), drawn in the selection colour.
    var selectionHighlight = SelectionHighlight()
    /// The section view's cut (ROADMAP.md Phase U11), nil when off.
    var sectionPlane: SIMD4<Float>?
    /// U12: show only the cut faces, not the bodies.
    var sectionOnly = false

    /// The section's true cut faces (ROADMAP.md U12, `lineKind` 10 on the face
    /// pipeline) and their outlines (`lineKind` 11) -- real capping geometry,
    /// where U11 drew the part's back faces in the section colour (which
    /// showed through a thin wall seen edge-on).
    private var capVertexBuffer: MTLBuffer?
    private var capIndexBuffer: MTLBuffer?
    private var capIndexCount = 0
    private var capEdgeVertexBuffer: MTLBuffer?
    private var capEdgeIndexBuffer: MTLBuffer?
    private var capEdgeIndexCount = 0
    private var lastCapGeneration: Int?

    /// `selectionHighlight` packed the way `Shaders.metal` reads it: two
    /// counts, then `maxSelectionRanges` face-id pairs, then as many
    /// edge-index pairs. Past the cap a selection simply stops showing more.
    private static let maxSelectionRanges = 32
    private var selectionWords: [UInt32] {
        var words = [UInt32](repeating: 0, count: 2 + 4 * Self.maxSelectionRanges)
        let faces = selectionHighlight.faceRanges.prefix(Self.maxSelectionRanges)
        let edges = selectionHighlight.edgeRanges.prefix(Self.maxSelectionRanges)
        words[0] = UInt32(faces.count)
        words[1] = UInt32(edges.count)
        for (i, r) in faces.enumerated() {
            words[2 + 2 * i] = UInt32(r.lowerBound); words[3 + 2 * i] = UInt32(r.upperBound)
        }
        let edgeBase = 2 + 2 * Self.maxSelectionRanges
        for (i, r) in edges.enumerated() {
            words[edgeBase + 2 * i] = UInt32(r.lowerBound); words[edgeBase + 1 + 2 * i] = UInt32(r.upperBound)
        }
        return words
    }

    /// Screen position for every currently-visible sketch dimension label
    /// (ROADMAP.md Phase 5b) -- set by `MetalView` from `AppModel`'s
    /// `sketchDimensionLabels`, re-projected every frame in `draw(in:)` via
    /// the already-existing `project(_:viewSize:)` and handed back out
    /// through `onLabelsProjected` so `ContentView` can overlay tappable
    /// SwiftUI labels that track the camera with no extra plumbing --
    /// same "renderer reports, App layer owns the closure" shape as
    /// `onDistanceChanged`.
    var sketchDimensionLabels: [SketchDimensionLabel] = []
    var onLabelsProjected: (([ProjectedLabel]) -> Void)?


    /// Where the extrude drag arrow sits on screen (ROADMAP.md Phase 6e):
    /// the projected end of the extrusion, which way "more" points on screen
    /// (unit vector), and how many screen points one mm of travel covers
    /// along it -- what the drag converts finger movement to distance with.
    struct ProjectedHandle: Equatable {
        let kind: AppModel.DragHandleKind
        let screenPosition: CGPoint
        let screenDirection: CGVector
        let pointsPerMM: CGFloat
        /// How far the driven face's outline reaches from `screenPosition` on
        /// screen -- the glyph sits beyond it (ROADMAP.md Phase U5).
        let clearance: CGFloat
        /// The view the position is in -- the glyph keeps inside it.
        let viewSize: CGSize
    }

    /// The drag glyphs (ROADMAP.md Phase 6e, generalised in U5, several at
    /// once since U8 -- a box's three sizes).
    var dragHandles: [AppModel.DragHandleGeometry] = []
    var onHandlesProjected: (([ProjectedHandle]) -> Void)?
    private var lastProjectedHandles: [ProjectedHandle] = []

    /// A Move rotation ring on screen (ROADMAP.md Phase U8): its centre, where
    /// its knob sits (the point of the ring widest on screen), and `facing`,
    /// +1 when its axis points at the viewer -- a turn that looks
    /// anticlockwise on screen is then positive about the axis.
    struct ProjectedRing: Equatable, Identifiable {
        let axis: Int
        let centre: CGPoint
        let knob: CGPoint
        let facing: CGFloat
        var id: Int { axis }
    }
    var rotateRings: [AppModel.RotateRingGeometry] = []
    var onRingsProjected: (([ProjectedRing]) -> Void)?
    private var lastProjectedRings: [ProjectedRing] = []

    /// The Move tool's three axis arrows (ROADMAP.md Phase 6i), projected the
    /// same way as the extrude arrow.
    struct ProjectedMoveHandle: Equatable, Identifiable {
        let axis: Int
        let screenPosition: CGPoint
        let screenDirection: CGVector
        let pointsPerMM: CGFloat
        var id: Int { axis }
    }
    var moveHandles: [AppModel.MoveHandleGeometry] = []
    var onMoveHandlesProjected: (([ProjectedMoveHandle]) -> Void)?
    private var lastProjectedMoveHandles: [ProjectedMoveHandle] = []

    /// 3D measurement value labels, projected each frame (Phase 6j).
    struct ProjectedMeasureLabel: Equatable, Identifiable {
        let id: MeasurementID
        let text: String
        let editable: Bool
        let screenPosition: CGPoint
    }
    var measureLabels: [AppModel.MeasureLabelGeometry] = []
    var onMeasureLabelsProjected: (([ProjectedMeasureLabel]) -> Void)?
    private var lastProjectedMeasureLabels: [ProjectedMeasureLabel] = []

    /// The selection's world anchor and where it lands on screen, reported
    /// when it moves (ROADMAP.md Phase U2/U3: the panel and Smart menu).
    var selectionAnchor: SIMD3<Float>?
    var onSelectionAnchorProjected: ((CGPoint?) -> Void)?
    private var lastProjectedAnchor: CGPoint?
    private var anchorReported = false

    /// The Move pivot and where it lands on screen (ROADMAP.md U12).
    var pivotPoint: SIMD3<Float>?
    var onPivotProjected: ((CGPoint?) -> Void)?
    private var lastProjectedPivot: CGPoint?
    private var pivotReported = false

    /// Constraint glyphs (ROADMAP.md Phase U4), projected like the labels.
    struct ProjectedGlyph: Identifiable, Equatable {
        let id: String
        let constraint: SketchConstraintID?
        let symbol: String
        let faint: Bool
        let screenPosition: CGPoint
        var conflicting = false
    }
    var sketchGlyphs: [SketchGlyph] = []
    var onGlyphsProjected: (([ProjectedGlyph]) -> Void)?
    private var lastProjectedGlyphs: [ProjectedGlyph] = []

    struct ProjectedLabel: Identifiable, Equatable {
        let id: SketchEntityID
        let text: String
        let screenPosition: CGPoint
        var emphasized = true
    }

    /// Called (at most once per frame) when the camera distance has moved
    /// enough to warrant re-tessellating at a different deflection
    /// (cad-app-design.md SS6.2 "adaptive deflection"). The renderer only
    /// reports the new distance -- it has no `Shape` to re-tessellate with;
    /// that lives in `AppModel`.
    var onDistanceChanged: ((Float) -> Void)?
    /// A project thumbnail (Projects list): the next frame drawn is copied
    /// out and handed over as an image, on the main thread, once.
    var captureRequest: (@MainActor @Sendable (CGImage?) -> Void)?
    private var lastNotifiedDistance: Float?

    init(device: MTLDevice) {
        self.device = device
        guard let queue = device.makeCommandQueue() else {
            fatalError("Renderer: could not create command queue")
        }
        commandQueue = queue

        guard let library = device.makeDefaultLibrary() else {
            fatalError("Renderer: could not load default Metal library")
        }

        let faceVertexDescriptor = MTLVertexDescriptor()
        faceVertexDescriptor.attributes[0].format = .float3
        faceVertexDescriptor.attributes[0].offset = 0
        faceVertexDescriptor.attributes[0].bufferIndex = 0
        faceVertexDescriptor.attributes[1].format = .uint
        faceVertexDescriptor.attributes[1].offset = MemoryLayout<FaceVertex>.offset(of: \FaceVertex.faceId)!
        faceVertexDescriptor.attributes[1].bufferIndex = 0
        faceVertexDescriptor.attributes[2].format = .float3
        faceVertexDescriptor.attributes[2].offset = MemoryLayout<FaceVertex>.offset(of: \FaceVertex.normal)!
        faceVertexDescriptor.attributes[2].bufferIndex = 0
        faceVertexDescriptor.layouts[0].stride = MemoryLayout<FaceVertex>.stride

        let facePipelineDescriptor = MTLRenderPipelineDescriptor()
        facePipelineDescriptor.vertexFunction = library.makeFunction(name: "vertex_main")
        facePipelineDescriptor.fragmentFunction = library.makeFunction(name: "fragment_main")
        facePipelineDescriptor.vertexDescriptor = faceVertexDescriptor
        facePipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        facePipelineDescriptor.colorAttachments[1].pixelFormat = .r32Uint
        facePipelineDescriptor.depthAttachmentPixelFormat = .depth32Float

        let edgeVertexDescriptor = MTLVertexDescriptor()
        edgeVertexDescriptor.attributes[0].format = .float3
        edgeVertexDescriptor.attributes[0].offset = 0
        edgeVertexDescriptor.attributes[0].bufferIndex = 0
        edgeVertexDescriptor.attributes[1].format = .float3
        edgeVertexDescriptor.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        edgeVertexDescriptor.attributes[1].bufferIndex = 0
        edgeVertexDescriptor.attributes[2].format = .float
        edgeVertexDescriptor.attributes[2].offset = MemoryLayout<SIMD3<Float>>.stride * 2
        edgeVertexDescriptor.attributes[2].bufferIndex = 0
        edgeVertexDescriptor.attributes[3].format = .uint
        edgeVertexDescriptor.attributes[3].offset = MemoryLayout<SIMD3<Float>>.stride * 2 + MemoryLayout<Float>.stride
        edgeVertexDescriptor.attributes[3].bufferIndex = 0
        edgeVertexDescriptor.layouts[0].stride = MemoryLayout<EdgeVertex>.stride

        let edgePipelineDescriptor = MTLRenderPipelineDescriptor()
        edgePipelineDescriptor.vertexFunction = library.makeFunction(name: "vertex_edge")
        edgePipelineDescriptor.fragmentFunction = library.makeFunction(name: "fragment_edge")
        edgePipelineDescriptor.vertexDescriptor = edgeVertexDescriptor
        edgePipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        edgePipelineDescriptor.colorAttachments[1].pixelFormat = .r32Uint
        edgePipelineDescriptor.depthAttachmentPixelFormat = .depth32Float

        do {
            facePipelineState = try device.makeRenderPipelineState(descriptor: facePipelineDescriptor)
            edgePipelineState = try device.makeRenderPipelineState(descriptor: edgePipelineDescriptor)
            edgePipelineDescriptor.colorAttachments[1].writeMask = []
            overlayPipelineState = try device.makeRenderPipelineState(descriptor: edgePipelineDescriptor)
        } catch {
            fatalError("Renderer: failed to build pipeline state: \(error)")
        }

        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depthDescriptor) else {
            fatalError("Renderer: could not create depth stencil state")
        }
        self.depthState = depthState

        // ROADMAP.md Phase 6a: the selected-region highlight traces the exact
        // same geometry as the sketch strokes it's highlighting, so under the
        // `.less` state above it loses the depth test to the already-drawn
        // blue stroke at every pixel and is invisible. `.lessEqual`, plus
        // being drawn last, lets equal-depth pixels win.
        depthDescriptor.depthCompareFunction = .lessEqual
        guard let coincidentDepthState = device.makeDepthStencilState(descriptor: depthDescriptor) else {
            fatalError("Renderer: could not create coincident-overlay depth stencil state")
        }
        self.coincidentDepthState = coincidentDepthState

        // Gizmo rings and snap guides read over the model, as a manipulator does.
        depthDescriptor.depthCompareFunction = .always
        depthDescriptor.isDepthWriteEnabled = false
        alwaysDepthState = device.makeDepthStencilState(descriptor: depthDescriptor)

        // The grid is hidden by the model but never hides anything itself.
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = false
        gridDepthState = device.makeDepthStencilState(descriptor: depthDescriptor)

        let gridDescriptor = MTLRenderPipelineDescriptor()
        gridDescriptor.vertexFunction = library.makeFunction(name: "vertex_grid")
        gridDescriptor.fragmentFunction = library.makeFunction(name: "fragment_grid")
        gridDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        gridDescriptor.colorAttachments[0].isBlendingEnabled = true
        gridDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        gridDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        gridDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        gridDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        gridDescriptor.colorAttachments[1].pixelFormat = .r32Uint
        gridDescriptor.colorAttachments[1].writeMask = []
        gridDescriptor.depthAttachmentPixelFormat = .depth32Float
        do {
            gridPipelineState = try device.makeRenderPipelineState(descriptor: gridDescriptor)
        } catch {
            fatalError("Renderer: failed to build the grid pipeline: \(error)")
        }

        super.init()
    }

    /// The model's faces and edges, rebuilt only when `revision` moves on.
    func update(mesh: Mesh, edges: EdgePolylines, revision: Int) {
        guard revision != lastGeometryRevision else { return }
        lastGeometryRevision = revision
        update(mesh: mesh)
        update(edges: edges)
    }

    private func update(mesh: Mesh) {
        guard !mesh.vertices.isEmpty, !mesh.indices.isEmpty else {
            vertexBuffer = nil
            indexBuffer = nil
            indexCount = 0
            return
        }
        var verts = [FaceVertex]()
        verts.reserveCapacity(mesh.vertexCount)
        let hasNormals = mesh.normals.count == mesh.vertices.count
        for i in 0..<mesh.vertexCount {
            let position = SIMD3<Float>(mesh.vertices[i * 3], mesh.vertices[i * 3 + 1], mesh.vertices[i * 3 + 2])
            let normal = hasNormals ? SIMD3<Float>(mesh.normals[i * 3], mesh.normals[i * 3 + 1], mesh.normals[i * 3 + 2]) : .zero
            verts.append(FaceVertex(position: position, normal: normal, faceId: mesh.faceIds[i]))
        }
        vertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<FaceVertex>.stride, options: .storageModeShared)
        indexBuffer = device.makeBuffer(
            bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        indexCount = mesh.indices.count
    }

    /// The section's cut faces and outlines; re-uploaded only when they change.
    func update(sectionCaps: SectionCaps?) {
        guard sectionCaps?.generation != lastCapGeneration else { return }
        lastCapGeneration = sectionCaps?.generation
        guard let caps = sectionCaps, !caps.mesh.indices.isEmpty else {
            capVertexBuffer = nil; capIndexBuffer = nil; capIndexCount = 0
            capEdgeVertexBuffer = nil; capEdgeIndexBuffer = nil; capEdgeIndexCount = 0
            return
        }
        let verts = (0..<caps.mesh.vertexCount).map {
            FaceVertex(position: SIMD3<Float>(caps.mesh.vertices[$0 * 3], caps.mesh.vertices[$0 * 3 + 1], caps.mesh.vertices[$0 * 3 + 2]),
                       faceId: 0)
        }
        capVertexBuffer = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<FaceVertex>.stride, options: .storageModeShared)
        capIndexBuffer = device.makeBuffer(bytes: caps.mesh.indices, length: caps.mesh.indices.count * MemoryLayout<UInt32>.stride,
                                           options: .storageModeShared)
        capIndexCount = caps.mesh.indices.count
        let (edgeVerts, edgeIndices) = Self.wideLines(caps.outlines.polylines.map { polyline in
            (0..<polyline.pointCount).map {
                SIMD3<Float>(polyline.points[$0 * 3], polyline.points[$0 * 3 + 1], polyline.points[$0 * 3 + 2])
            }
        })
        guard !edgeVerts.isEmpty else {
            capEdgeVertexBuffer = nil; capEdgeIndexBuffer = nil; capEdgeIndexCount = 0
            return
        }
        capEdgeVertexBuffer = device.makeBuffer(bytes: edgeVerts, length: edgeVerts.count * MemoryLayout<EdgeVertex>.stride,
                                                options: .storageModeShared)
        capEdgeIndexBuffer = device.makeBuffer(bytes: edgeIndices, length: edgeIndices.count * MemoryLayout<UInt32>.stride,
                                               options: .storageModeShared)
        capEdgeIndexCount = edgeIndices.count
    }

    /// Polylines as wide-line quads (the same expansion every line kind uses).
    private static func wideLines(_ polylines: [[SIMD3<Float>]], id: UInt32 = 0) -> ([EdgeVertex], [UInt32]) {
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for points in polylines where points.count >= 2 {
            for i in 0..<(points.count - 1) {
                let p0 = points[i], p1 = points[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: id))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: id))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: id))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: id))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        return (verts, indices)
    }

    private func update(edges: EdgePolylines) {
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for polyline in edges.polylines {
            let pointCount = polyline.pointCount
            guard pointCount >= 2 else { continue }
            let points: [SIMD3<Float>] = (0..<pointCount).map {
                SIMD3<Float>(polyline.points[$0 * 3], polyline.points[$0 * 3 + 1], polyline.points[$0 * 3 + 2])
            }
            let edgeId = UInt32(polyline.edgeIndex)
            for i in 0..<(pointCount - 1) {
                let p0 = points[i]
                let p1 = points[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: edgeId))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: edgeId))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: edgeId))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: edgeId))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            edgeVertexBuffer = nil
            edgeIndexBuffer = nil
            edgeIndexCount = 0
            return
        }
        edgeVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        edgeIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        edgeIndexCount = indices.count
    }

    /// `polylines`: each inner array is one open or closed 3D polyline
    /// (already in world space -- callers convert from a sketch's local 2D
    /// via `Datum.worldPoint(from:)` first). Same wide-line quad-expansion
    /// as `update(edges:)`, just not sourced from `EdgePolylines`.
    func update(sketchPolylines: [[SIMD3<Float>]]) {
        guard sketchPolylines != lastSketchPolylines else { return }
        lastSketchPolylines = sketchPolylines
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for (polylineIndex, points) in sketchPolylines.enumerated() where points.count >= 2 {
            let edgeId = UInt32(polylineIndex)
            for i in 0..<(points.count - 1) {
                let p0 = points[i]
                let p1 = points[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: edgeId))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: edgeId))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: edgeId))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: edgeId))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            sketchVertexBuffer = nil
            sketchIndexBuffer = nil
            sketchIndexCount = 0
            return
        }
        sketchVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        sketchIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        sketchIndexCount = indices.count
    }

    /// The open sketch's text outlines (closed polylines, world space).
    func update(sketchText: [[SIMD3<Float>]]) { sketchTextLines.update(sketchText, device: device) }

    /// The shape being dragged out, its snap cross and the like.
    func update(sketchPreview: [[SIMD3<Float>]]) { sketchPreviewLines.update(sketchPreview, device: device) }

    /// Real dimension annotations (ROADMAP.md Phase 5c) -- see
    /// `AppModel.dimensionLines(sketch:solved:datum:)` for how these
    /// world-space polylines (extension lines, offset dimension lines,
    /// arrowhead chevrons) are generated. Same wide-line quad-expansion as
    /// `update(sketchPolylines:)`; `edgeId` here is meaningless (these
    /// aren't per-entity or pickable) and unused by `fragment_edge`'s
    /// `lineKind == 3` branch.
    func update(sketchDimensionLines: [[SIMD3<Float>]]) {
        guard sketchDimensionLines != lastSketchDimensionLines else { return }
        lastSketchDimensionLines = sketchDimensionLines
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for points in sketchDimensionLines where points.count >= 2 {
            for i in 0..<(points.count - 1) {
                let p0 = points[i]
                let p1 = points[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: 0))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            dimensionVertexBuffer = nil
            dimensionIndexBuffer = nil
            dimensionIndexCount = 0
            return
        }
        dimensionVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        dimensionIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        dimensionIndexCount = indices.count
    }

    func update(measurementLines: [AppModel.MeasureLine]) {
        // Called from every SwiftUI update; skip the GPU upload when unchanged.
        let signature = measurementLines.map { line in line.points.flatMap { [$0.x, $0.y, $0.z] } + [Float(line.tag)] }
        guard signature != lastMeasureSignature else { return }
        lastMeasureSignature = signature

        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for line in measurementLines where line.points.count >= 2 {
            for i in 0..<(line.points.count - 1) {
                let p0 = line.points[i], p1 = line.points[i + 1]
                let base = UInt32(verts.count)
                let id = line.tag
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: id))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: id))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: id))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: id))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            measureVertexBuffer = nil
            measureIndexBuffer = nil
            measureIndexCount = 0
            return
        }
        measureVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        measureIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        measureIndexCount = indices.count
    }

    /// The snap-candidate highlight ring while dragging an existing sketch
    /// point (ROADMAP.md Phase 5e) -- `AppModel.sketchSnapHighlight` is
    /// already a single world-space circle polyline (or empty), so this is
    /// the exact same wide-line quad-expansion as `update(sketchDimensionLines:)`.
    func update(sketchSnapHighlight: [SIMD3<Float>]) {
        guard sketchSnapHighlight != lastSketchSnapHighlight else { return }
        lastSketchSnapHighlight = sketchSnapHighlight
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        if sketchSnapHighlight.count >= 2 {
            for i in 0..<(sketchSnapHighlight.count - 1) {
                let p0 = sketchSnapHighlight[i]
                let p1 = sketchSnapHighlight[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: 0))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            snapHighlightVertexBuffer = nil
            snapHighlightIndexBuffer = nil
            snapHighlightIndexCount = 0
            return
        }
        snapHighlightVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        snapHighlightIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        snapHighlightIndexCount = indices.count
    }

    /// Everything selected in the sketch (ROADMAP.md Phase 6a's one region,
    /// a list since U1): world-space polylines drawn with the same wide-line
    /// quad-expansion as `update(sketchSnapHighlight:)`, in their own colour.
    func update(sketchHover: [[SIMD3<Float>]]) {
        guard sketchHover != lastSketchHover else { return }
        lastSketchHover = sketchHover
        let (verts, indices) = Self.ribbon(sketchHover)
        guard !verts.isEmpty else {
            sketchHoverVertexBuffer = nil
            sketchHoverIndexBuffer = nil
            sketchHoverIndexCount = 0
            return
        }
        sketchHoverVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        sketchHoverIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        sketchHoverIndexCount = indices.count
    }

    /// Polylines as screen-width line quads.
    private static func ribbon(_ polylines: [[SIMD3<Float>]]) -> ([EdgeVertex], [UInt32]) {
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for polyline in polylines where polyline.count >= 2 {
            for i in 0..<(polyline.count - 1) {
                let p0 = polyline[i]
                let p1 = polyline[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: 0))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        return (verts, indices)
    }

    func update(sketchSelection: [[SIMD3<Float>]]) {
        guard sketchSelection != lastSketchSelection else { return }
        lastSketchSelection = sketchSelection
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for polyline in sketchSelection where polyline.count >= 2 {
            for i in 0..<(polyline.count - 1) {
                let p0 = polyline[i]
                let p1 = polyline[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: 0))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: 0))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            selectedRegionVertexBuffer = nil
            selectedRegionIndexBuffer = nil
            selectedRegionIndexCount = 0
            return
        }
        selectedRegionVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        selectedRegionIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        selectedRegionIndexCount = indices.count
    }

    func update(constructionPlanes: [(outline: [SIMD3<Float>], selected: Bool)]) {
        let signature: [Float] = constructionPlanes.flatMap { plane -> [Float] in
            plane.outline.flatMap { [$0.x, $0.y, $0.z] } + [plane.selected ? 1 : 0]
        }
        guard signature != lastPlaneSignature else { return }
        lastPlaneSignature = signature
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for plane in constructionPlanes where plane.outline.count >= 2 {
            let tag: UInt32 = plane.selected ? 1 : 0
            for i in 0..<(plane.outline.count - 1) {
                let p0 = plane.outline[i], p1 = plane.outline[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: tag))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: tag))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: tag))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: tag))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            planeVertexBuffer = nil
            planeIndexBuffer = nil
            planeIndexCount = 0
            return
        }
        planeVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        planeIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        planeIndexCount = indices.count
    }

    func update(gizmoLines: [AppModel.GizmoLine]) {
        let signature = gizmoLines.flatMap { line in line.points.flatMap { [$0.x, $0.y, $0.z] } + [Float(line.tag), -.greatestFiniteMagnitude] }
        guard signature != lastGizmoSignature else { return }
        lastGizmoSignature = signature
        var verts = [EdgeVertex]()
        var indices = [UInt32]()
        for line in gizmoLines where line.points.count >= 2 {
            for i in 0..<(line.points.count - 1) {
                let p0 = line.points[i], p1 = line.points[i + 1]
                let base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: line.tag))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: line.tag))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: line.tag))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: line.tag))
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            gizmoVertexBuffer = nil
            gizmoIndexBuffer = nil
            gizmoIndexCount = 0
            return
        }
        gizmoVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        gizmoIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        gizmoIndexCount = indices.count
    }

    // MARK: - Grid (ROADMAP.md U13)

    /// Matches Shaders.metal's `GridParams`: every field a float4, so Swift
    /// and Metal lay it out the same.
    struct GridParams {
        var origin: SIMD4<Float>
        var u: SIMD4<Float>
        var v: SIMD4<Float>
        /// The colour of the line along `u` (where v = 0) and along `v`;
        /// alpha 0 draws no axis line there.
        var uColor: SIMD4<Float>
        var vColor: SIMD4<Float>
        /// minor step, major step, quad half-size, fade radius (mm).
        var steps: SIMD4<Float>
        /// strength, head-on only (1/0), quad centre in (u, v).
        var misc: SIMD4<Float>
    }

    /// The grid's spacing for this camera: minor lines the same round step
    /// drags snap to (`GlyphSnap.step`, at least ~18 pt apart where the
    /// camera looks), majors ten times that.
    static func gridSteps(camera: Camera, viewHeightPoints: CGFloat) -> (minor: Double, major: Double) {
        let pointsPerMM = Double(viewHeightPoints) / Double(2 * camera.distance * tan(Camera.fovY / 2))
        let unit = LengthUnit.current
        let minor = GlyphSnap.step(pointsPerMM: pointsPerMM, unit: unit)
        return (minor, unit.majorStep(forMinor: minor))
    }

    /// An axis colour for a direction: red, green or blue when it lies along
    /// world X, Y or Z, so a sketch's axes match the world's (U13: a Front
    /// sketch's "Y" was green while the same line is world Z, blue); grey
    /// for one that doesn't.
    private static func axisColor(_ d: SIMD3<Float>) -> SIMD4<Float> {
        let colors: [SIMD3<Float>] = [SIMD3(0.85, 0.3, 0.3), SIMD3(0.3, 0.75, 0.4), SIMD3(0.35, 0.5, 0.95)]
        for axis in 0..<3 where abs(d[axis]) > 0.9999 { return SIMD4(colors[axis], 1) }
        return SIMD4(0.6, 0.62, 0.68, 1)
    }

    private func drawGrid(_ encoder: MTLRenderCommandEncoder, uniforms: inout Uniforms, viewHeightPoints: CGFloat) {
        let steps = Self.gridSteps(camera: camera, viewHeightPoints: viewHeightPoints)
        if steps.minor != lastGridStep {
            lastGridStep = steps.minor
            let step = steps.minor
            DispatchQueue.main.async { [weak self] in self?.onGridStepChanged?(step) }
        }
        // Big enough to reach the horizon from a normal orbit, fading out
        // well before its edge.
        let reach = max(camera.distance * 4, Float(steps.major) * 2)
        let target = camera.target

        func params(origin: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>, uColor: SIMD4<Float>, vColor: SIMD4<Float>,
                    headOnOnly: Bool) -> GridParams {
            let local = SIMD2<Float>(simd_dot(target - origin, u), simd_dot(target - origin, v))
            return GridParams(origin: SIMD4(origin, 1), u: SIMD4(u, 0), v: SIMD4(v, 0), uColor: uColor, vColor: vColor,
                              steps: SIMD4(Float(steps.minor), Float(steps.major), reach, reach * 0.8),
                              misc: SIMD4(1, headOnOnly ? 1 : 0, local.x, local.y))
        }

        var grids: [GridParams] = []
        if let datum = sketchDatum {
            func f(_ v: Vector3) -> SIMD3<Float> { SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) }
            let o = datum.origin, x = f(datum.xAxis), y = f(datum.yAxis)
            grids.append(params(origin: SIMD3<Float>(Float(o.x), Float(o.y), Float(o.z)), u: x, v: y,
                                uColor: Self.axisColor(x), vColor: Self.axisColor(y), headOnOnly: false))
        } else {
            let red = Self.axisColor(SIMD3(1, 0, 0)), green = Self.axisColor(SIMD3(0, 1, 0)), blue = Self.axisColor(SIMD3(0, 0, 1))
            grids.append(params(origin: .zero, u: SIMD3(1, 0, 0), v: SIMD3(0, 1, 0), uColor: red, vColor: green, headOnOnly: false))
            grids.append(params(origin: .zero, u: SIMD3(1, 0, 0), v: SIMD3(0, 0, 1), uColor: red, vColor: blue, headOnOnly: true))
            grids.append(params(origin: .zero, u: SIMD3(0, 1, 0), v: SIMD3(0, 0, 1), uColor: green, vColor: blue, headOnOnly: true))
        }

        encoder.setRenderPipelineState(gridPipelineState)
        encoder.setDepthStencilState(gridDepthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        for var grid in grids {
            encoder.setVertexBytes(&grid, length: MemoryLayout<GridParams>.stride, index: 3)
            encoder.setFragmentBytes(&grid, length: MemoryLayout<GridParams>.stride, index: 3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        encoder.setDepthStencilState(depthState)

        // The world Z axis, standing up from the ground grid's origin.
        guard sketchDatum == nil else { return }
        let length = reach * 0.25
        if zAxisVertexBuffer == nil || abs(length - zAxisLength) / max(zAxisLength, 1) > 0.25 {
            zAxisLength = length
            let (verts, indices) = Self.wideLines([[SIMD3(0, 0, 0), SIMD3(0, 0, length)]], id: 3)
            zAxisVertexBuffer = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
            zAxisIndexBuffer = device.makeBuffer(bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
            zAxisIndexCount = indices.count
        }
        if let zAxisVertexBuffer, let zAxisIndexBuffer {
            uniforms.lineKind = 6
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setVertexBuffer(zAxisVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: zAxisIndexCount, indexType: .uint32,
                                          indexBuffer: zAxisIndexBuffer, indexBufferOffset: 0)
        }
    }

    /// Current projection matrix, for the App layer's raw-touch-to-sketch-
    /// plane unprojection (`unprojectRay`) and glyph screen projection
    /// (`project`) -- both need the same matrices `draw(in:)` builds each
    /// frame, recomputed here from the same inputs (aspect from `viewSize`)
    /// rather than cached from the last frame, so they're correct even
    /// before the first `draw(in:)` call.
    private func projectionMatrix(viewSize: CGSize) -> float4x4 {
        camera.projection(aspect: Float(viewSize.width / max(viewSize.height, 1)))
    }

    // MARK: Camera moves (ROADMAP.md Phase U2)

    private struct CameraAnimation {
        let from: Camera
        let to: Camera
        let start: CFTimeInterval
        let duration: CFTimeInterval
    }
    private var cameraAnimation: CameraAnimation?
    /// Whether a camera move is in flight (the app tests wait for it to land).
    var isAnimatingCamera: Bool { cameraAnimation != nil }
    /// Frames whose pick buffer has landed -- the app tests wait on this so a
    /// tap reads a buffer drawn after the change they made.
    private(set) var pickFramesCompleted = 0

    /// Moves the camera to `destination` over `duration` seconds, eased --
    /// view controls and "look at this face" shouldn't jump-cut.
    func animateCamera(to destination: Camera, duration: CFTimeInterval = 0.35) {
        cameraAnimation = CameraAnimation(from: camera, to: destination, start: CACurrentMediaTime(), duration: duration)
    }

    /// A gesture takes the camera back from any move in flight.
    func cancelCameraAnimation() { cameraAnimation = nil }

    private func stepCameraAnimation() {
        guard let a = cameraAnimation else { return }
        let t = min(1, (CACurrentMediaTime() - a.start) / a.duration)
        camera = a.from.interpolated(to: a.to, t: Float(ViewMath.smoothstep(t)))
        if t >= 1 {
            cameraAnimation = nil
            onCameraAnimationEnded?()
        }
    }

    /// An animated camera move (Home, a standard view, "look at") arrived --
    /// the open sketch's on-screen scale has changed with no gesture to say so.
    var onCameraAnimationEnded: (() -> Void)?

    /// World-space ray through a view-coordinate screen point (SS7.2's raw
    /// touch input needs this to place sketch strokes on a plane).
    func unprojectRay(at point: CGPoint, viewSize: CGSize) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        MathUtils.unprojectRay(
            screenPoint: SIMD2<Float>(Float(point.x), Float(point.y)),
            viewSize: SIMD2<Float>(Float(viewSize.width), Float(viewSize.height)),
            viewMatrix: camera.viewMatrix,
            projectionMatrix: projectionMatrix(viewSize: viewSize)
        )
    }

    /// Projects a world-space point to a view-coordinate screen point (SwiftUI
    /// `Canvas` overlay positioning for inference glyphs), or nil if it's
    /// behind the camera.
    func project(_ worldPoint: SIMD3<Float>, viewSize: CGSize) -> CGPoint? {
        let mvp = projectionMatrix(viewSize: viewSize) * camera.viewMatrix
        let clip = mvp * SIMD4<Float>(worldPoint, 1)
        guard clip.w > 1e-5 else { return nil }
        let ndc = SIMD2<Float>(clip.x, clip.y) / clip.w
        let x = (ndc.x * 0.5 + 0.5) * Float(viewSize.width)
        let y = (1 - (ndc.y * 0.5 + 0.5)) * Float(viewSize.height)
        return CGPoint(x: Double(x), y: Double(y))
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        // A new size: new buffers (frames still drawing finish into the old
        // ones, which nothing reads any more).
        idTextureSize = size
        idTexturePool = []
        idTexturesInFlight = []
        idTexture = nil
        view.setNeedsDisplay()
    }

    /// Decodes the ID-buffer texel at `point` (view-coordinate space, same
    /// as a `UIGestureRecognizer`'s `location(in:)`) against `viewSize` (the
    /// view's `bounds.size`, i.e. points, not the drawable's pixel size).
    /// Returns nil if nothing's been rendered yet, the point is outside the
    /// view, or the texel is background (id 0).
    /// The edge nearest `point` within `radius` points in the pick buffer
    /// (ROADMAP.md Phase U10: an edges-only filter picks the edge beside a
    /// face that was hit -- an edge is two pixels wide, a finger isn't).
    func pickEdge(near point: CGPoint, radius: CGFloat, viewSize: CGSize) -> PickResult? {
        guard idTextureReady, let idTexture, viewSize.width > 0, viewSize.height > 0 else { return nil }
        let scale = CGFloat(idTexture.width) / viewSize.width
        let cx = Int(point.x * scale), cy = Int(point.y * CGFloat(idTexture.height) / viewSize.height)
        let r = Int(radius * scale)
        let x0 = max(0, cx - r), y0 = max(0, cy - r)
        let x1 = min(idTexture.width - 1, cx + r), y1 = min(idTexture.height - 1, cy + r)
        guard x1 >= x0, y1 >= y0 else { return nil }
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        var values = [UInt32](repeating: 0, count: w * h)
        values.withUnsafeMutableBytes { buffer in
            idTexture.getBytes(buffer.baseAddress!, bytesPerRow: 4 * w,
                               from: MTLRegionMake2D(x0, y0, w, h), mipmapLevel: 0)
        }
        var best: (value: UInt32, distance: Int)?
        for y in 0..<h {
            for x in 0..<w {
                let v = values[y * w + x]
                guard v & Self.edgeIdFlag != 0 else { continue }
                let d = (x0 + x - cx) * (x0 + x - cx) + (y0 + y - cy) * (y0 + y - cy)
                if d <= r * r, best == nil || d < best!.distance { best = (v, d) }
            }
        }
        return best.flatMap { PickResult(encodedId: $0.value) }
    }

    func pick(at point: CGPoint, viewSize: CGSize) -> PickResult? {
        guard idTextureReady, let idTexture, viewSize.width > 0, viewSize.height > 0 else { return nil }
        let scaleX = Float(idTexture.width) / Float(viewSize.width)
        let scaleY = Float(idTexture.height) / Float(viewSize.height)
        let px = Int(Float(point.x) * scaleX)
        let py = Int(Float(point.y) * scaleY)
        guard px >= 0, py >= 0, px < idTexture.width, py < idTexture.height else { return nil }

        var value: UInt32 = 0
        withUnsafeMutableBytes(of: &value) { buffer in
            idTexture.getBytes(
                buffer.baseAddress!, bytesPerRow: 4,
                from: MTLRegionMake2D(px, py, 1, 1), mipmapLevel: 0)
        }
        return PickResult(encodedId: value)
    }

    /// Copies `texture` (the drawable, so the view isn't `framebufferOnly`)
    /// into a CPU-readable one and reads it back when the GPU's done.
    /// Not main-actor isolated: the completion handler runs on a Metal
    /// thread, and a closure formed in a `@MainActor` method traps there.
    private nonisolated static func encodeCapture(of texture: MTLTexture, in commandBuffer: MTLCommandBuffer,
                                                  then deliver: @escaping @MainActor @Sendable (CGImage?) -> Void) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: texture.pixelFormat, width: texture.width, height: texture.height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead]
        guard let copy = commandBuffer.device.makeTexture(descriptor: descriptor),
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            Task { @MainActor in deliver(nil) }
            return
        }
        blit.copy(from: texture, to: copy)
        blit.endEncoding()
        commandBuffer.addCompletedHandler { _ in
            let width = copy.width, height = copy.height, bytesPerRow = width * 4
            var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
            copy.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            // BGRA, opaque.
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            let image = CGDataProvider(data: Data(bytes) as CFData).flatMap {
                CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info, provider: $0,
                        decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            }
            Task { @MainActor in deliver(image) }
        }
    }

    func draw(in view: MTKView) {
        // The view draws on demand (HANDOFF 6.2.5): a frame that can't be
        // drawn now -- every pick buffer still on the GPU -- has to ask again,
        // or the change it was for never shows.
        guard
            let drawable = view.currentDrawable,
            let descriptor = view.currentRenderPassDescriptor,
            let idTarget = freeIDTexture(),
            let commandBuffer = commandQueue.makeCommandBuffer()
        else {
            DispatchQueue.main.async { [weak view] in view?.setNeedsDisplay() }
            return
        }
        defer {
            // A camera move in flight is the one thing that changes by itself.
            if cameraAnimation != nil { DispatchQueue.main.async { [weak view] in view?.setNeedsDisplay() } }
        }

        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1.0)
        descriptor.colorAttachments[1].texture = idTarget
        descriptor.colorAttachments[1].loadAction = .clear
        descriptor.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        descriptor.colorAttachments[1].storeAction = .store

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        stepCameraAnimation()

        let projection = projectionMatrix(viewSize: view.bounds.size)
        let mvp = projection * camera.viewMatrix
        let screenScale = Float(view.drawableSize.width / max(view.bounds.width, 1))
        var uniforms = Uniforms(
            modelViewProjection: mvp,
            eye: SIMD4<Float>(camera.eye, 0),
            viewportSize: SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height)),
            lineWidthPx: 2.0 * screenScale,
            highlightId: highlight?.encodedId ?? 0,
            lineKind: 0,
            clipPlane: sectionPlane ?? .zero
        )

        encoder.setDepthStencilState(depthState)
        // Read by every fragment shader that colours B-Rep faces and edges;
        // bound once, since bindings outlive draws within an encoder.
        var selection = selectionWords
        encoder.setFragmentBytes(&selection, length: selection.count * MemoryLayout<UInt32>.stride, index: 2)

        // Section only (U12): the cut faces stand alone.
        let showBodies = !(sectionPlane != nil && sectionOnly)
        if showBodies, let vertexBuffer, let indexBuffer, indexCount > 0 {
            encoder.setRenderPipelineState(facePipelineState)
            // Back faces stay culled under a section too since U12: the cut
            // is closed by real cap faces, and a hollow part shows its own
            // inner walls through the cut.
            encoder.setCullMode(.back)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: indexCount, indexType: .uint32,
                indexBuffer: indexBuffer, indexBufferOffset: 0)
        }

        if sectionPlane != nil, let capVertexBuffer, let capIndexBuffer, capIndexCount > 0 {
            uniforms.lineKind = 10
            encoder.setRenderPipelineState(facePipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(capVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: capIndexCount, indexType: .uint32,
                                          indexBuffer: capIndexBuffer, indexBufferOffset: 0)
            uniforms.lineKind = 0
        }

        if sectionPlane != nil, let capEdgeVertexBuffer, let capEdgeIndexBuffer, capEdgeIndexCount > 0 {
            uniforms.lineKind = 11
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(capEdgeVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: capEdgeIndexCount, indexType: .uint32,
                                          indexBuffer: capEdgeIndexBuffer, indexBufferOffset: 0)
            uniforms.lineKind = 0
        }

        if showBodies, let edgeVertexBuffer, let edgeIndexBuffer, edgeIndexCount > 0 {
            encoder.setRenderPipelineState(edgePipelineState)
            encoder.setCullMode(.none) // billboard quads -- winding isn't meaningful here
            encoder.setVertexBuffer(edgeVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: edgeIndexCount, indexType: .uint32,
                indexBuffer: edgeIndexBuffer, indexBufferOffset: 0)
        }

        drawGrid(encoder, uniforms: &uniforms, viewHeightPoints: view.bounds.height)

        if let sketchVertexBuffer, let sketchIndexBuffer, sketchIndexCount > 0 {
            uniforms.lineKind = 1
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(sketchVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: sketchIndexCount, indexType: .uint32,
                indexBuffer: sketchIndexBuffer, indexBufferOffset: 0)
        }

        for layer in [sketchTextLines, sketchPreviewLines] {
            guard let vertices = layer.vertices, let indexBuffer = layer.indices, layer.count > 0 else { continue }
            uniforms.lineKind = 1
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(vertices, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: layer.count, indexType: .uint32,
                                          indexBuffer: indexBuffer, indexBufferOffset: 0)
        }

        if let dimensionVertexBuffer, let dimensionIndexBuffer, dimensionIndexCount > 0 {
            uniforms.lineKind = 3
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(dimensionVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: dimensionIndexCount, indexType: .uint32,
                indexBuffer: dimensionIndexBuffer, indexBufferOffset: 0)
        }

        if let measureVertexBuffer, let measureIndexBuffer, measureIndexCount > 0 {
            uniforms.lineKind = 7
            uniforms.lineWidthPx = 3.0 * screenScale
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(measureVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: measureIndexCount, indexType: .uint32,
                indexBuffer: measureIndexBuffer, indexBufferOffset: 0)
            uniforms.lineWidthPx = 2.0 * screenScale
        }

        if let planeVertexBuffer, let planeIndexBuffer, planeIndexCount > 0 {
            uniforms.lineKind = 8
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(planeVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: planeIndexCount, indexType: .uint32,
                indexBuffer: planeIndexBuffer, indexBufferOffset: 0)
        }

        if let snapHighlightVertexBuffer, let snapHighlightIndexBuffer, snapHighlightIndexCount > 0 {
            uniforms.lineKind = 4
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(snapHighlightVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: snapHighlightIndexCount, indexType: .uint32,
                indexBuffer: snapHighlightIndexBuffer, indexBufferOffset: 0)
        }

        if let selectedRegionVertexBuffer, let selectedRegionIndexBuffer, selectedRegionIndexCount > 0 {
            uniforms.lineKind = 5
            // Wider than a plain stroke as well as depth-equal, so the
            // highlight reads as a band around the region's boundary rather
            // than a recolor of a line that's already there.
            uniforms.lineWidthPx = 5.0 * screenScale
            encoder.setDepthStencilState(coincidentDepthState)
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(selectedRegionVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: selectedRegionIndexCount, indexType: .uint32,
                indexBuffer: selectedRegionIndexBuffer, indexBufferOffset: 0)
        }

        if let sketchHoverVertexBuffer, let sketchHoverIndexBuffer, sketchHoverIndexCount > 0 {
            uniforms.lineKind = 12
            uniforms.lineWidthPx = 3.5 * screenScale
            encoder.setDepthStencilState(coincidentDepthState)
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(sketchHoverVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: sketchHoverIndexCount, indexType: .uint32,
                indexBuffer: sketchHoverIndexBuffer, indexBufferOffset: 0)
        }

        if let gizmoVertexBuffer, let gizmoIndexBuffer, gizmoIndexCount > 0 {
            uniforms.lineKind = 9
            uniforms.lineWidthPx = 2.5 * screenScale
            encoder.setDepthStencilState(alwaysDepthState)
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(gizmoVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: gizmoIndexCount, indexType: .uint32,
                indexBuffer: gizmoIndexBuffer, indexBufferOffset: 0)
        }

        encoder.endEncoding()

        let target = ObjectIdentifier(idTarget)
        idTexturesInFlight.insert(target)
        commandBuffer.addCompletedHandler { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.idTexturesInFlight.remove(target)
                // Only a buffer from the current pool (not one from before a resize).
                if let done = self.idTexturePool.first(where: { ObjectIdentifier($0) == target }) {
                    self.idTexture = done
                    self.pickFramesCompleted &+= 1
                }
            }
        }

        if let request = captureRequest {
            captureRequest = nil
            Self.encodeCapture(of: drawable.texture, in: commandBuffer, then: request)
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()

        let distance = camera.distance
        if lastNotifiedDistance == nil || abs(distance - lastNotifiedDistance!) / distance > 0.15 {
            lastNotifiedDistance = distance
            onDistanceChanged?(distance)
        }

        // ROADMAP.md Phase 5b: re-project every sketch dimension label's
        // world position to screen space each frame, same "renderer reports
        // every frame, App layer's closure decides what to do with it"
        // shape as `onDistanceChanged` above -- this is what keeps the
        // SwiftUI label overlay tracking the camera during orbit/pan/zoom
        // with no separate update loop.
        if !sketchDimensionLabels.isEmpty || onLabelsProjected != nil {
            let viewSize = view.bounds.size
            let projected = sketchDimensionLabels.compactMap { label -> ProjectedLabel? in
                project(label.worldPosition, viewSize: viewSize).map {
                    ProjectedLabel(id: label.id, text: label.text, screenPosition: $0, emphasized: label.emphasized)
                }
            }
            // Only when they moved (U13), like the glyphs below: this was
            // published every frame, re-rendering every label 60 times a
            // second with the camera sitting still.
            if projected != lastProjectedLabels {
                lastProjectedLabels = projected
                onLabelsProjected?(projected)
            }
        }

        // Same per-frame projection for the drag glyphs, published only
        // when they actually moved (a camera that's sitting still shouldn't
        // re-render SwiftUI sixty times a second).
        if let onHandlesProjected {
            let viewSize = view.bounds.size
            let projected: [ProjectedHandle] = dragHandles.compactMap { handle in
                guard let a = project(handle.anchor, viewSize: viewSize),
                      let b = project(handle.anchor + handle.axis * 10, viewSize: viewSize) else { return nil }
                let dx = b.x - a.x, dy = b.y - a.y
                let length = (dx * dx + dy * dy).squareRoot()
                var clearance: CGFloat = 0
                for p in handle.outline {
                    if let s = project(p, viewSize: viewSize) { clearance = max(clearance, hypot(s.x - a.x, s.y - a.y)) }
                }
                clearance = clearance.rounded()
                let position = CGPoint(x: a.x.rounded(), y: a.y.rounded())
                // Axis pointing at the camera: no meaningful screen direction,
                // so fall back to dragging vertically at a fixed rate.
                return length > 1
                    ? ProjectedHandle(kind: handle.kind, screenPosition: position,
                                      screenDirection: CGVector(dx: (dx / length * 100).rounded() / 100, dy: (dy / length * 100).rounded() / 100),
                                      pointsPerMM: length / 10, clearance: clearance, viewSize: viewSize)
                    : ProjectedHandle(kind: handle.kind, screenPosition: position, screenDirection: CGVector(dx: 0, dy: -1),
                                      pointsPerMM: 2, clearance: clearance, viewSize: viewSize)
            }
            if projected != lastProjectedHandles {
                lastProjectedHandles = projected
                onHandlesProjected(projected)
            }
        }
        if let onRingsProjected {
            let viewSize = view.bounds.size
            let toEye = camera.eye - camera.target
            let projected: [ProjectedRing] = rotateRings.compactMap { ring in
                let viewDir = camera.isOrthographic ? simd_normalize(toEye) : simd_normalize(camera.eye - ring.centre)
                var u = simd_cross(ring.direction, viewDir)
                if simd_length(u) < 1e-3 {
                    u = simd_cross(ring.direction, abs(ring.direction.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0))
                }
                // The knob goes where the ring is widest on screen -- on
                // whichever side is inside the view (a big ring close up runs
                // off it), preferring a different side per axis so the three
                // don't stack.
                let inside = CGRect(origin: .zero, size: viewSize).insetBy(dx: 40, dy: 40)
                let sides: [Float] = ring.axis == 1 ? [-1, 1] : [1, -1]
                let candidates = sides.compactMap { project(ring.centre + simd_normalize(u) * ring.radius * $0, viewSize: viewSize) }
                guard let c = project(ring.centre, viewSize: viewSize),
                      let k = candidates.first(where: { inside.contains($0) }) ?? candidates.first else { return nil }
                return ProjectedRing(axis: ring.axis, centre: CGPoint(x: c.x.rounded(), y: c.y.rounded()),
                                     knob: CGPoint(x: k.x.rounded(), y: k.y.rounded()),
                                     facing: simd_dot(ring.direction, viewDir) >= 0 ? 1 : -1)
            }
            if projected != lastProjectedRings {
                lastProjectedRings = projected
                onRingsProjected(projected)
            }
        }
        if let onGlyphsProjected {
            let viewSize = view.bounds.size
            let projected = sketchGlyphs.compactMap { g -> ProjectedGlyph? in
                project(g.worldPosition, viewSize: viewSize).map {
                    ProjectedGlyph(id: g.id, constraint: g.constraint, symbol: g.symbol, faint: g.faint,
                                   screenPosition: CGPoint(x: $0.x.rounded(), y: $0.y.rounded()), conflicting: g.conflicting)
                }
            }
            if projected != lastProjectedGlyphs {
                lastProjectedGlyphs = projected
                onGlyphsProjected(projected)
            }
        }
        if let onSelectionAnchorProjected {
            var projected = selectionAnchor.flatMap { project($0, viewSize: view.bounds.size) }
            // Rounded to whole points: sub-point jitter shouldn't re-render SwiftUI.
            projected = projected.map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
            if projected != lastProjectedAnchor || !anchorReported {
                lastProjectedAnchor = projected
                anchorReported = true
                onSelectionAnchorProjected(projected)
            }
        }
        if let onPivotProjected {
            let projected = pivotPoint.flatMap { project($0, viewSize: view.bounds.size) }
                .map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
            if projected != lastProjectedPivot || !pivotReported {
                lastProjectedPivot = projected
                pivotReported = true
                onPivotProjected(projected)
            }
        }
        if onMeasureLabelsProjected != nil {
            let viewSize = view.bounds.size
            let projected = measureLabels.compactMap { label -> ProjectedMeasureLabel? in
                guard let p = project(label.anchor, viewSize: viewSize) else { return nil }
                return ProjectedMeasureLabel(id: label.id, text: label.text, editable: label.editable, screenPosition: p)
            }
            if projected != lastProjectedMeasureLabels {
                lastProjectedMeasureLabels = projected
                onMeasureLabelsProjected?(projected)
            }
        }
        if onMoveHandlesProjected != nil {
            let viewSize = view.bounds.size
            let projected: [ProjectedMoveHandle] = moveHandles.compactMap { handle in
                guard let a = project(handle.anchor, viewSize: viewSize),
                      let b = project(handle.anchor + handle.direction * 10, viewSize: viewSize) else { return nil }
                let dx = b.x - a.x, dy = b.y - a.y
                let length = (dx * dx + dy * dy).squareRoot()
                return length > 1
                    ? ProjectedMoveHandle(axis: handle.axis, screenPosition: a, screenDirection: CGVector(dx: dx / length, dy: dy / length), pointsPerMM: length / 10)
                    : ProjectedMoveHandle(axis: handle.axis, screenPosition: a, screenDirection: CGVector(dx: 0, dy: -1), pointsPerMM: 2)
            }
            if projected != lastProjectedMoveHandles {
                lastProjectedMoveHandles = projected
                onMoveHandlesProjected?(projected)
            }
        }
    }
}

/// Polylines drawn as wide lines (quads), uploaded only when they change.
private struct WideLines {
    var vertices: MTLBuffer?
    var indices: MTLBuffer?
    var count = 0
    private var last: [[SIMD3<Float>]]?

    mutating func update(_ polylines: [[SIMD3<Float>]], device: MTLDevice) {
        guard polylines != last else { return }
        last = polylines
        var verts = [EdgeVertex]()
        var idx = [UInt32]()
        for (n, points) in polylines.enumerated() where points.count >= 2 {
            for i in 0..<(points.count - 1) {
                let p0 = points[i], p1 = points[i + 1], base = UInt32(verts.count)
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: -1, edgeId: UInt32(n)))
                verts.append(EdgeVertex(ownPosition: p0, otherPosition: p1, side: 1, edgeId: UInt32(n)))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: 1, edgeId: UInt32(n)))
                verts.append(EdgeVertex(ownPosition: p1, otherPosition: p0, side: -1, edgeId: UInt32(n)))
                idx.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
        guard !verts.isEmpty else {
            vertices = nil
            indices = nil
            count = 0
            return
        }
        vertices = device.makeBuffer(bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        indices = device.makeBuffer(bytes: idx, length: idx.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        count = idx.count
    }
}
