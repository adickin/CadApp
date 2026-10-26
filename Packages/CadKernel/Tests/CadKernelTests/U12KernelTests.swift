import XCTest
import simd
@testable import CadKernel

/// ROADMAP.md Phase U12: Replace Face, geometry references (mirror plane and
/// pattern axis that follow what they were picked from), section faces.
final class ReplaceFaceTests: XCTestCase {
    private let z = Vector3(x: 0, y: 0, z: 1)

    private func box(_ doc: inout Document, x: Double = 0, height: Double = 10) -> NodeID {
        doc.addBody(.box(origin: Point3(x: x, y: 0, z: 0), size: Vector3(x: 10, y: 10, z: height), datum: BuiltInDatum.worldXY))
    }

    private func evaluate(_ doc: Document, _ id: NodeID) async throws -> Shape {
        try await Evaluator().evaluate(doc, node: id)
    }

    private func replaceTop(_ doc: inout Document, of b: NodeID, onto target: GeometryRef) throws -> NodeID {
        try XCTUnwrap(doc.appendStep(.replaceFace(node: b, point: Point3(x: 5, y: 5, z: 10), normal: z, target: target)))
    }

    func testOntoAParallelPlaneAboveAddsMaterial() async throws {
        var doc = Document()
        let b = box(&doc)
        let plane = doc.addPlane(Datum(origin: Point3(x: 0, y: 0, z: 15), normal: z))
        let r = try replaceTop(&doc, of: b, onto: .datum(plane))
        let s = try await evaluate(doc, r)
        XCTAssertEqual(s.volume, 1500, accuracy: 1e-6)
        XCTAssertEqual(s.faceCount, 6, "still a plain box")
    }

    func testOntoAParallelPlaneInsideCutsMaterial() async throws {
        var doc = Document()
        let b = box(&doc)
        let plane = doc.addPlane(Datum(origin: Point3(x: 0, y: 0, z: 4), normal: z))
        let r = try replaceTop(&doc, of: b, onto: .datum(plane))
        let s = try await evaluate(doc, r)
        XCTAssertEqual(s.volume, 400, accuracy: 1e-6)
    }

    func testOntoATiltedPlaneAddsAndCutsAtOnce() async throws {
        var doc = Document()
        let b = box(&doc)
        // x + z = 15: 15 high at x = 0, 5 high at x = 10.
        let plane = doc.addPlane(Datum(origin: Point3(x: 0, y: 0, z: 15), normal: Vector3(x: 1, y: 0, z: 1).normalized))
        let r = try replaceTop(&doc, of: b, onto: .datum(plane))
        let s = try await evaluate(doc, r)
        XCTAssertEqual(s.volume, 1000, accuracy: 1e-4)
        let bounds = try s.boundingBox()
        XCTAssertEqual(bounds.max.z, 15, accuracy: 1e-6)
    }

    func testOntoAnotherBodysFaceAndFollowsIt() async throws {
        var doc = Document()
        let a = box(&doc)
        let b = box(&doc, x: 20, height: 25)
        let r = try replaceTop(&doc, of: a, onto: .face(node: b, point: Point3(x: 25, y: 5, z: 25), normal: z))
        var s = try await evaluate(doc, r)
        XCTAssertEqual(s.volume, 2500, accuracy: 1e-6)
        XCTAssertTrue(doc.dependencies(of: doc.nodes[r]!).contains(b), "the target is a dependency")
        XCTAssertFalse(doc.nodes[r]!.operation.referencedNodeIDs.contains(b), "but not part of the body")
        XCTAssertEqual(doc.bodies.count, 2, "the target body stays a body of its own")

        doc.replaceOperation(of: b, with: .box(origin: Point3(x: 20, y: 0, z: 0), size: Vector3(x: 10, y: 10, z: 30), datum: BuiltInDatum.worldXY))
        s = try await evaluate(doc, r)
        XCTAssertEqual(s.volume, 3000, accuracy: 1e-6, "follows the target face when it moves")
    }

    func testOntoACylindersSurface() async throws {
        var doc = Document()
        let a = box(&doc)
        // Axis along Y, 30 up, radius 10: its underside dips to z = 20 above x = 5.
        let cyl = doc.addBody(.cylinder(base: Point3(x: 5, y: -10, z: 30), axis: Vector3(x: 0, y: 1, z: 0), radius: 10, height: 30))
        let r = try replaceTop(&doc, of: a, onto: .face(node: cyl, point: Point3(x: 5, y: 5, z: 20), normal: nil))
        let s = try await evaluate(doc, r)
        // 1000 + 10 * integral over x of (30 - sqrt(100 - (x-5)^2) - 10).
        let segment = 2 * (2.5 * 75.0.squareRoot() + 50 * asin(0.5))
        XCTAssertEqual(s.volume, 1000 + 10 * (200 - segment), accuracy: 0.5)
        XCTAssertEqual(try s.boundingBox().max.z, 30 - 75.0.squareRoot(), accuracy: 1e-3)
    }

    func testRefusesATargetSquareToTheFace() async throws {
        var doc = Document()
        let b = box(&doc)
        let plane = doc.addPlane(Datum(origin: Point3(x: 20, y: 0, z: 0), normal: Vector3(x: 1, y: 0, z: 0)))
        let r = try replaceTop(&doc, of: b, onto: .datum(plane))
        let result = await Evaluator().evaluate(doc)
        guard case .failure(let error)? = result.shapes[r] else { return XCTFail("should refuse") }
        XCTAssertTrue("\(error)".contains("square"), "\(error)")
    }

    func testRemovingTheStepKeepsTheBox() throws {
        var doc = Document()
        let b = box(&doc)
        let plane = doc.addPlane(Datum(origin: Point3(x: 0, y: 0, z: 15), normal: z))
        let r = try replaceTop(&doc, of: b, onto: .datum(plane))
        doc.removeStep(r)
        XCTAssertEqual(doc.roots, [b])
    }
}

final class GeometryRefTests: XCTestCase {
    private let x = Vector3(x: 1, y: 0, z: 0)
    private let z = Vector3(x: 0, y: 0, z: 1)

    private func box(_ doc: inout Document, x: Double = 0) -> NodeID {
        doc.addBody(.box(origin: Point3(x: x, y: 0, z: 0), size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
    }

    private func evaluate(_ doc: Document, _ id: NodeID) async throws -> Shape {
        try await Evaluator().evaluate(doc, node: id)
    }

    func testMirrorFollowsAPlane() async throws {
        var doc = Document()
        let a = box(&doc)
        let plane = doc.addPlane(Datum(origin: Point3(x: 20, y: 0, z: 0), normal: x))
        let m = try XCTUnwrap(doc.appendStep(.mirror(node: a, origin: Point3(x: 20, y: 0, z: 0), normal: x, keepOriginal: false,
                                                     reference: .datum(plane))))
        let minX30 = try await evaluate(doc, m).boundingBox().min.x
        XCTAssertEqual(minX30, 30, accuracy: 1e-6)
        doc.datums[plane] = Datum(origin: Point3(x: 30, y: 0, z: 0), normal: x)
        let minX50 = try await evaluate(doc, m).boundingBox().min.x
        XCTAssertEqual(minX50, 50, accuracy: 1e-6, "the plane moved, the mirror follows")
    }

    func testMirrorFollowsAnotherBodysFace() async throws {
        var doc = Document()
        let a = box(&doc)
        let b = box(&doc, x: 20)
        let m = try XCTUnwrap(doc.appendStep(.mirror(node: a, origin: Point3(x: 20, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0),
                                                     keepOriginal: false,
                                                     reference: .face(node: b, point: Point3(x: 20, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0)))))
        let minX30 = try await evaluate(doc, m).boundingBox().min.x
        XCTAssertEqual(minX30, 30, accuracy: 1e-6)
        doc.replaceOperation(of: b, with: .box(origin: Point3(x: 40, y: 0, z: 0), size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let minX70 = try await evaluate(doc, m).boundingBox().min.x
        XCTAssertEqual(minX70, 70, accuracy: 1e-6)
        XCTAssertEqual(doc.bodies.count, 2)
    }

    func testCircularPatternAboutAnEdge() async throws {
        var doc = Document()
        let a = box(&doc)
        let b = box(&doc, x: 30) // its edge along Z at (30, 0)
        let p = try XCTUnwrap(doc.appendStep(.pattern(node: a, pattern: .circular(
            origin: .zero, axis: z, count: 4, angle: 360, reference: .edge(node: b, point: Point3(x: 30, y: 0, z: 5))))))
        let s = try await evaluate(doc, p)
        XCTAssertEqual(s.volume, 4000, accuracy: 1e-4)
        let bounds = try s.boundingBox()
        XCTAssertEqual(bounds.max.x, 60, accuracy: 1e-6, "half a turn about (30, 0) puts a copy at x 50...60")
    }

    func testCircularPatternAboutACylindersAxis() async throws {
        var doc = Document()
        let a = box(&doc, x: 20)
        let cyl = doc.addBody(.cylinder(base: Point3(x: -50, y: 0, z: 0), axis: z, radius: 3, height: 10))
        let p = try XCTUnwrap(doc.appendStep(.pattern(node: a, pattern: .circular(
            origin: .zero, axis: z, count: 2, angle: 360, reference: .face(node: cyl, point: Point3(x: -50, y: 0, z: 5), normal: nil)))))
        let bounds = try await evaluate(doc, p).boundingBox()
        XCTAssertEqual(bounds.min.x, -130, accuracy: 1e-6, "turned half way about x = -50")
    }

    func testU11OperationsDecodeWithoutAReference() throws {
        let op = Operation.mirror(node: NodeID(), origin: .zero, normal: x, keepOriginal: true)
        let data = try JSONEncoder().encode(op)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("reference"))
        XCTAssertEqual(try JSONDecoder().decode(Operation.self, from: data), op)
        let spec = PatternSpec.circular(origin: .zero, axis: z, count: 3, angle: 90)
        XCTAssertEqual(try JSONDecoder().decode(PatternSpec.self, from: JSONEncoder().encode(spec)), spec)
    }

    func testAnInPlaceMoveCarriesReferencesAlong() throws {
        var doc = Document()
        let a = box(&doc)
        let b = box(&doc, x: 20)
        let t = try XCTUnwrap(doc.setMove(.translation(dx: 10, dy: 0, dz: 0), onBody: b))
        let ref = GeometryRef.face(node: t, point: Point3(x: 30, y: 5, z: 5), normal: Vector3(x: -1, y: 0, z: 0))
        let m = try XCTUnwrap(doc.appendStep(.mirror(node: a, origin: .zero, normal: x, keepOriginal: false, reference: ref)))
        doc.setMove(.translation(dx: 20, dy: 0, dz: 0), onBody: t)
        guard case .mirror(_, _, _, _, .face(_, let p, _)?)? = doc.nodes[m]?.operation else { return XCTFail() }
        XCTAssertEqual(p.x, 40, accuracy: 1e-9)
    }

    func testEditingAMoveStepRebasesMeasurements() throws {
        var doc = Document()
        let a = box(&doc)
        let t = try XCTUnwrap(doc.setMove(.translation(dx: 10, dy: 0, dz: 0), onBody: a))
        _ = box(&doc, x: 40)
        let id = MeasurementID()
        doc.measurements[id] = ModelMeasurement(id: id, a: MeasureRef(node: t, kind: .face, point: Point3(x: 20, y: 5, z: 5), normal: x),
                                                b: MeasureRef(node: t, kind: .face, point: Point3(x: 10, y: 5, z: 5), normal: nil))
        XCTAssertTrue(doc.replaceMove(of: t, with: .translation(dx: 15, dy: 0, dz: 0)))
        XCTAssertEqual(doc.measurements[id]?.a.point.x ?? 0, 25, accuracy: 1e-9)
    }
}

final class SectionFacesTests: XCTestCase {
    func testABoxCutThroughTheMiddle() throws {
        let box = Shape.box(dx: 10, dy: 20, dz: 30)
        let faces = try XCTUnwrap(box.sectionFaces(origin: Point3(x: 0, y: 0, z: 12), normal: Vector3(x: 0, y: 0, z: 1)))
        let bounds = try faces.boundingBox()
        XCTAssertEqual(bounds.min.z, 12, accuracy: 1e-6)
        XCTAssertEqual(bounds.max.z, 12, accuracy: 1e-6)
        XCTAssertEqual(bounds.max.x - bounds.min.x, 10, accuracy: 1e-6)
        XCTAssertEqual(bounds.max.y - bounds.min.y, 20, accuracy: 1e-6)
        XCTAssertEqual(faces.faceCount, 1)
    }

    func testAPlaneThatMisses() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertNil(try box.sectionFaces(origin: Point3(x: 0, y: 0, z: 50), normal: Vector3(x: 0, y: 0, z: 1)))
    }

    func testAHollowPartCutsToARing() throws {
        let outer = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 10, height: 10)
        let inner = try Shape.cylinder(base: Point3(x: 0, y: 0, z: -1), axis: Vector3(x: 0, y: 0, z: 1), radius: 6, height: 12)
        let (tube, _, _) = try Shape.boolean(.subtract, target: outer, tool: inner)
        let faces = try XCTUnwrap(tube.sectionFaces(origin: Point3(x: 0, y: 0, z: 5), normal: Vector3(x: 1, y: 0, z: 0).cross(Vector3(x: 0, y: 1, z: 0))))
        XCTAssertEqual(faces.faceCount, 1, "one annulus")
        let mesh = try faces.tessellated(deflection: 0.01)
        var area = 0.0
        for t in 0..<mesh.triangleCount {
            func v(_ i: Int) -> SIMD3<Double> {
                let k = Int(mesh.indices[t * 3 + i]) * 3
                return SIMD3(Double(mesh.vertices[k]), Double(mesh.vertices[k + 1]), Double(mesh.vertices[k + 2]))
            }
            let c = simd_cross(v(1) - v(0), v(2) - v(0))
            area += simd_length(c) / 2
        }
        XCTAssertEqual(area, .pi * (100 - 36), accuracy: 0.5)
    }
}

/// ROADMAP.md Phase U12 item 5: Extend, trimmed lengths kept, offset loops
/// cut out, projections that follow their body.
final class SketchFollowUpTests: XCTestCase {
    private func p(_ x: Double, _ y: Double) -> Point2 { Point2(x: x, y: y) }

    private func line(_ s: inout Sketch, _ a: Point2, _ b: Point2) -> SketchEntityID {
        s.addEntity(.line(p1: s.addPoint(a), p2: s.addPoint(b)))
    }

    private func ends(_ id: SketchEntityID, _ s: Sketch, _ solved: SolvedSketch) -> (Point2, Point2)? {
        guard case .line(let a, let b)? = s.entities[id], let pa = solved.points[a], let pb = solved.points[b] else { return nil }
        return (pa, pb)
    }

    func testExtendALineToTheNextCrossingKeepingItsDimension() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(5, 0))
        guard case .line(let a, let b)? = s.entities[h] else { return XCTFail() }
        s.addConstraint(.distance(.point(a), .point(b), 5))
        _ = line(&s, p(10, -5), p(10, 5))
        _ = line(&s, p(20, -5), p(20, 5))
        XCTAssertTrue(SketchTrim.extend(h, at: p(4, 0), in: &s, solved: try SketchSolver.solve(s)))
        let (pa, pb) = try XCTUnwrap(ends(h, s, try SketchSolver.solve(s)))
        XCTAssertEqual(pa.x, 0, accuracy: 1e-6)
        XCTAssertEqual(pb.x, 10, accuracy: 1e-6, "stops at the first line, not the second")
        XCTAssertTrue(s.constraints.values.contains(.distance(.point(a), .point(b), 10)), "the length reads the new length")
        XCTAssertTrue(s.constraints.values.contains { if case .pointOnEntity(.point(b), _) = $0 { true } else { false } })
    }

    func testExtendTheOtherEnd() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(5, 0))
        _ = line(&s, p(-8, -5), p(-8, 5))
        XCTAssertTrue(SketchTrim.extend(h, at: p(1, 0), in: &s, solved: try SketchSolver.solve(s)))
        let (pa, _) = try XCTUnwrap(ends(h, s, try SketchSolver.solve(s)))
        XCTAssertEqual(pa.x, -8, accuracy: 1e-6)
    }

    func testExtendWithNothingAheadOrASharedEndDoesNothing() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(5, 0))
        XCTAssertFalse(SketchTrim.extend(h, at: p(4, 0), in: &s, solved: try SketchSolver.solve(s)))
        // A rectangle's side: its ends are shared.
        var r = Sketch(datum: BuiltInDatum.worldXY)
        let sides = SketchConstructionHelpers.rectangle(in: &r, corner: p(0, 0), width: 10, height: 5)
        _ = line(&r, p(20, -10), p(20, 10))
        XCTAssertFalse(SketchTrim.extend(sides[0], at: p(9, 0), in: &r, solved: try SketchSolver.solve(r)))
    }

    func testExtendAnArc() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let arc = s.addEntity(.arc(center: s.addPoint(p(0, 0)), radius: 5, startAngle: 0, endAngle: .pi / 2))
        _ = line(&s, p(-10, 3), p(-1, 3)) // crosses the circle at 143.13 degrees only
        XCTAssertTrue(SketchTrim.extend(arc, at: p(0.3, 5), in: &s, solved: try SketchSolver.solve(s)))
        guard case .arc(_, _, let start, let end)? = s.entities[arc] else { return XCTFail() }
        XCTAssertEqual(start, 0, accuracy: 1e-9)
        XCTAssertEqual(end, .pi - asin(0.6), accuracy: 1e-6)
    }

    func testTrimmingOneEndKeepsTheLengthDimension() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let h = line(&s, p(0, 0), p(10, 0))
        guard case .line(let a, let b)? = s.entities[h] else { return XCTFail() }
        s.addConstraint(.distance(.point(a), .point(b), 10))
        _ = line(&s, p(6, -5), p(6, 5))
        XCTAssertTrue(SketchTrim.trim(h, at: p(8, 0), in: &s, solved: try SketchSolver.solve(s)))
        let lengths = s.constraints.values.compactMap { c -> Double? in
            if case .distance(_, _, let d) = c { return d } else { return nil }
        }
        XCTAssertEqual(lengths.count, 1)
        XCTAssertEqual(lengths.first ?? 0, 6, accuracy: 1e-9)
        let (pa, pb) = try XCTUnwrap(ends(h, s, try SketchSolver.solve(s)))
        XCTAssertEqual(pa.distance(to: pb), 6, accuracy: 1e-6)
    }

    func testOffsetLoopsAreCutOutAtTheCrossing() {
        let chain: [SketchGeometry.Piece] = [
            .line(from: p(0, 0), to: p(10, 0)), .line(from: p(10, 0), to: p(10, 5)),
            .line(from: p(10, 5), to: p(5, 5)), .line(from: p(5, 5), to: p(5, -5)),
        ]
        let cleaned = SketchGeometry.removingLoops(chain)
        XCTAssertEqual(cleaned, [.line(from: p(0, 0), to: p(5, 0)), .line(from: p(5, 0), to: p(5, -5))])
    }

    func testOffsetWithoutCrossingsIsUnchanged() throws {
        let chain: [SketchGeometry.Piece] = [.line(from: p(0, 0), to: p(10, 0)), .line(from: p(10, 0), to: p(10, 10))]
        let offset = try SketchGeometry.offset(chain, by: 2)
        XCTAssertEqual(offset.count, 2)
        XCTAssertEqual(offset[0].end.x, 8, accuracy: 1e-9)
        XCTAssertEqual(offset[0].end.y, 2, accuracy: 1e-9)
    }

    func testProjectionFollowsItsBody() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let datum = doc.datums[BuiltInDatum.worldXY]!
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let first = try await Evaluator().evaluate(doc, node: box)
        let ids = SketchProjection.add(try SketchProjection.curves(of: first, onto: datum), to: &sketch)
        XCTAssertEqual(ids.count, 4, "a box seen from above: four lines")
        sketch.projections = [SketchProjectionLink(source: box, entities: ids)]
        let sid = SketchID()
        doc.setSketch(sketch, id: sid)
        let ext = doc.addBody(.extrude(sketch: sid, region: nil, distance: 1, direction: .positive))
        XCTAssertTrue(doc.dependencies(of: doc.nodes[ext]!).contains(box), "the projection's body is a dependency")

        doc.replaceOperation(of: box, with: .box(origin: .zero, size: Vector3(x: 20, y: 15, z: 10), datum: BuiltInDatum.worldXY))
        let grown = try await Evaluator().evaluate(doc, node: box)
        let refreshed = SketchProjection.refreshed(sketch, datums: doc.datums, shapeFor: { _ in grown })
        XCTAssertEqual(Set(refreshed.entities.keys), Set(sketch.entities.keys), "same entities, moved")
        let xs = refreshed.points.values.map(\.x), ys = refreshed.points.values.map(\.y)
        XCTAssertEqual(xs.max() ?? 0, 20, accuracy: 1e-3)
        XCTAssertEqual(ys.max() ?? 0, 15, accuracy: 1e-3)
        let solved = try SketchSolver.solve(refreshed)
        XCTAssertEqual(solved.points.values.map(\.x).max() ?? 0, 20, accuracy: 1e-3, "fixed where it moved to")
    }

    func testProjectionRebuildsWhenTheBodyGainsEdges() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let datum = doc.datums[BuiltInDatum.worldXY]!
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let shape = try await Evaluator().evaluate(doc, node: box)
        let ids = SketchProjection.add(try SketchProjection.curves(of: shape, onto: datum), to: &sketch)
        sketch.projections = [SketchProjectionLink(source: box, entities: ids)]
        let holed = try Shape.boolean(.subtract, target: shape,
                                      tool: Shape.cylinder(base: Point3(x: 5, y: 5, z: -1), axis: Vector3(x: 0, y: 0, z: 1), radius: 2, height: 12)).shape
        let refreshed = SketchProjection.refreshed(sketch, datums: doc.datums, shapeFor: { _ in holed })
        XCTAssertEqual(refreshed.projections.first?.entities.count, 5, "four lines and the hole's circle")
        XCTAssertTrue(refreshed.entities.values.contains { if case .circle = $0 { true } else { false } })
    }

    func testABodyBuiltFromASketchDependsOnIt() {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let sid = SketchID()
        doc.setSketch(Sketch(datum: BuiltInDatum.worldXY), id: sid)
        let ext = doc.addBody(.extrude(sketch: sid, region: nil, distance: 1, direction: .positive))
        let joined = doc.combine(.union, target: box, tool: ext)!
        XCTAssertTrue(doc.node(joined, dependsOnSketch: sid), "projecting it live would be a cycle")
        XCTAssertFalse(doc.node(box, dependsOnSketch: sid))
    }

    func testOldSketchesDecodeWithoutProjections() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        _ = line(&s, p(0, 0), p(1, 0))
        let data = try JSONEncoder().encode(s)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("projections"))
        XCTAssertEqual(try JSONDecoder().decode(Sketch.self, from: data), s)
    }
}

final class U12SmallPiecesTests: XCTestCase {
    // MARK: Glyph snapping

    func testGlyphSnapsFlushWithAVertexAlongItsAxis() {
        let r = GlyphSnap.snap(raw: 9.6, start: 0, anchor: Point3(x: 0, y: 0, z: 10), axis: Vector3(x: 0, y: 0, z: 1),
                               targets: [Point3(x: 30, y: 4, z: 20)], threshold: 1, step: 5)
        XCTAssertEqual(r.value, 10, accuracy: 1e-12)
        XCTAssertEqual(r.target, Point3(x: 30, y: 4, z: 20))
    }

    func testGlyphSnapHalvesForASymmetricEnd() {
        // The far end moves half as fast: lining it up at +5 takes a value of 10.
        let r = GlyphSnap.snap(raw: 9.5, start: 0, anchor: .zero, axis: Vector3(x: 1, y: 0, z: 0), scale: 0.5,
                               targets: [Point3(x: 5, y: 0, z: 0)], threshold: 1, step: nil)
        XCTAssertEqual(r.value, 10, accuracy: 1e-12)
    }

    func testGlyphFallsBackToRoundNumbersAndLetsGo() {
        XCTAssertEqual(GlyphSnap.snap(raw: 12.3, start: 0, anchor: nil, axis: nil, targets: [], threshold: 0.5, step: 1).value, 12)
        XCTAssertEqual(GlyphSnap.snap(raw: 12.3, start: 0, anchor: nil, axis: nil, targets: [], threshold: 0.5, step: 5).value, 12.3)
        XCTAssertNil(GlyphSnap.snap(raw: 12.3, start: 0, anchor: nil, axis: nil, targets: [], threshold: 0.5, step: 1).target)
    }

    func testRoundNumberStepFollowsZoom() {
        XCTAssertEqual(GlyphSnap.step(pointsPerMM: 40), 0.5)
        XCTAssertEqual(GlyphSnap.step(pointsPerMM: 2), 10)
        XCTAssertEqual(GlyphSnap.step(pointsPerMM: 0.01), 100)
    }

    // MARK: Hotkeys

    func testRemappingAKeySwapsWithItsOwner() {
        var map = HotkeyMap()
        XCTAssertEqual(map.key(for: .fillet), "f")
        map.assign("m", to: .fillet) // m was Move's
        XCTAssertEqual(ToolHotkeys.tool(for: "m", context: .model, map: map), .fillet)
        XCTAssertEqual(map.key(for: .move), "f", "Move takes Fillet's old key")
        XCTAssertEqual(ToolHotkeys.tool(for: "m", context: .sketch, map: map), nil, "the sketch keys are their own")
        map.assign("f", to: .fillet)
        XCTAssertEqual(map, HotkeyMap(), "put back, nothing is overridden")
    }

    func testClearingAndReservedKeys() {
        var map = HotkeyMap()
        map.assign(nil, to: .line)
        XCTAssertNil(map.key(for: .line))
        XCTAssertNil(ToolHotkeys.tool(for: "l", context: .sketch, map: map))
        map.assign("x", to: .circle)
        XCTAssertEqual(map.key(for: .circle), "c", "X stays command search")
        map.assign("9", to: .circle)
        XCTAssertEqual(map.key(for: .circle), "c")
        let data = try! JSONEncoder().encode(map)
        XCTAssertEqual(try! JSONDecoder().decode(HotkeyMap.self, from: data), map)
    }

    func testNewToolsHaveKeys() {
        XCTAssertEqual(ToolHotkeys.tool(for: "r", context: .model), .replaceFace)
        XCTAssertEqual(ToolHotkeys.tool(for: "w", context: .sketch), .extend)
    }

    func testReplaceFaceIsOfferedForTwoFaces() {
        var selection = Selection()
        selection.set([.face(body: NodeID(), point: .zero, normal: Vector3(x: 0, y: 0, z: 1)),
                       .face(body: NodeID(), point: Point3(x: 1, y: 0, z: 0), normal: Vector3(x: 0, y: 0, z: 1))])
        XCTAssertTrue(ToolRegistry.smartMenu(for: selection, context: .model).shown.contains { $0.id == .replaceFace })
    }

    // MARK: Folders

    func testNestedFoldersHideTheirWholeSubtree() {
        var doc = Document()
        let b = doc.addBody(.box(origin: .zero, size: Vector3(x: 1, y: 1, z: 1), datum: BuiltInDatum.worldXY))
        let plane = doc.addPlane(Datum(origin: .zero, normal: Vector3(x: 0, y: 0, z: 1)))
        let outer = doc.addFolder(name: "Outer")
        let inner = doc.addFolder(name: "Inner", containing: [b], in: outer)
        doc.move(plane: plane, toFolder: inner)
        XCTAssertEqual(doc.childFolders(of: outer), [inner])
        XCTAssertEqual(doc.childFolders(of: nil), [outer])
        doc.setFolderHidden(true, outer)
        XCTAssertTrue(doc.visibleBodies.isEmpty, "hidden by the folder its folder is in")
        XCTAssertTrue(doc.isPlaneHiddenByFolder(plane))
        XCTAssertFalse(doc.move(folder: outer, into: inner), "a folder can't go inside itself")
    }

    func testDeletingAFolderLiftsItsContentsToItsParent() {
        var doc = Document()
        let b = doc.addBody(.box(origin: .zero, size: Vector3(x: 1, y: 1, z: 1), datum: BuiltInDatum.worldXY))
        let sketch = SketchID()
        doc.setSketch(Sketch(datum: BuiltInDatum.worldXY), id: sketch)
        let outer = doc.addFolder(name: "Outer")
        let inner = doc.addFolder(name: "Inner", containing: [b], in: outer)
        let innermost = doc.addFolder(name: "Innermost", in: inner)
        doc.move(sketch: sketch, toFolder: inner)
        doc.deleteFolder(inner)
        XCTAssertEqual(doc.bodyFolder[b], outer)
        XCTAssertEqual(doc.sketchFolder[sketch], outer)
        XCTAssertEqual(doc.folderParent[innermost], outer)
    }

    func testU11DocumentsDecodeWithoutTheNewFolderFields() throws {
        var doc = Document()
        let f = doc.addFolder(name: "A")
        _ = f
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as! [String: Any]
        json.removeValue(forKey: "folderParent")
        json.removeValue(forKey: "sketchFolder")
        json.removeValue(forKey: "planeFolder")
        let decoded = try JSONDecoder().decode(Document.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.folders.count, 1)
        XCTAssertTrue(decoded.folderParent.isEmpty)
        let section = try JSONDecoder().decode(SectionPlane.self, from: Data(#"{"axis":2,"offset":5,"flipped":false}"#.utf8))
        XCTAssertFalse(section.sectionOnly)
    }
}
