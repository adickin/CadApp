// KernelBridge.h -- plain C, importable by Swift with zero friction.
//
// Per cad-app-design.md SS4.3: a hand-written C API is the boundary between
// Swift and OCCT. Opaque pointers only, ownership explicitly transferred,
// no C++ types here. The implementation (KernelBridge.mm) is Objective-C++
// and does the real work against OCCT's C++ API.
//
// Phase 2 (ROADMAP.md): full Operation enum, JunctionRef/EdgeFilter
// resolution (cad-app-design.md SS3.4) against real OCCT topology. Every
// edge-selection function below (k_classify_edge_convexity,
// k_edges_parallel_to, k_nearest_edge_to_point, k_tangent_chain_from) and
// every edge-consuming function (k_fillet_edges, k_chamfer_edges) enumerate
// a shape's edges the same deterministic way (TopExp_Explorer order), so an
// index returned by one is a valid input to another for the same KShape.

#ifndef CADAPP_KERNEL_BRIDGE_H
#define CADAPP_KERNEL_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opaque handle to a TopoDS_Shape. Never touches Swift's memory layout.
typedef struct KShape KShape;

/// Every kernel call is a fallible transaction (cad-app-design.md SS4.4):
/// run the operation, check IsDone(), run BRepCheck_Analyzer, and report
/// success/failure through this rather than throwing across the bridge.
typedef struct {
    bool ok;
    char errorMessage[256];
} KResult;

/// Flat triangle mesh for the Metal renderer. `faceIds[i]` is the face index
/// (see k_tessellate's doc comment) that vertex `i` belongs to -- OCCT never
/// shares triangulation nodes across two different TopoDS_Faces, so a
/// per-vertex face id is exactly a per-triangle face id (all 3 vertices of a
/// triangle always carry the same value), which is what the renderer's
/// ID-buffer picking pass (cad-app-design.md SS6.2) wants. Populated by
/// k_tessellate, released by k_free_mesh.
typedef struct {
    float* vertices;       // xyz, tightly packed: 3 floats per vertex
    uint32_t vertexCount;
    uint32_t* indices;     // 3 indices per triangle
    uint32_t indexCount;
    uint32_t* faceIds;     // one per vertex, parallel to `vertices`
    float* normals;        // xyz per vertex, unit, outward (U13: smooth shading)
} KMeshOut;

/// Edge polylines pulled from the face triangulation (cad-app-design.md
/// SS6.1: "rendering edges as triangle boundaries produces staircased lines
/// ... the single biggest visual-quality lever"), for wide-line edge
/// rendering and edge-ID picking. All polylines are concatenated into one
/// `points` buffer; polyline `i` occupies points
/// [polylineStart[i], polylineStart[i] + polylineLength[i]) and belongs to
/// edge index polylineEdgeIndex[i] (same enumeration as every other
/// edge-indexed function in this header). Populated by k_edge_polylines,
/// released by k_free_edge_polylines.
typedef struct {
    float* points;               // xyz, tightly packed
    uint32_t pointCount;
    uint32_t* polylineStart;     // index into points[]/3, not floats
    uint32_t* polylineLength;    // point count of polyline i
    uint32_t* polylineEdgeIndex; // owning edge index of polyline i
    uint32_t polylineCount;
} KEdgePolylinesOut;

/// A list of edge indices (see the enumeration-order note above). Populated
/// by the k_* edge-selection functions, released by k_free_index_list.
typedef struct {
    uint32_t* indices;
    uint32_t count;
} KIndexList;

typedef enum {
    K_BOOLEAN_UNION = 0,
    K_BOOLEAN_SUBTRACT = 1,
    K_BOOLEAN_INTERSECT = 2,
} KBooleanOp;

/// Creates a box with one corner at the origin. Never fails.
KShape* k_make_box(double dx, double dy, double dz);

/// Creates a cylinder with its base centered at (baseX,baseY,baseZ) and its
/// axis along (axisX,axisY,axisZ) (need not be unit length). Never fails for
/// a nonzero axis and positive radius/height.
/// A cone (or truncated cone) from `baseRadius` at the base to `topRadius`
/// `height` along the axis (HANDOFF 6.6.7: countersinks). Null on failure.
KShape* k_make_cone(double baseX, double baseY, double baseZ, double axisX, double axisY, double axisZ,
                     double baseRadius, double topRadius, double height);

KShape* k_make_cylinder(double baseX, double baseY, double baseZ,
                         double axisX, double axisY, double axisZ,
                         double radius, double height);

/// Applies a general affine transform (row-major 4x4, 16 doubles: row r,
/// col c at matrix[r*4+c], last row conventionally [0,0,0,1]) to `shape`.
/// General (not just rigid) per cad-app-design.md SS3.3's `Matrix4` --
/// implemented via BRepBuilderAPI_GTransform, so it also backs box/cylinder
/// datum placement rather than needing a separate bespoke placement path.
KResult k_transform_shape(const KShape* shape, const double matrix[16], KShape** outShape);

/// Combines `target` and `tool` with the given boolean op. Per
/// cad-app-design.md SS4.4 step 4, always runs ShapeUpgrade_UnifySameDomain
/// on the result before returning -- skipping it is the most common root
/// cause of a fillet that "worked yesterday."
///
/// `fuzzyValue` (mm) is passed to BRepAlgoAPI_BooleanOperation::SetFuzzyValue
/// when > 0 -- cad-app-design.md SS8.1's "fuzzy retry ladder": pass 0 for a
/// normal-tolerance attempt, then escalate (1e-6 -> 1e-5 -> 1e-4) on failure.
/// On failure, `outShape`'s KResult.errorMessage is augmented with a
/// heuristic, hedged diagnosis (SS8.1: "faces are nearly touching") when
/// BRepExtrema_DistShapeShape finds the operands nearly, but not exactly,
/// coincident.
///
/// `outSectionEdges` (may be NULL if the caller doesn't need it) is always
/// populated with the indices, into the *result* shape's own edge
/// enumeration, of edges BRepAlgoAPI_BooleanOperation reports as generated
/// by the intersection of target and tool -- this is JunctionRef.between's
/// "edges shared between the boundaries of nodes A and B"
/// (cad-app-design.md SS3.4). Release with k_free_index_list.
KResult k_boolean(const KShape* target, const KShape* tool, KBooleanOp op, double fuzzyValue, bool explainNearTouching,
                   KShape** outShape, KIndexList* outSectionEdges);

/// `op` on `target` with all of `tools` in one boolean (one unify, one
/// check): a pattern's copies (HANDOFF 6.4.2). `explainNearTouching` adds
/// the near-touching hint to a failure -- costly, so only on the last retry.
KResult k_boolean_many(const KShape* target, const KShape* const* tools, uint32_t toolCount, KBooleanOp op,
                       double fuzzyValue, bool explainNearTouching, KShape** outShape);

/// Number of edges in `shape`, in the same enumeration order every other
/// edge-indexed function here uses. Lets the Swift side build "every edge"
/// (EdgeFilter.all) without a dedicated bridge case for it.
uint32_t k_edge_count(const KShape* shape);

/// Classifies every edge of `shape` as convex or concave (dihedral angle
/// between its two adjacent faces) into outConvex/outConcave. Edges with
/// other than exactly two adjacent faces (e.g. a free/non-manifold edge)
/// are omitted from both lists. Release both with k_free_index_list.
KResult k_classify_edge_convexity(const KShape* shape, KIndexList* outConvex, KIndexList* outConcave);

/// Edges of `shape` whose tangent direction is parallel (within
/// `angleToleranceDegrees`) to (dx,dy,dz). Release with k_free_index_list.
KResult k_edges_parallel_to(const KShape* shape, double dx, double dy, double dz,
                             double angleToleranceDegrees, KIndexList* out);

/// The index of the edge of `shape` nearest to (px,py,pz) -- the resolution
/// step behind JunctionRef.nearPoint (cad-app-design.md SS3.4: "we record
/// the 3D point they tapped... on re-evaluation we find the nearest edge to
/// that point").
KResult k_nearest_edge_to_point(const KShape* shape, double px, double py, double pz,
                                 uint32_t* outIndex);

/// The same, with how far (mm) the point is from that edge -- what lets a
/// fillet tell "the edge I picked, moved a little" from "it's gone".
KResult k_nearest_edge_to_point_distance(const KShape* shape, double px, double py, double pz,
                                          uint32_t* outIndex, double* outDistance);

/// The point halfway along edge `edgeIndex` by arc length, on the true curve
/// (not its tessellation) -- an edge's name in a selection, the same at any
/// mesh density.
KResult k_edge_midpoint(const KShape* shape, uint32_t edgeIndex, double outPoint[3]);

/// Walks outward from edge `seedIndex`, following tangent-continuous (G1,
/// within angleToleranceDegrees at the shared vertex) neighboring edges.
/// Includes the seed itself. Release with k_free_index_list.
KResult k_tangent_chain_from(const KShape* shape, uint32_t seedIndex,
                              double angleToleranceDegrees, KIndexList* out);

/// Fillets the given edges of `shape` at `radius`. On success, `*outShape`
/// is a newly allocated KShape the caller owns; `shape` is left untouched.
/// On failure, KResult.errorMessage is augmented with a heuristic, hedged
/// diagnosis (cad-app-design.md SS8.1) -- "radius may be too large" when it's
/// >= half the length of an edge adjacent to one being filleted, "corner
/// blends... not well supported" when >=3 of the requested edges converge at
/// one vertex. OCCT never explains a fillet failure itself, so this is a
/// guess, not a certainty.
KResult k_fillet_edges(const KShape* shape, const uint32_t* edgeIndices, uint32_t edgeCount,
                        double radius, KShape** outShape);

/// Chamfers the given edges of `shape`. If `hasAngle` is false, a symmetric
/// `distance` chamfer is used; if true, a distance+angle chamfer measured
/// from one of the edge's two adjacent faces (chosen internally -- v1 has no
/// UI for picking which face the angle is measured from). Failure diagnosis
/// matches k_fillet_edges (`distance` standing in for `radius`).
KResult k_chamfer_edges(const KShape* shape, const uint32_t* edgeIndices, uint32_t edgeCount,
                         double distance, bool hasAngle, double angleDegrees, KShape** outShape);

/// Highest tolerance (mm) carried by any vertex/edge/face in `shape` --
/// cad-app-design.md SS8.2's tolerance-inflation tracking. Returns 0.0 for a
/// null shape or if the walk itself throws (never fails via KResult -- a
/// tolerance query has no meaningful "there is no answer" case worth
/// surfacing as an error).
double k_max_tolerance(const KShape* shape);

/// Runs ShapeFix_Shape opportunistically (cad-app-design.md SS8.2: "run
/// ShapeFix_Shape opportunistically to tighten") and returns the result as a
/// new KShape; `shape` is left untouched.
KResult k_fix_shape(const KShape* shape, KShape** outShape);

/// Frees the buffers inside a KIndexList previously filled by one of the
/// functions above. Does not free `list` itself -- caller-owned, matching
/// k_free_mesh's convention.
void k_free_index_list(KIndexList* list);

/// Tessellates `shape` at the given linear deflection (mm) into `out`. Faces
/// are enumerated the same deterministic way (TopExp::MapShapes) as edges
/// are elsewhere in this header, so `out->faceIds` values are stable face
/// indices for a given KShape. `out` must be released with k_free_mesh when
/// no longer needed.
KResult k_tessellate(const KShape* shape, double deflection, KMeshOut* out);

/// Frees the buffers inside a KMeshOut previously filled by k_tessellate.
/// Does not free `out` itself -- it's caller-owned (typically stack or
/// Swift-struct storage).
void k_free_mesh(KMeshOut* out);

/// Pulls edge polylines for `shape` at the given linear deflection (mm) --
/// see KEdgePolylinesOut's doc comment. Meshes `shape` itself if it isn't
/// already triangulated at this deflection (same as k_tessellate; call
/// either first, in either order). `out` must be released with
/// k_free_edge_polylines when no longer needed.
KResult k_edge_polylines(const KShape* shape, double deflection, KEdgePolylinesOut* out);

/// Frees the buffers inside a KEdgePolylinesOut previously filled by
/// k_edge_polylines. Does not free `out` itself.
void k_free_edge_polylines(KEdgePolylinesOut* out);

/// ROADMAP.md Phase 4: turns a *solved* sketch profile (already-resolved 2D
/// positions from SketchSolver, in the sketch's own local plane, z
/// implicitly 0) into a planar OCCT face -- the bridge between the
/// kernel-independent Sketch/planegcs layer (SS5) and the kernel layer
/// (SS4). Placement onto the sketch's actual `Datum` happens afterward via
/// k_transform_shape, same as box/cylinder (Evaluator.swift's
/// `.placement(origin:datum:)`), not here.
typedef enum {
    K_PROFILE_LINE = 0,
    K_PROFILE_ARC = 1,
    K_PROFILE_CIRCLE = 2,
} KProfileSegmentKind;

typedef struct {
    KProfileSegmentKind kind;
    double p1x, p1y; // LINE only: start point
    double p2x, p2y; // LINE only: end point
    double centerX, centerY; // ARC/CIRCLE only: center
    double radius;           // ARC/CIRCLE only
    double startAngle, endAngle; // ARC only, radians, CCW from local +X -- same convention as planegcs's GCS::Arc
    bool reversed;                // ARC only: traverse endAngle->startAngle (same physical arc, opposite wire direction)
} KProfileSegment;

/// Builds a planar face from a closed profile: either a sequence of
/// K_PROFILE_LINE/K_PROFILE_ARC segments forming one closed,
/// non-self-intersecting loop (consecutive segments must share endpoints),
/// or a single K_PROFILE_CIRCLE segment on its own. Fails (via KResult) for
/// an open or self-intersecting profile, same as any other fallible
/// transaction (cad-app-design.md SS4.4).
KResult k_make_face_from_profile(const KProfileSegment* segments, uint32_t count, KShape** outFace);

/// ROADMAP.md U13 (sketch text): one piece of an outline in the z = 0
/// plane -- a line (2 points), a quadratic (3) or cubic (4) Bézier, its
/// points as x, y pairs in `p`.
typedef enum { K_CURVE_LINE = 0, K_CURVE_QUAD = 1, K_CURVE_CUBIC = 2 } KCurveKind;
typedef struct {
    KCurveKind kind;
    double p[8];
} KCurveSegment;

/// Planar faces in z = 0 from closed loops of exact lines and Bézier curves,
/// holes allowed -- what glyph outlines need ("O", "A", "8"). The loops take
/// `loopSegmentCounts[i]` consecutive segments each (end to end, the last
/// ending where the first starts); the faces take `loopsPerFace[f]`
/// consecutive loops each, the first its outline and the rest its holes.
/// Loop orientation doesn't matter. One face comes back as a face, several
/// as a compound (one extrude makes the whole word).
KResult k_make_faces_from_curves(const KCurveSegment* segments, const uint32_t* loopSegmentCounts, uint32_t loopCount,
                                 const uint32_t* loopsPerFace, uint32_t faceCount, KShape** outShape);

/// Extrudes a planar face along (dx,dy,dz).
KResult k_extrude_face(const KShape* face, double dx, double dy, double dz, KShape** outShape);

/// Revolves a planar face about the axis through (axisOx,axisOy,axisOz)
/// along direction (axisDx,axisDy,axisDz) by angleDegrees.
KResult k_revolve_face(const KShape* face,
                        double axisOx, double axisOy, double axisOz,
                        double axisDx, double axisDy, double axisDz,
                        double angleDegrees, KShape** outShape);

/// A planar face's plane, resolved from a face index or a fuzzy point
/// reference (ROADMAP.md Phase 6b: sketching on an extruded surface).
/// `origin` is the face's own centre of mass -- a point guaranteed to lie on
/// the plane, and the natural thing to store as the fuzzy reference for
/// re-resolving the same face later. `normal` is the *outward* unit normal
/// (the face's TopAbs_Orientation already folded in), so extruding a sketch
/// along local +Z adds material and along -Z cuts into the body.
///
/// Only the plane is reported, not an in-plane X axis: OCCT's own
/// gp_Pln::XDirection comes from the surface's parametrization, which is not
/// stable across a rebuild that re-creates the face. The Swift side derives
/// the in-plane axes deterministically from `normal` instead (see
/// `Datum.init(origin:normal:)`).
typedef struct {
    uint32_t faceIndex;   // same enumeration k_tessellate's faceIds use
    double originX, originY, originZ;
    double normalX, normalY, normalZ;
} KFacePlane;

/// Number of faces in `shape`, in the same enumeration order k_tessellate's
/// `faceIds` and k_face_plane's `faceIndex` use.
uint32_t k_face_count(const KShape* shape);

/// The plane of face `faceIndex` of `shape`. Fails if the index is out of
/// range or the face isn't planar -- a sketch needs a flat plane to sit on,
/// and silently substituting some tangent plane of a cylinder would place
/// the sketch somewhere the user never pointed at.
KResult k_face_plane(const KShape* shape, uint32_t faceIndex, KFacePlane* outPlane);

/// The *planar* face of `shape` nearest to (px,py,pz) whose outward normal
/// is within `angleToleranceDegrees` of (nx,ny,nz) -- the resolution step
/// behind a sketch placed on a face (`SketchPlaneRef.face`), and the same
/// fuzzy-reference mechanism k_nearest_edge_to_point implements for edges
/// (cad-app-design.md SS3.4).
///
/// Two filters, both load-bearing:
///
/// - Non-planar faces are excluded from the search rather than rejected once
///   picked, so a curved wall passing closer to the stored point than the
///   flat face it came from can never steal the reference.
/// - The normal filter is what makes the reference survive the base body
///   being *resized*, which is the whole reason it's fuzzy. Nearest-by-
///   distance alone is degenerate: the centroid of a 20mm-tall box's top face
///   is 15mm from the top face of the same box grown to 35mm -- and exactly
///   15mm from two of its side faces as well. Which face won that tie decided
///   whether a boss stayed on top or jumped onto the side. A face's direction
///   barely moves under the edits a face reference has to survive, so
///   agreeing on direction first and distance second is stable where distance
///   alone is not.
///
/// Fails if no planar face faces the right way -- the honest answer when the
/// body has genuinely been reoriented out from under the sketch, and better
/// than silently seating it on some unrelated face.
KResult k_planar_face_at_point(const KShape* shape, double px, double py, double pz,
                                double nx, double ny, double nz,
                                double angleToleranceDegrees, KFacePlane* outPlane);

/// ROADMAP.md Phases U1/U5/U6 -- face queries, whole-shape properties, and
/// compounds.

/// Face `faceIndex` of `shape` as a standalone face shape (a copy of the
/// face's geometry and boundary), e.g. to extrude it for a push/pull.
KResult k_extract_face(const KShape* shape, uint32_t faceIndex, KShape** outFace);

/// Centre of mass of face `faceIndex`, planar or not -- what a selection of a
/// curved face is remembered by. `outPoint` is xyz.
KResult k_face_centroid(const KShape* shape, uint32_t faceIndex, double outPoint[3]);

/// A point inside face `faceIndex` of `shape` -- on the face, not in a hole
/// in it (a face's centre of mass can be: a plate's top round a pocket).
/// What a selected face is remembered by. `outPoint` is xyz.
KResult k_point_in_face(const KShape* shape, uint32_t faceIndex, double outPoint[3]);

/// The curved (non-planar) face of `shape` nearest the point, by true
/// distance to the face -- not to its centre of mass, which a pipe's inner
/// and outer walls share.
KResult k_curved_face_at_point(const KShape* shape, double px, double py, double pz, uint32_t* outIndex);

/// Volume of `shape` (mm^3). 0 for a shape with no solid.
double k_volume(const KShape* shape);

/// Axis-aligned bounding box: xmin, ymin, zmin, xmax, ymax, zmax.
/// HANDOFF 6.6.4: volume (mm^3), surface area (mm^2) and centre of mass.
KResult k_mass_properties(const KShape* shape, double* outVolume, double* outArea, double outCentre[3]);

/// HANDOFF 6.6.4: the least distance between two shapes (0 when they touch
/// or overlap) and the nearest points on each.
KResult k_min_distance(const KShape* a, const KShape* b, double* outDistance, double outPointA[3], double outPointB[3]);

KResult k_bounding_box(const KShape* shape, double outBox[6]);

/// A compound holding every shape in `shapes` (each copied by reference, as
/// OCCT shares topology) -- what exporting several bodies writes out.
/// A deep copy of `shape` (geometry copied, no triangulation): same topology
/// in the same order, so face and edge indices match the original. Meshing
/// the copy leaves the original untouched -- what lets the App tessellate on
/// a background thread while the main thread queries the original.
KResult k_copy_shape(const KShape* shape, KShape** outShape);

KResult k_make_compound(const KShape* const* shapes, uint32_t count, KShape** outShape);

/// ROADMAP.md Phase U11 spike (cad-app-design.md SS11: MakeThickSolid is
/// fragile): hollows `shape` to walls `thickness` thick (positive: the
/// walls grow inward from the outer skin), opening the faces listed in
/// `openFaces` (indices as k_face_count enumerates them). Validated by
/// BRepCheck_Analyzer -- a shell that comes back but isn't a valid solid
/// fails, rather than corrupting everything built on it.
KResult k_shell(const KShape* shape, const uint32_t* openFaces, uint32_t openCount, double thickness, KShape** outShape);

/// ROADMAP.md Phase U11: the solid between face `faceIndex` and the same
/// face offset `distance` along its outward normal (negative: into the
/// material), side walls joining their edges -- BRepOffset_MakeSimpleOffset
/// with its solid flag. Unioned with or cut from the body it offsets that
/// face; for a flat face it is push/pull's prism, for a curved face (a hole,
/// a fillet) it follows the surface.
KResult k_thicken_face(const KShape* shape, uint32_t faceIndex, double distance, KShape** outShape);

/// ROADMAP.md Phase U11: the outward unit normal of face `faceIndex` at the
/// point of it nearest (px,py,pz) -- flat or curved. `outNormal` is xyz.
KResult k_face_normal_at(const KShape* shape, uint32_t faceIndex, double px, double py, double pz, double outNormal[3]);

/// ROADMAP.md Phase U12: the axis of edge `edgeIndex` -- a straight edge's
/// line (origin at its start, along it), or a circle's or arc's centre and
/// the normal of its plane. Fails for any other curve.
KResult k_edge_axis(const KShape* shape, uint32_t edgeIndex, double outOrigin[3], double outDirection[3]);

/// ROADMAP.md Phase U12: the axis of a round face `faceIndex` -- a cylinder,
/// cone, sphere (through its centre, along its own axis) or torus. Fails for
/// a flat or free-form face.
KResult k_face_axis(const KShape* shape, uint32_t faceIndex, double outOrigin[3], double outDirection[3]);

/// ROADMAP.md Phase U12 (UI design doc SS6, Replace Face): what moving flat
/// face `faceIndex` of `shape` onto a target surface adds and removes. The
/// target is face `targetFaceIndex` of `target` (its surface extended, so it
/// needn't cover the moved face), or -- `target` NULL -- the plane through
/// (ox,oy,oz) square to (nx,ny,nz). The face is swept both ways along its
/// normal and split by the target; the pieces between the face and the
/// target come back as `outAdd` (beyond the face: material to join) and
/// `outRemove` (inside it: material to cut), each NULL when there's none.
/// Fails when the target is square to the face or never meets its sweep.
KResult k_replace_face_tools(const KShape* shape, uint32_t faceIndex,
                             const KShape* target, uint32_t targetFaceIndex,
                             double ox, double oy, double oz, double nx, double ny, double nz,
                             KShape** outAdd, KShape** outRemove);

/// ROADMAP.md Phase U12 (UI design doc SS8, section view): the true cut
/// faces of `shape` on the plane through (ox,oy,oz) square to (nx,ny,nz) --
/// the solid's material in that plane, as faces. `outFaces` is NULL when the
/// plane misses the shape.
KResult k_section_faces(const KShape* shape, double ox, double oy, double oz, double nx, double ny, double nz,
                        KShape** outFaces);

/// Writes `shape` to `path` as STEP AP242. cad-app-design.md SS9: this is a
/// dumb solid (exact geometry, no feature history) -- expected and correct.
KResult k_export_step(const KShape* shape, const char* path);

/// HANDOFF 6.4.8: each of `shapes` as a part named `names[i]` (UTF-8), all
/// in colour (red, green, blue: 0-1, sRGB), written as AP242 in millimetres
/// through an XCAF document.
KResult k_export_step_parts(const KShape* const* shapes, const char* const* names, uint32_t count,
                            double red, double green, double blue, const char* path);

/// Writes `shape` to `path` as binary STL, tessellated at `deflection` (mm).
KResult k_export_stl(const KShape* shape, double deflection, const char* path);

/// Releases a KShape returned by any k_make_*/k_transform_shape/k_boolean/
/// k_fillet_edges/k_chamfer_edges. Safe to call with NULL.
void k_release_shape(KShape* shape);

#ifdef __cplusplus
}
#endif

#endif // CADAPP_KERNEL_BRIDGE_H
