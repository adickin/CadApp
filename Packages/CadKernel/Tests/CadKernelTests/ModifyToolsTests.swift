import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U11: mirror, pattern, shell and offset face as steps;
/// folders; saved views; mirroring in a sketch.
final class ModifyToolsTests: XCTestCase {
    private let z = Vector3(x: 0, y: 0, z: 1)

    private func box(_ doc: inout Document, x: Double = 0) -> NodeID {
        doc.addBody(.box(origin: Point3(x: x, y: 0, z: 0), size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
    }

    private func evaluate(_ doc: Document, _ id: NodeID) async throws -> Shape {
        try await Evaluator().evaluate(doc, node: id)
    }

    // MARK: Mirror

    func testMirrorReplacesWithTheReflection() async throws {
        var doc = Document()
        let b = box(&doc, x: 5)
        let m = try XCTUnwrap(doc.appendStep(.mirror(node: b, origin: .zero, normal: Vector3(x: 1, y: 0, z: 0), keepOriginal: false)))
        let s = try await evaluate(doc, m)
        XCTAssertEqual(s.volume, 1000, accuracy: 1e-6, "right way out after the reflection")
        let bounds = try s.boundingBox()
        XCTAssertEqual(bounds.min.x, -15, accuracy: 1e-6)
        XCTAssertEqual(bounds.max.x, -5, accuracy: 1e-6)
    }

    func testMirrorKeepingTheOriginalJoinsBothHalves() async throws {
        var doc = Document()
        let b = box(&doc) // x 0...10, touching the YZ plane
        let m = try XCTUnwrap(doc.appendStep(.mirror(node: b, origin: .zero, normal: Vector3(x: 1, y: 0, z: 0), keepOriginal: true)))
        let s = try await evaluate(doc, m)
        XCTAssertEqual(s.volume, 2000, accuracy: 1e-6)
        XCTAssertEqual(s.faceCount, 6, "one 20mm box, not two 10mm ones")
    }

    // MARK: Pattern

    func testLinearPattern() async throws {
        var doc = Document()
        let b = box(&doc)
        let p = try XCTUnwrap(doc.appendStep(.pattern(node: b, pattern: .linear(direction: Vector3(x: 1, y: 0, z: 0), spacing: 15, count: 3))))
        let s = try await evaluate(doc, p)
        XCTAssertEqual(s.volume, 3000, accuracy: 1e-6)
        XCTAssertEqual(try s.boundingBox().max.x, 40, accuracy: 1e-6)
    }

    func testCircularPatternOverAFullTurnSpacesEvenly() async throws {
        var doc = Document()
        let b = box(&doc, x: 20)
        let p = try XCTUnwrap(doc.appendStep(.pattern(node: b, pattern: .circular(origin: .zero, axis: z, count: 4, angle: 360))))
        let s = try await evaluate(doc, p)
        XCTAssertEqual(s.volume, 4000, accuracy: 1e-6)
        let bounds = try s.boundingBox()
        XCTAssertEqual(bounds.min.x, -30, accuracy: 1e-6)
        XCTAssertEqual(bounds.min.y, -30, accuracy: 1e-6)
    }

    func testPartialCircularPatternIncludesBothEnds() {
        let spec = PatternSpec.circular(origin: .zero, axis: z, count: 3, angle: 90)
        let last = spec.placement(2).apply(Point3(x: 10, y: 0, z: 0))
        XCTAssertEqual(last.x, 0, accuracy: 1e-9)
        XCTAssertEqual(last.y, 10, accuracy: 1e-9)
    }

    func testPatternAndMirrorStepsRemoveCleanly() throws {
        var doc = Document()
        let b = box(&doc)
        let p = try XCTUnwrap(doc.appendStep(.pattern(node: b, pattern: .linear(direction: z, spacing: 20, count: 2))))
        let m = try XCTUnwrap(doc.appendStep(.mirror(node: p, origin: .zero, normal: z, keepOriginal: true)))
        doc.removeStep(p)
        guard case .mirror(let input, _, _, _, _)? = doc.nodes[m]?.operation else { return XCTFail() }
        XCTAssertEqual(input, b, "the mirror now builds on the box")
        let json = try JSONEncoder().encode(doc)
        XCTAssertEqual(try JSONDecoder().decode(Document.self, from: json), doc)
    }

    // MARK: Shell and offset face as steps

    func testShellStepFindsItsFaceAfterAnUpstreamResize() async throws {
        var doc = Document()
        let b = doc.addBody(.box(origin: .zero, size: Vector3(x: 20, y: 20, z: 10), datum: BuiltInDatum.worldXY))
        let shell = try XCTUnwrap(doc.appendStep(.shell(node: b, openFaces: [FacePoint(point: Point3(x: 10, y: 10, z: 10), normal: z)], thickness: 1)))
        let before = try await evaluate(doc, shell).volume
        XCTAssertEqual(before, 4000 - 18 * 18 * 9, accuracy: 1e-3)
        doc.replaceOperation(of: b, with: .box(origin: .zero, size: Vector3(x: 20, y: 20, z: 20), datum: BuiltInDatum.worldXY))
        let taller = try await evaluate(doc, shell).volume
        XCTAssertEqual(taller, 8000 - 18 * 18 * 19, accuracy: 1e-3)
    }

    func testOffsetACurvedFace() async throws {
        var doc = Document()
        let b = doc.addBody(.box(origin: .zero, size: Vector3(x: 20, y: 20, z: 10), datum: BuiltInDatum.worldXY))
        let pin = doc.addBody(.cylinder(base: Point3(x: 10, y: 10, z: 0), axis: z, radius: 3, height: 10))
        let holed = try XCTUnwrap(doc.combine(.subtract, target: b, tool: pin))
        // The hole's wall, picked by a point on it; into the material makes the hole bigger.
        let offset = try XCTUnwrap(doc.appendStep(.offsetFace(node: holed, point: Point3(x: 13, y: 10, z: 5), normal: nil, distance: -1)))
        let volume = try await evaluate(doc, offset).volume
        XCTAssertEqual(volume, 4000 - .pi * 16 * 10, accuracy: 1e-2)
    }

    func testOffsetAFlatFaceIsPushPull() async throws {
        var doc = Document()
        let b = box(&doc)
        let offset = try XCTUnwrap(doc.appendStep(.offsetFace(node: b, point: Point3(x: 5, y: 5, z: 10), normal: z, distance: 4)))
        let volume = try await evaluate(doc, offset).volume
        XCTAssertEqual(volume, 1400, accuracy: 1e-6)
    }

    // MARK: Folders

    func testFoldersHideTheirBodiesAndSurviveEdits() throws {
        var doc = Document()
        let a = box(&doc), b = box(&doc, x: 20), c = box(&doc, x: 40)
        let f = doc.addFolder(name: "Fixings", containing: [a, b])
        XCTAssertEqual(doc.bodies(inFolder: f).map(\.base), [a, b])
        XCTAssertEqual(doc.bodies(inFolder: nil).map(\.base), [c])
        doc.setFolderHidden(true, f)
        XCTAssertEqual(doc.visibleBodies.map(\.base), [c])
        XCTAssertFalse(doc.bodies[0].isHidden, "its own eye stays open")
        // A step on a foldered body keeps it in the folder (folders key bases).
        doc.appendStep(.transform(node: a, matrix: .translation(dx: 1, dy: 0, dz: 0)))
        XCTAssertEqual(doc.bodies(inFolder: f).count, 2)
        // A copy goes in the same folder.
        doc.duplicateBody(head: doc.bodies[1].head)
        XCTAssertEqual(doc.bodies(inFolder: f).count, 3)
        doc.deleteBody(head: doc.bodies[1].head)
        XCTAssertEqual(doc.bodies(inFolder: f).count, 2, "a deleted body leaves the folder")
        doc.deleteFolder(f)
        XCTAssertEqual(doc.visibleBodies.count, 3, "deleting a folder keeps and shows its bodies")
        XCTAssertTrue(doc.bodyFolder.isEmpty)
    }

    func testFoldersAndViewsRoundTripAndOldFilesDecode() throws {
        var doc = Document()
        let a = box(&doc)
        doc.addFolder(name: "F", containing: [a])
        doc.savedViews.append(SavedView(name: "Front", target: .zero, azimuth: 1, elevation: 0.2, distance: 100,
                                        orthographic: true, section: SectionPlane(axis: 2, offset: 5)))
        XCTAssertEqual(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(doc)), doc)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
        for key in ["folders", "folderOrder", "bodyFolder", "savedViews"] { object[key] = nil }
        let old = try JSONDecoder().decode(Document.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(old.folders.isEmpty && old.savedViews.isEmpty)
    }

    func testSectionPlaneKeepsOneSide() {
        let s = SectionPlane(axis: 0, offset: 5)
        XCTAssertTrue(s.keeps(Point3(x: 4, y: 100, z: 0)))
        XCTAssertFalse(s.keeps(Point3(x: 6, y: 0, z: 0)))
        let flipped = SectionPlane(axis: 0, offset: 5, flipped: true)
        XCTAssertTrue(flipped.keeps(Point3(x: 6, y: 0, z: 0)))
        XCTAssertFalse(flipped.keeps(Point3(x: 4, y: 0, z: 0)))
    }

    // MARK: Sketch mirror

    func testMirrorSketchEntitiesAboutALine() throws {
        var s = Sketch(datum: BuiltInDatum.worldXY)
        let axisA = s.addPoint(Point2(x: 0, y: -10)), axisB = s.addPoint(Point2(x: 0, y: 10))
        let axis = s.addEntity(.line(p1: axisA, p2: axisB))
        let l = s.addEntity(.line(p1: s.addPoint(Point2(x: 2, y: 0)), p2: s.addPoint(Point2(x: 5, y: 3))))
        let arc = s.addEntity(.arc(center: s.addPoint(Point2(x: 4, y: 0)), radius: 2, startAngle: 0, endAngle: .pi / 2))
        let solved = try SketchSolver.solve(s)
        let copies = s.mirrorEntities([l, arc], solved: solved, aboutLineThrough: solved.points[axisA]!, solved.points[axisB]!)
        XCTAssertEqual(copies.count, 2)
        _ = axis
        let after = try SketchSolver.solve(s)
        guard case .line(let p1, let p2)? = s.entities[copies[0]] else { return XCTFail() }
        XCTAssertEqual(after.points[p1]!.x, -2, accuracy: 1e-9)
        XCTAssertEqual(after.points[p2]!.x, -5, accuracy: 1e-9)
        // The mirrored arc runs from straight up round to the left: 90 to 180 degrees.
        let start = try XCTUnwrap(after.arcAngles[copies[1]]?.start), end = try XCTUnwrap(after.arcAngles[copies[1]]?.end)
        XCTAssertEqual(SketchGeometry.ccwSweep(from: start, to: end), .pi / 2, accuracy: 1e-6)
        XCTAssertEqual(cos(start), 0, accuracy: 1e-6)
        XCTAssertEqual(cos(end), -1, accuracy: 1e-6)
    }
}

/// HANDOFF 6.4.2: a pattern's copies join in one boolean.
final class PatternOneBooleanTests: XCTestCase {
    func testOverlappingCopiesJoinIntoOneSolid() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let pattern = try XCTUnwrap(doc.appendStep(.pattern(node: box, pattern: .linear(direction: Vector3(x: 1, y: 0, z: 0), spacing: 8, count: 6))))
        let result = await Evaluator().evaluate(doc)
        let shape = try XCTUnwrap(result.shapes[pattern]).get()
        XCTAssertEqual(shape.volume, 5000, accuracy: 1e-6, "six overlapping boxes, one bar")
        XCTAssertEqual(shape.faceCount, 6, "unified: a plain bar")
        XCTAssertNil(result.diagnostics[pattern])
    }

    /// Copies that don't touch stay separate pieces of one result.
    func testSeparateCopies() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let pattern = try XCTUnwrap(doc.appendStep(.pattern(node: box, pattern: .linear(direction: Vector3(x: 1, y: 0, z: 0), spacing: 20, count: 4))))
        let result = await Evaluator().evaluate(doc)
        let shape = try XCTUnwrap(result.shapes[pattern]).get()
        XCTAssertEqual(shape.volume, 4000, accuracy: 1e-6)
        XCTAssertEqual(shape.faceCount, 24)
    }
}

/// HANDOFF 6.4.3 / 6.4.7: a failure says what OCCT found, not "IsDone() == false".
final class KernelFailureReportTests: XCTestCase {
    func testATooBigFilletSaysWhy() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        XCTAssertThrowsError(try box.filleted(edges: [0], radius: 20)) { error in
            let message = "\(error)"
            XCTAssertTrue(message.contains("the fillet failed:"), message)
            XCTAssertFalse(message.contains("IsDone()"), message)
        }
    }
}

/// HANDOFF 6.6.5: Split -- a body in two along a plane.
final class SplitBodyTests: XCTestCase {
    func testABoxSplitsIntoTwoBodies() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 40, y: 30, z: 20), datum: BuiltInDatum.worldXY))
        let other = try XCTUnwrap(doc.splitBody(head: box, origin: Point3(x: 10, y: 0, z: 0), normal: Vector3(x: 1, y: 0, z: 0)))
        XCTAssertEqual(doc.bodies.count, 2)
        let result = await Evaluator().evaluate(doc)
        let volumes = try doc.bodies.map { try XCTUnwrap(result.shapes[$0.head]).get().volume }.sorted()
        XCTAssertEqual(volumes[0], 10 * 30 * 20, accuracy: 1e-6)
        XCTAssertEqual(volumes[1], 30 * 30 * 20, accuracy: 1e-6)
        XCTAssertNotNil(doc.nodes[other])
    }

    func testAPlaneMissingTheBodyIsAnError() async throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let split = try XCTUnwrap(doc.appendStep(.split(node: box, origin: Point3(x: 50, y: 0, z: 0), normal: Vector3(x: 1, y: 0, z: 0))))
        let result = await Evaluator().evaluate(doc)
        XCTAssertThrowsError(try result.shapes[split]?.get())
    }

    func testSplitSurvivesTheDocumentRoundTrip() throws {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        doc.splitBody(head: box, origin: Point3(x: 5, y: 0, z: 0), normal: Vector3(x: 1, y: 0, z: 0))
        let decoded = try JSONDecoder().decode(Document.self, from: try JSONEncoder().encode(doc))
        XCTAssertEqual(decoded.bodies.count, 2)
    }
}

/// HANDOFF 6.6.7: holes -- through, blind, counterbored, countersunk.
final class HoleTests: XCTestCase {
    private let top = Point3(x: 20, y: 15, z: 20), up = Vector3(x: 0, y: 0, z: 1)

    private func drilledBox(_ spec: HoleSpec) async throws -> Shape {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 40, y: 30, z: 20), datum: BuiltInDatum.worldXY))
        let hole = try XCTUnwrap(doc.appendStep(.hole(node: box, point: top, normal: up, spec: spec)))
        return try await Evaluator().evaluate(doc, node: hole)
    }

    func testAThroughHole() async throws {
        let shape = try await drilledBox(HoleSpec(diameter: 4))
        XCTAssertEqual(shape.volume, 24000 - Double.pi * 4 * 20, accuracy: 1e-3)
    }

    func testABlindHole() async throws {
        let shape = try await drilledBox(HoleSpec(diameter: 4, depth: 5))
        XCTAssertEqual(shape.volume, 24000 - Double.pi * 4 * 5, accuracy: 1e-3)
    }

    func testAnM3Counterbore() async throws {
        let spec = try XCTUnwrap(HoleSpec.metric("M3", head: .counterbore))
        let shape = try await drilledBox(spec)
        let hole = Double.pi * 1.7 * 1.7 * 20, bore = Double.pi * (9 - 1.7 * 1.7) * 3.3
        XCTAssertEqual(shape.volume, 24000 - hole - bore, accuracy: 1e-3)
    }

    func testAnM3Countersink() async throws {
        let spec = try XCTUnwrap(HoleSpec.metric("M3", head: .countersink))
        let shape = try await drilledBox(spec)
        // A 90 degree sink from 6.3 to 3.4 across: (6.3 - 3.4) / 2 deep.
        let h = (6.3 - 3.4) / 2, R = 3.15, r = 1.7
        let cone = Double.pi * h / 3 * (R * R + R * r + r * r)
        let expected = 24000 - Double.pi * r * r * (20 - h) - cone
        XCTAssertEqual(shape.volume, expected, accuracy: 1e-2)
    }

    func testAHeadNarrowerThanTheHoleIsAnError() async throws {
        do {
            _ = try await drilledBox(HoleSpec(diameter: 6, head: .counterbore, headDiameter: 4, headDepth: 2))
            XCTFail("should fail")
        } catch {}
    }
}
