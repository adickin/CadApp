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

    private var datumVertexBuffer: MTLBuffer?
    private var datumIndexBuffer: MTLBuffer?
    private var datumIndexCount = 0

    /// The three world planes (XY, XZ, YZ) and X/Y/Z axes, drawn at all times
    /// (`Uniforms.lineKind == 6`) -- not just under an active sketch, so the
    /// orientation of the model is always visible. Built once, lazily; they
    /// never change.
    private var referenceVertexBuffer: MTLBuffer?
    private var referenceIndexBuffer: MTLBuffer?
    private var referenceIndexCount = 0

    private var idTexture: MTLTexture?
    /// Flipped to true in a completed frame's completion handler (marshaled
    /// onto the main queue, since gesture-driven `pick(at:)` calls and
    /// frame encoding both happen on the main thread -- see that method).
    /// A pick is therefore always reading a fully-GPU-written texture, at
    /// most one frame stale, which is imperceptible at 60fps.
    private var idTextureReady = false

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
    }
    var sketchGlyphs: [SketchGlyph] = []
    var onGlyphsProjected: (([ProjectedGlyph]) -> Void)?
    private var lastProjectedGlyphs: [ProjectedGlyph] = []

    struct ProjectedLabel: Identifiable {
        let id: SketchEntityID
        let text: String
        let screenPosition: CGPoint
    }

    /// Called (at most once per frame) when the camera distance has moved
    /// enough to warrant re-tessellating at a different deflection
    /// (cad-app-design.md SS6.2 "adaptive deflection"). The renderer only
    /// reports the new distance -- it has no `Shape` to re-tessellate with;
    /// that lives in `AppModel`.
    var onDistanceChanged: ((Float) -> Void)?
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
        faceVertexDescriptor.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        faceVertexDescriptor.attributes[1].bufferIndex = 0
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

        super.init()
    }

    func update(mesh: Mesh) {
        guard !mesh.vertices.isEmpty, !mesh.indices.isEmpty else {
            vertexBuffer = nil
            indexBuffer = nil
            indexCount = 0
            return
        }
        var verts = [FaceVertex]()
        verts.reserveCapacity(mesh.vertexCount)
        for i in 0..<mesh.vertexCount {
            let position = SIMD3<Float>(mesh.vertices[i * 3], mesh.vertices[i * 3 + 1], mesh.vertices[i * 3 + 2])
            verts.append(FaceVertex(position: position, faceId: mesh.faceIds[i]))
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

    func update(edges: EdgePolylines) {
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

    /// Real dimension annotations (ROADMAP.md Phase 5c) -- see
    /// `AppModel.dimensionLines(sketch:solved:datum:)` for how these
    /// world-space polylines (extension lines, offset dimension lines,
    /// arrowhead chevrons) are generated. Same wide-line quad-expansion as
    /// `update(sketchPolylines:)`; `edgeId` here is meaningless (these
    /// aren't per-entity or pickable) and unused by `fragment_edge`'s
    /// `lineKind == 3` branch.
    func update(sketchDimensionLines: [[SIMD3<Float>]]) {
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
    func update(sketchSelection: [[SIMD3<Float>]]) {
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

    /// The active sketch plane's grid + X (red) / Y (green) axes
    /// (ROADMAP.md Phase 5b: "no way to see what axis something is drawn
    /// on"), generated straight from the datum's own origin/xAxis/yAxis --
    /// no `CadKernel` support needed. Clearing the buffers when
    /// `sketchDatum` is nil means the grid is only ever drawn while a
    /// sketch is actually active.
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

    func update(sketchDatum: Datum?) {
        guard let datum = sketchDatum else {
            datumVertexBuffer = nil
            datumIndexBuffer = nil
            datumIndexCount = 0
            return
        }

        let extent = 200.0 // mm
        let spacing = 10.0 // mm

        var verts = [EdgeVertex]()
        var indices = [UInt32]()

        func worldFloat(_ local: Point2) -> SIMD3<Float> {
            let world = datum.worldPoint(from: local)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }

        // `kind` reuses `EdgeVertex.edgeId` (meaningless here as a "which
        // entity" index, since these lines aren't pickable) to tell
        // `fragment_edge` grid lines from axes: 0 = grid, 1 = X axis, 2 = Y
        // axis.
        func addLine(_ a: Point2, _ b: Point2, kind: UInt32) {
            let wa = worldFloat(a)
            let wb = worldFloat(b)
            let base = UInt32(verts.count)
            verts.append(EdgeVertex(ownPosition: wa, otherPosition: wb, side: -1, edgeId: kind))
            verts.append(EdgeVertex(ownPosition: wa, otherPosition: wb, side: 1, edgeId: kind))
            verts.append(EdgeVertex(ownPosition: wb, otherPosition: wa, side: 1, edgeId: kind))
            verts.append(EdgeVertex(ownPosition: wb, otherPosition: wa, side: -1, edgeId: kind))
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        var offset = spacing
        while offset <= extent {
            addLine(Point2(x: -extent, y: offset), Point2(x: extent, y: offset), kind: 0)
            addLine(Point2(x: -extent, y: -offset), Point2(x: extent, y: -offset), kind: 0)
            addLine(Point2(x: offset, y: -extent), Point2(x: offset, y: extent), kind: 0)
            addLine(Point2(x: -offset, y: -extent), Point2(x: -offset, y: extent), kind: 0)
            offset += spacing
        }
        addLine(Point2(x: -extent, y: 0), Point2(x: extent, y: 0), kind: 1) // X axis
        addLine(Point2(x: 0, y: -extent), Point2(x: 0, y: extent), kind: 2) // Y axis

        datumVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        datumIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        datumIndexCount = indices.count
    }

    /// Faint grids on the three world planes plus the X (red), Y (green) and
    /// Z (blue) axes. `EdgeVertex.edgeId` is the colour tag: 0 = grid,
    /// 1/2/3 = X/Y/Z axis (see `fragment_edge`, kind 6).
    private func buildReferencePlanes() {
        let extent: Float = 100 // mm
        let spacing: Float = 20 // mm
        var verts = [EdgeVertex]()
        var indices = [UInt32]()

        func addLine(_ a: SIMD3<Float>, _ b: SIMD3<Float>, kind: UInt32) {
            let base = UInt32(verts.count)
            verts.append(EdgeVertex(ownPosition: a, otherPosition: b, side: -1, edgeId: kind))
            verts.append(EdgeVertex(ownPosition: a, otherPosition: b, side: 1, edgeId: kind))
            verts.append(EdgeVertex(ownPosition: b, otherPosition: a, side: 1, edgeId: kind))
            verts.append(EdgeVertex(ownPosition: b, otherPosition: a, side: -1, edgeId: kind))
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        // Each plane is a square grid through the origin, spanned by two of
        // the world axes. The axis lines themselves are drawn once below.
        let planes: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0)), // XY
            (SIMD3(1, 0, 0), SIMD3(0, 0, 1)), // XZ
            (SIMD3(0, 1, 0), SIMD3(0, 0, 1)), // YZ
        ]
        for (u, v) in planes {
            var offset = spacing
            while offset <= extent {
                for sign: Float in [-1, 1] {
                    addLine(v * (sign * offset) - u * extent, v * (sign * offset) + u * extent, kind: 0)
                    addLine(u * (sign * offset) - v * extent, u * (sign * offset) + v * extent, kind: 0)
                }
                offset += spacing
            }
        }
        let axisExtent = extent * 1.2
        addLine(SIMD3(-axisExtent, 0, 0), SIMD3(axisExtent, 0, 0), kind: 1)
        addLine(SIMD3(0, -axisExtent, 0), SIMD3(0, axisExtent, 0), kind: 2)
        addLine(SIMD3(0, 0, -axisExtent), SIMD3(0, 0, axisExtent), kind: 3)

        referenceVertexBuffer = device.makeBuffer(
            bytes: verts, length: verts.count * MemoryLayout<EdgeVertex>.stride, options: .storageModeShared)
        referenceIndexBuffer = device.makeBuffer(
            bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        referenceIndexCount = indices.count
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
        if t >= 1 { cameraAnimation = nil }
    }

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
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Uint, width: Int(size.width), height: Int(size.height), mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        idTexture = device.makeTexture(descriptor: descriptor)
        idTextureReady = false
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

    func draw(in view: MTKView) {
        guard
            let drawable = view.currentDrawable,
            let descriptor = view.currentRenderPassDescriptor,
            let idTexture,
            let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }

        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1.0)
        descriptor.colorAttachments[1].texture = idTexture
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

        if referenceVertexBuffer == nil { buildReferencePlanes() }
        if let referenceVertexBuffer, let referenceIndexBuffer, referenceIndexCount > 0 {
            uniforms.lineKind = 6
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(referenceVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: referenceIndexCount, indexType: .uint32,
                indexBuffer: referenceIndexBuffer, indexBufferOffset: 0)
        }

        if let datumVertexBuffer, let datumIndexBuffer, datumIndexCount > 0 {
            uniforms.lineKind = 2
            encoder.setRenderPipelineState(overlayPipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(datumVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: datumIndexCount, indexType: .uint32,
                indexBuffer: datumIndexBuffer, indexBufferOffset: 0)
        }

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

        idTextureReady = false
        commandBuffer.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.idTextureReady = true }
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
                    ProjectedLabel(id: label.id, text: label.text, screenPosition: $0)
                }
            }
            onLabelsProjected?(projected)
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
                                   screenPosition: CGPoint(x: $0.x.rounded(), y: $0.y.rounded()))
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
