// SketchBridge.h -- plain C, importable by Swift with zero friction. Same
// conventions as ../../COCCTBridge/include/KernelBridge.h (cad-app-design.md
// SS4.3): opaque handle, KResult fallible-transaction struct, no C++ types
// here. The implementation (SketchBridge.mm) is Objective-C++ and does the
// real work against planegcs's GCS::System (SS5.2).
//
// ROADMAP.md Phase 4: entities (line/circle/arc; rectangle is a Swift-side
// construction helper that emits 4 lines, not a bridge concept) and the
// SS5.3 v1 constraint set (coincident, horizontal, vertical, parallel,
// perpendicular, tangent, equal, concentric, distance, angle, radius).
// Concentric has no dedicated planegcs constraint class -- it's just a
// coincident constraint on the two centers, so it isn't a separate function
// here; the Swift side calls k_sketch_add_constraint_coincident with two
// K_POINT_CIRCLE_CENTER/K_POINT_ARC_CENTER refs.
//
// Point identity: every coordinate pair a sketch entity needs (a free point,
// or a line/circle/arc's own point members) is addressed by a KPointRef
// rather than a raw index, so constraints and entity constructors can share
// the exact same underlying planegcs parameter -- e.g. two lines built with
// the same KPointRef for their shared corner are automatically coincident,
// no constraint required, mirroring how CadKernel's Sketch model shares a
// single SketchPointID across entities.

#ifndef CADAPP_SKETCH_BRIDGE_H
#define CADAPP_SKETCH_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opaque handle to a planegcs GCS::System plus this bridge's own backing
/// storage for entities/params. Never touches Swift's memory layout.
typedef struct KSketchSystem KSketchSystem;

/// Same fallible-transaction convention as KernelBridge.h's KResult.
typedef struct {
    bool ok;
    char errorMessage[256];
} KSketchResult;

typedef enum {
    K_POINT_FREE = 0,          // index into the free-point list (k_sketch_add_point)
    K_POINT_LINE_P1 = 1,       // index = line index
    K_POINT_LINE_P2 = 2,       // index = line index
    K_POINT_CIRCLE_CENTER = 3, // index = circle index
    K_POINT_ARC_CENTER = 4,    // index = arc index
    K_POINT_ARC_START = 5,     // index = arc index -- driven by ArcRules, not independently free
    K_POINT_ARC_END = 6,       // index = arc index -- driven by ArcRules, not independently free
} KPointRefKind;

typedef struct {
    KPointRefKind kind;
    uint32_t index;
} KPointRef;

/// Circles and arcs both carry a `rad` param (Arc inherits Circle in
/// planegcs) -- constraints that operate on "a radius-bearing entity"
/// (equal-radius, radius) take one of these instead of two overloaded
/// function families.
typedef enum {
    K_RADIUS_ENTITY_CIRCLE = 0,
    K_RADIUS_ENTITY_ARC = 1,
} KRadiusEntityKind;

typedef struct {
    KRadiusEntityKind kind;
    uint32_t index;
} KRadiusEntityRef;

/// planegcs's own GCS::SolveStatus (GCS.h), surfaced as-is rather than
/// folded into KSketchResult.ok -- "converged but redundant" is a real,
/// distinct outcome the caller needs to see, not just success/failure.
typedef enum {
    K_SKETCH_SOLVE_SUCCESS = 0,
    K_SKETCH_SOLVE_CONVERGED = 1,
    K_SKETCH_SOLVE_FAILED = 2,
    K_SKETCH_SOLVE_SUCCESSFUL_SOLUTION_INVALID = 3,
} KSketchSolveStatus;

KSketchSystem* k_sketch_create(void);
void k_sketch_release(KSketchSystem* sys);

/// Registers a free (x, y) coordinate pair as two new solver unknowns.
/// Never fails.
uint32_t k_sketch_add_point(KSketchSystem* sys, double x, double y);

/// Builds a line from two point references. If p1 and p2 resolve to the
/// same underlying param pair (e.g. both K_POINT_FREE at the same index, or
/// one line's endpoint reused as another's), the two lines share that
/// coordinate exactly -- no coincident constraint needed.
KSketchResult k_sketch_add_line(KSketchSystem* sys, KPointRef p1, KPointRef p2, uint32_t* outIndex);

/// Builds a circle: `center` (by reference, same sharing rule as lines) plus
/// a fresh radius unknown seeded at `radius`.
KSketchResult k_sketch_add_circle(KSketchSystem* sys, KPointRef center, double radius, uint32_t* outIndex);

/// Builds an arc: center (by reference) plus fresh radius/startAngle/
/// endAngle unknowns, and fresh start/end point unknowns seeded from
/// center+radius+angle and tied to them via planegcs's own ArcRules
/// constraint (GCS::System::addConstraintArcRules) -- added automatically,
/// not a separate call, since an arc without it isn't geometrically
/// meaningful. Angles in radians.
KSketchResult k_sketch_add_arc(KSketchSystem* sys, KPointRef center, double radius,
                                double startAngle, double endAngle, uint32_t* outIndex);

KSketchResult k_sketch_add_constraint_coincident(KSketchSystem* sys, KPointRef p1, KPointRef p2);
/// ROADMAP.md U13 round 4: p1 and p2 mirror each other through `center` --
/// what puts a rectangle's middle (its diagonal's) on a circle's centre.
KSketchResult k_sketch_add_constraint_symmetric(KSketchSystem* sys, KPointRef p1, KPointRef p2, KPointRef center);
KSketchResult k_sketch_add_constraint_horizontal(KSketchSystem* sys, uint32_t lineIndex);
/// Two points at the same y (side by side) / the same x (one above the other).
KSketchResult k_sketch_add_constraint_points_horizontal(KSketchSystem* sys, KPointRef p1, KPointRef p2);
KSketchResult k_sketch_add_constraint_points_vertical(KSketchSystem* sys, KPointRef p1, KPointRef p2);
KSketchResult k_sketch_add_constraint_vertical(KSketchSystem* sys, uint32_t lineIndex);
KSketchResult k_sketch_add_constraint_parallel(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index);
KSketchResult k_sketch_add_constraint_perpendicular(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index);

/// Line-tangent-to-arc and arc-tangent-to-arc -- the two cases sketch
/// inference (SS5.4: "arc endpoint meeting a line") actually produces. A
/// circle variant isn't exposed in v1 since inference only fires on strokes
/// meeting at a shared endpoint, which circles (no endpoints) never do.
KSketchResult k_sketch_add_constraint_tangent_line_arc(KSketchSystem* sys, uint32_t lineIndex, uint32_t arcIndex);
KSketchResult k_sketch_add_constraint_tangent_arc_arc(KSketchSystem* sys, uint32_t arc1Index, uint32_t arc2Index);

/// ROADMAP.md Phase U4: tangency with full circles (the solver had it, the
/// bridge only exposed arcs), and a point's distance from a line -- what a
/// dimension between two parallel lines drives.
KSketchResult k_sketch_add_constraint_tangent_line_circle(KSketchSystem* sys, uint32_t lineIndex, uint32_t circleIndex);
KSketchResult k_sketch_add_constraint_tangent_circle_circle(KSketchSystem* sys, uint32_t circle1Index, uint32_t circle2Index);
KSketchResult k_sketch_add_constraint_tangent_circle_arc(KSketchSystem* sys, uint32_t circleIndex, uint32_t arcIndex);
KSketchResult k_sketch_add_constraint_point_line_distance(KSketchSystem* sys, KPointRef p, uint32_t lineIndex, double distance);

KSketchResult k_sketch_add_constraint_equal_length(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index);
KSketchResult k_sketch_add_constraint_equal_radius(KSketchSystem* sys, KRadiusEntityRef a, KRadiusEntityRef b);
KSketchResult k_sketch_add_constraint_distance(KSketchSystem* sys, KPointRef p1, KPointRef p2, double distance);
KSketchResult k_sketch_add_constraint_angle(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index, double angleRadians);
KSketchResult k_sketch_add_constraint_radius(KSketchSystem* sys, KRadiusEntityRef entity, double radius);

/// ROADMAP.md Phase U9: holds a point at (x, y) -- projected geometry, which
/// must not move when the rest of the sketch solves.
KSketchResult k_sketch_add_constraint_fixed(KSketchSystem* sys, KPointRef p, double x, double y);

/// HANDOFF 6.3: pulls a point toward (x, y) while it's dragged -- as a
/// lower-priority (negative-tag) pair of constraints, which planegcs solves
/// in its auxiliary subsystem after the real ones: the point follows the
/// finger as far as the sketch's own constraints let it, and everything
/// joined to it follows along.
KSketchResult k_sketch_add_drag_target(KSketchSystem* sys, KPointRef p, double x, double y);

/// ROADMAP.md Phase U9: holds a point on a line (unbounded), circle or arc's
/// circle -- a trimmed end stays on the curve that cut it.
typedef enum {
    K_ON_LINE = 0,
    K_ON_CIRCLE = 1,
    K_ON_ARC = 2,
} KOnEntityKind;
KSketchResult k_sketch_add_constraint_point_on(KSketchSystem* sys, KPointRef p, KOnEntityKind kind, uint32_t index);

/// Runs GCS::System::declareUnknowns/initSolution/solve/applySolution in
/// sequence (GCS.h SS -- solve() alone doesn't write results back through
/// the original param pointers; applySolution() is a required separate
/// step). Call once, after every entity/constraint has been added.
/// `outStatus` is a KSketchSolveStatus; `outDOF` planegcs's own
/// dofsNumber() (remaining degrees of freedom, -1 if unavailable).
/// KSketchResult.ok reflects only whether the call ran without a C++
/// exception -- check outStatus for the actual solve outcome.
KSketchResult k_sketch_solve(KSketchSystem* sys, bool isFine, int* outDOF, KSketchSolveStatus* outStatus);

/// HANDOFF 6.4.4: constraints added after this carry `tag` (the caller's
/// ordinal + 1); 0 is untagged.
void k_sketch_set_tag(KSketchSystem* sys, int tag);

/// After a solve: the tags of the constraints planegcs found conflicting
/// (can't all hold) / redundant (implied by the rest). Writes up to
/// `capacity` into `outTags`; returns how many there are.
uint32_t k_sketch_conflicting(KSketchSystem* sys, int* outTags, uint32_t capacity);
uint32_t k_sketch_redundant(KSketchSystem* sys, int* outTags, uint32_t capacity);
/// Tags 1...maxTag whose constraints the applied solution leaves off by more
/// than `tolerance` -- after a "Converged" solve (the error minimised, not
/// zeroed), the constraints that don't hold.
uint32_t k_sketch_unmet(KSketchSystem* sys, int maxTag, double tolerance, int* outTags, uint32_t capacity);

/// Reads back a point's current (post-solve, or initial pre-solve) position.
KSketchResult k_sketch_point_position(KSketchSystem* sys, KPointRef point, double* outX, double* outY);

/// Reads back a circle/arc's current radius (may have moved under an
/// equal-radius or other constraint).
KSketchResult k_sketch_radius(KSketchSystem* sys, KRadiusEntityRef entity, double* outRadius);

/// Reads back an arc's current start/end angle, in radians.
KSketchResult k_sketch_arc_angles(KSketchSystem* sys, uint32_t arcIndex, double* outStartAngle, double* outEndAngle);

#ifdef __cplusplus
}
#endif

#endif // CADAPP_SKETCH_BRIDGE_H
