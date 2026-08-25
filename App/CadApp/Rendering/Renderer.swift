import MetalKit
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
    /// through that path in v1).
    var isSketch: UInt32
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
    private let depthState: MTLDepthStencilState

    private var vertexBuffer: MTLBuffer?
    private var indexBuffer: MTLBuffer?
    private var indexCount = 0

    private var edgeVertexBuffer: MTLBuffer?
    private var edgeIndexBuffer: MTLBuffer?
    private var edgeIndexCount = 0

    /// Sketch strokes (ROADMAP.md Phase 4) -- separate buffer/draw call from
    /// `edgeVertexBuffer`'s B-Rep edges, same pipeline, tinted via
    /// `Uniforms.isSketch`. `edgeId` here is a per-entity index local to the
    /// active sketch, not a kernel edge index -- not fed into the ID-buffer
    /// picking space.
    private var sketchVertexBuffer: MTLBuffer?
    private var sketchIndexBuffer: MTLBuffer?
    private var sketchIndexCount = 0

    private var idTexture: MTLTexture?
    /// Flipped to true in a completed frame's completion handler (marshaled
    /// onto the main queue, since gesture-driven `pick(at:)` calls and
    /// frame encoding both happen on the main thread -- see that method).
    /// A pick is therefore always reading a fully-GPU-written texture, at
    /// most one frame stale, which is imperceptible at 60fps.
    private var idTextureReady = false

    var camera = Camera()
    var highlight: PickResult?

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

    /// Current projection matrix, for the App layer's raw-touch-to-sketch-
    /// plane unprojection (`unprojectRay`) and glyph screen projection
    /// (`project`) -- both need the same matrices `draw(in:)` builds each
    /// frame, recomputed here from the same inputs (aspect from `viewSize`)
    /// rather than cached from the last frame, so they're correct even
    /// before the first `draw(in:)` call.
    private func projectionMatrix(viewSize: CGSize) -> float4x4 {
        let aspect = Float(viewSize.width / max(viewSize.height, 1))
        return MathUtils.perspective(fovYRadians: .pi / 4, aspect: aspect, near: 1, far: 10000)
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

        let projection = projectionMatrix(viewSize: view.bounds.size)
        let mvp = projection * camera.viewMatrix
        let screenScale = Float(view.drawableSize.width / max(view.bounds.width, 1))
        var uniforms = Uniforms(
            modelViewProjection: mvp,
            eye: SIMD4<Float>(camera.eye, 0),
            viewportSize: SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height)),
            lineWidthPx: 2.0 * screenScale,
            highlightId: highlight?.encodedId ?? 0,
            isSketch: 0
        )

        encoder.setDepthStencilState(depthState)

        if let vertexBuffer, let indexBuffer, indexCount > 0 {
            encoder.setRenderPipelineState(facePipelineState)
            encoder.setCullMode(.back)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: indexCount, indexType: .uint32,
                indexBuffer: indexBuffer, indexBufferOffset: 0)
        }

        if let edgeVertexBuffer, let edgeIndexBuffer, edgeIndexCount > 0 {
            encoder.setRenderPipelineState(edgePipelineState)
            encoder.setCullMode(.none) // billboard quads -- winding isn't meaningful here
            encoder.setVertexBuffer(edgeVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: edgeIndexCount, indexType: .uint32,
                indexBuffer: edgeIndexBuffer, indexBufferOffset: 0)
        }

        if let sketchVertexBuffer, let sketchIndexBuffer, sketchIndexCount > 0 {
            uniforms.isSketch = 1
            encoder.setRenderPipelineState(edgePipelineState)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(sketchVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: sketchIndexCount, indexType: .uint32,
                indexBuffer: sketchIndexBuffer, indexBufferOffset: 0)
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
    }
}
