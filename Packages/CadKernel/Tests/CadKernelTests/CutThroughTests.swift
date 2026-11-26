import XCTest
@testable import CadKernel

/// ROADMAP.md U13 round 5 (Adam: "a rectangle centred on a cylinder's top,
/// text above it -- cut the rectangle as a hole through the cylinder"):
/// `.through` goes all the way, and still does when the cylinder grows.
final class CutThroughTests: XCTestCase {
    func testACutThroughACylinderStaysThroughWhenItGrows() async throws {
        var doc = Document()
        let cyl = Node(operation: .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 20, height: 15))
        doc.add(cyl)
        let cylShape = try await Evaluator().evaluate(doc, node: cyl.id)

        // As the app makes it: on the top face, its edge projected (a
        // construction circle), a rectangle centred on it, text above.
        var sketch = Sketch(plane: .face(FaceRef(node: cyl.id, point: Point3(x: 3, y: 2, z: 15), normal: Vector3(x: 0, y: 0, z: 1))))
        let datum = try SketchPlaneResolver.datum(for: sketch.plane, datums: doc.datums, shapeForNode: { _ in cylShape })
        let ids = SketchProjection.add(try SketchProjection.curves(of: cylShape, onto: datum), to: &sketch)
        sketch.projections.append(SketchProjectionLink(source: cyl.id, entities: ids))
        let centre = try XCTUnwrap(sketch.entities.values.compactMap { e -> SketchPointID? in
            if case .circle(let c, _) = e { return c }; return nil }.first)
        let lines = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: 5, y: 5), width: 10, height: 6)
        let solved = try SketchSolver.solve(sketch)
        _ = sketch.addConstraint(try XCTUnwrap(SketchCentring.constraint(centring: Set(lines), on: .point(centre), in: sketch, solved: solved)))
        sketch.texts[SketchTextID()] = SketchText(string: "Hi", height: 5, placement: .atPoint(sketch.addPoint(Point2(x: 0, y: 12)), angle: 0))
        let sid = SketchID(); doc.sketches[sid] = sketch

        // Through, with a stored distance far too short to matter.
        let ext = doc.addBody(.extrude(sketch: sid, region: SketchRegionRef(seedPoint: Point2(x: -3, y: -2)), distance: 2, direction: .through), name: "Cut")
        let head = try XCTUnwrap(doc.combine(.subtract, target: try XCTUnwrap(doc.body(containing: cyl.id)).head, tool: ext))

        func check(_ doc: Document, height: Double) async throws {
            let evaluator = Evaluator()
            let body = try await evaluator.evaluate(doc, node: head)
            let tool = try await evaluator.evaluate(doc, node: ext)
            let area = tool.volume / (height + 1) // the tool goes 1 mm past the bottom
            XCTAssertEqual(body.volume, Double.pi * 400 * height - area * height, accuracy: 1, "a hole all the way through")
            let box = try tool.boundingBox()
            XCTAssertLessThan(box.min.z, 0, "past the bottom")
            XCTAssertEqual(box.max.z, height, accuracy: 1e-6, "from the top")
        }
        try await check(doc, height: 15)
        var taller = doc
        taller.nodes[cyl.id]?.operation = .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 20, height: 40)
        try await check(taller, height: 40)
    }
}
