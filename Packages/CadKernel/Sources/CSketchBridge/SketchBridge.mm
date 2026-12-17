// SketchBridge.mm -- Objective-C++ implementation of SketchBridge.h.
//
// Per cad-app-design.md SS4.3's rationale (mirrored here from OCCT's
// KernelBridge.mm for planegcs): this is the only place in the codebase
// that touches GCS::System directly. Swift never sees planegcs's C++ types.
//
// Param storage: GCS::System keeps raw `double*` pointers into whatever
// storage backs each unknown (Point.x/y, Circle.rad, Arc.startAngle/
// endAngle, ...) for the system's entire lifetime, so that storage must
// never reallocate. `KSketchSystem::params` is a std::deque<double> for
// exactly this reason (push_back never invalidates existing element
// addresses, unlike std::vector). `lines`/`circles`/`arcs`, by contrast,
// only ever have their *pointer members* copied out by
// addConstraint*/Curve::Copy() at constraint-construction time (confirmed
// by reading Constraints.cpp -- e.g. ConstraintCurveValue::
// ConstraintCurveValue deep-copies via `crv.Copy()`, never stores a raw
// pointer into the caller's Arc), so those are safe as plain
// std::vector<GCS::Line/Circle/Arc> even though push_back may reallocate
// them.

#import "include/SketchBridge.h"

#include <cmath>
#include <cstring>
#include <deque>
#include <vector>

#include <Constraints.h>
#include <GCS.h>
#include <Geo.h>

struct KSketchSystem {
    GCS::System sys;
    /// The tag constraints added now carry (HANDOFF 6.4.4): the caller's
    /// constraint ordinal + 1, so planegcs's conflicting / redundant lists
    /// name them. 0 is untagged (an entity's own rules).
    int tag = 0;
    std::deque<double> params;
    std::vector<double*> unknowns;
    std::vector<GCS::Point> freePoints;
    std::vector<GCS::Line> lines;
    std::vector<GCS::Circle> circles;
    std::vector<GCS::Arc> arcs;
};

namespace {

void setError(KSketchResult& result, const char* message) {
    result.ok = false;
    std::strncpy(result.errorMessage, message, sizeof(result.errorMessage) - 1);
    result.errorMessage[sizeof(result.errorMessage) - 1] = '\0';
}

KSketchResult okResult() {
    KSketchResult r{};
    r.ok = true;
    r.errorMessage[0] = '\0';
    return r;
}

KSketchResult errorResult(const char* message) {
    KSketchResult r{};
    setError(r, message);
    return r;
}

/// Allocates a fresh unknown in `sys->params`, seeded at `value`, and
/// registers it in `sys->unknowns` (collected into declareUnknowns' list at
/// solve time). Returns a pointer stable for the KSketchSystem's lifetime.
double* newParam(KSketchSystem* sys, double value) {
    sys->params.push_back(value);
    double* p = &sys->params.back();
    sys->unknowns.push_back(p);
    return p;
}

/// Allocates a fixed (non-unknown) constant in `sys->params` -- for a
/// driving constraint's *target* value (e.g. "radius = 8", "distance =
/// 20"), which must stay put for the solver to move the actual geometry
/// toward, not itself. addConstraintCircleRadius etc. are literally
/// addConstraintEqual(entityParam, target) (confirmed by reading GCS.cpp) --
/// if `target` were also in declareUnknowns' list, the solver would be free
/// to satisfy the equality by moving the target to match the geometry
/// instead of the other way around, which is exactly backwards. Still
/// needs stable storage (same deque as newParam), just not registered in
/// `unknowns`.
double* newConstant(KSketchSystem* sys, double value) {
    sys->params.push_back(value);
    return &sys->params.back();
}

/// Resolves a KPointRef to a GCS::Point (a lightweight {double*, double*}
/// pair) -- copying this out of a Line/Circle/Arc's own point member aliases
/// the exact same underlying params, which is how two entities sharing a
/// KPointRef end up automatically coincident.
bool resolvePoint(KSketchSystem* sys, KPointRef ref, GCS::Point& outPoint) {
    switch (ref.kind) {
    case K_POINT_FREE:
        if (ref.index >= sys->freePoints.size()) return false;
        outPoint = sys->freePoints[ref.index];
        return true;
    case K_POINT_LINE_P1:
        if (ref.index >= sys->lines.size()) return false;
        outPoint = sys->lines[ref.index].p1;
        return true;
    case K_POINT_LINE_P2:
        if (ref.index >= sys->lines.size()) return false;
        outPoint = sys->lines[ref.index].p2;
        return true;
    case K_POINT_CIRCLE_CENTER:
        if (ref.index >= sys->circles.size()) return false;
        outPoint = sys->circles[ref.index].center;
        return true;
    case K_POINT_ARC_CENTER:
        if (ref.index >= sys->arcs.size()) return false;
        outPoint = sys->arcs[ref.index].center;
        return true;
    case K_POINT_ARC_START:
        if (ref.index >= sys->arcs.size()) return false;
        outPoint = sys->arcs[ref.index].start;
        return true;
    case K_POINT_ARC_END:
        if (ref.index >= sys->arcs.size()) return false;
        outPoint = sys->arcs[ref.index].end;
        return true;
    }
    return false;
}

bool resolveRadiusParam(KSketchSystem* sys, KRadiusEntityRef ref, double** outParam) {
    switch (ref.kind) {
    case K_RADIUS_ENTITY_CIRCLE:
        if (ref.index >= sys->circles.size()) return false;
        *outParam = sys->circles[ref.index].rad;
        return true;
    case K_RADIUS_ENTITY_ARC:
        if (ref.index >= sys->arcs.size()) return false;
        *outParam = sys->arcs[ref.index].rad;
        return true;
    }
    return false;
}

} // namespace

KSketchSystem* k_sketch_create(void) {
    return new KSketchSystem();
}

void k_sketch_release(KSketchSystem* sys) {
    delete sys;
}

uint32_t k_sketch_add_point(KSketchSystem* sys, double x, double y) {
    double* px = newParam(sys, x);
    double* py = newParam(sys, y);
    sys->freePoints.push_back(GCS::Point(px, py));
    return static_cast<uint32_t>(sys->freePoints.size() - 1);
}

KSketchResult k_sketch_add_line(KSketchSystem* sys, KPointRef p1Ref, KPointRef p2Ref, uint32_t* outIndex) {
    GCS::Point p1, p2;
    if (!resolvePoint(sys, p1Ref, p1) || !resolvePoint(sys, p2Ref, p2)) {
        return errorResult("k_sketch_add_line: invalid point reference");
    }
    GCS::Line line;
    line.p1 = p1;
    line.p2 = p2;
    sys->lines.push_back(line);
    *outIndex = static_cast<uint32_t>(sys->lines.size() - 1);
    return okResult();
}

KSketchResult k_sketch_add_circle(KSketchSystem* sys, KPointRef centerRef, double radius, uint32_t* outIndex) {
    GCS::Point center;
    if (!resolvePoint(sys, centerRef, center)) {
        return errorResult("k_sketch_add_circle: invalid point reference");
    }
    GCS::Circle circle;
    circle.center = center;
    circle.rad = newParam(sys, radius);
    sys->circles.push_back(circle);
    *outIndex = static_cast<uint32_t>(sys->circles.size() - 1);
    return okResult();
}

KSketchResult k_sketch_add_arc(KSketchSystem* sys, KPointRef centerRef, double radius,
                                double startAngle, double endAngle, uint32_t* outIndex) {
    GCS::Point center;
    if (!resolvePoint(sys, centerRef, center)) {
        return errorResult("k_sketch_add_arc: invalid point reference");
    }
    if (center.x == nullptr || center.y == nullptr) {
        return errorResult("k_sketch_add_arc: center point unresolved");
    }

    GCS::Arc arc;
    arc.center = center;
    arc.rad = newParam(sys, radius);
    arc.startAngle = newParam(sys, startAngle);
    arc.endAngle = newParam(sys, endAngle);

    double cx = *center.x, cy = *center.y;
    double startX = cx + radius * std::cos(startAngle);
    double startY = cy + radius * std::sin(startAngle);
    double endX = cx + radius * std::cos(endAngle);
    double endY = cy + radius * std::sin(endAngle);
    arc.start = GCS::Point(newParam(sys, startX), newParam(sys, startY));
    arc.end = GCS::Point(newParam(sys, endX), newParam(sys, endY));

    sys->arcs.push_back(arc);
    uint32_t index = static_cast<uint32_t>(sys->arcs.size() - 1);

    // Ties start/end to center+radius+angle via planegcs's own curve
    // equation (GCS::System::addConstraintArcRules) -- not optional, an arc
    // without this has a start/end that can drift away from the circle it's
    // supposed to be a piece of.
    sys->sys.addConstraintArcRules(sys->arcs[index]);

    *outIndex = index;
    return okResult();
}

KSketchResult k_sketch_add_constraint_coincident(KSketchSystem* sys, KPointRef p1Ref, KPointRef p2Ref) {
    GCS::Point p1, p2;
    if (!resolvePoint(sys, p1Ref, p1) || !resolvePoint(sys, p2Ref, p2)) {
        return errorResult("k_sketch_add_constraint_coincident: invalid point reference");
    }
    sys->sys.addConstraintP2PCoincident(p1, p2, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_symmetric(KSketchSystem* sys, KPointRef p1Ref, KPointRef p2Ref, KPointRef centerRef) {
    GCS::Point p1, p2, center;
    if (!resolvePoint(sys, p1Ref, p1) || !resolvePoint(sys, p2Ref, p2) || !resolvePoint(sys, centerRef, center)) {
        return errorResult("k_sketch_add_constraint_symmetric: invalid point reference");
    }
    sys->sys.addConstraintP2PSymmetric(p1, p2, center, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_points_horizontal(KSketchSystem* sys, KPointRef p1Ref, KPointRef p2Ref) {
    GCS::Point p1, p2;
    if (!resolvePoint(sys, p1Ref, p1) || !resolvePoint(sys, p2Ref, p2)) {
        return errorResult("k_sketch_add_constraint_points_horizontal: invalid point reference");
    }
    sys->sys.addConstraintHorizontal(p1, p2, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_points_vertical(KSketchSystem* sys, KPointRef p1Ref, KPointRef p2Ref) {
    GCS::Point p1, p2;
    if (!resolvePoint(sys, p1Ref, p1) || !resolvePoint(sys, p2Ref, p2)) {
        return errorResult("k_sketch_add_constraint_points_vertical: invalid point reference");
    }
    sys->sys.addConstraintVertical(p1, p2, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_horizontal(KSketchSystem* sys, uint32_t lineIndex) {
    if (lineIndex >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_horizontal: line index out of range");
    }
    sys->sys.addConstraintHorizontal(sys->lines[lineIndex], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_vertical(KSketchSystem* sys, uint32_t lineIndex) {
    if (lineIndex >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_vertical: line index out of range");
    }
    sys->sys.addConstraintVertical(sys->lines[lineIndex], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_parallel(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index) {
    if (line1Index >= sys->lines.size() || line2Index >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_parallel: line index out of range");
    }
    sys->sys.addConstraintParallel(sys->lines[line1Index], sys->lines[line2Index], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_perpendicular(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index) {
    if (line1Index >= sys->lines.size() || line2Index >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_perpendicular: line index out of range");
    }
    sys->sys.addConstraintPerpendicular(sys->lines[line1Index], sys->lines[line2Index], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_tangent_line_arc(KSketchSystem* sys, uint32_t lineIndex, uint32_t arcIndex) {
    if (lineIndex >= sys->lines.size() || arcIndex >= sys->arcs.size()) {
        return errorResult("k_sketch_add_constraint_tangent_line_arc: index out of range");
    }
    sys->sys.addConstraintTangent(sys->lines[lineIndex], sys->arcs[arcIndex], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_tangent_arc_arc(KSketchSystem* sys, uint32_t arc1Index, uint32_t arc2Index) {
    if (arc1Index >= sys->arcs.size() || arc2Index >= sys->arcs.size()) {
        return errorResult("k_sketch_add_constraint_tangent_arc_arc: index out of range");
    }
    sys->sys.addConstraintTangent(sys->arcs[arc1Index], sys->arcs[arc2Index], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_tangent_line_circle(KSketchSystem* sys, uint32_t lineIndex, uint32_t circleIndex) {
    if (lineIndex >= sys->lines.size() || circleIndex >= sys->circles.size()) {
        return errorResult("k_sketch_add_constraint_tangent_line_circle: index out of range");
    }
    sys->sys.addConstraintTangent(sys->lines[lineIndex], sys->circles[circleIndex], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_tangent_circle_circle(KSketchSystem* sys, uint32_t circle1Index, uint32_t circle2Index) {
    if (circle1Index >= sys->circles.size() || circle2Index >= sys->circles.size()) {
        return errorResult("k_sketch_add_constraint_tangent_circle_circle: index out of range");
    }
    sys->sys.addConstraintTangent(sys->circles[circle1Index], sys->circles[circle2Index], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_tangent_circle_arc(KSketchSystem* sys, uint32_t circleIndex, uint32_t arcIndex) {
    if (circleIndex >= sys->circles.size() || arcIndex >= sys->arcs.size()) {
        return errorResult("k_sketch_add_constraint_tangent_circle_arc: index out of range");
    }
    sys->sys.addConstraintTangent(sys->circles[circleIndex], sys->arcs[arcIndex], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_point_line_distance(KSketchSystem* sys, KPointRef pRef, uint32_t lineIndex, double distance) {
    GCS::Point p;
    if (!resolvePoint(sys, pRef, p) || lineIndex >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_point_line_distance: invalid point or line");
    }
    double* distParam = newConstant(sys, distance);
    sys->sys.addConstraintP2LDistance(p, sys->lines[lineIndex], distParam, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_equal_length(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index) {
    if (line1Index >= sys->lines.size() || line2Index >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_equal_length: line index out of range");
    }
    sys->sys.addConstraintEqualLength(sys->lines[line1Index], sys->lines[line2Index], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_equal_radius(KSketchSystem* sys, KRadiusEntityRef a, KRadiusEntityRef b) {
    if (a.kind == K_RADIUS_ENTITY_CIRCLE && b.kind == K_RADIUS_ENTITY_CIRCLE) {
        if (a.index >= sys->circles.size() || b.index >= sys->circles.size()) {
            return errorResult("k_sketch_add_constraint_equal_radius: circle index out of range");
        }
        sys->sys.addConstraintEqualRadius(sys->circles[a.index], sys->circles[b.index], sys->tag);
        return okResult();
    }
    if (a.kind == K_RADIUS_ENTITY_ARC && b.kind == K_RADIUS_ENTITY_ARC) {
        if (a.index >= sys->arcs.size() || b.index >= sys->arcs.size()) {
            return errorResult("k_sketch_add_constraint_equal_radius: arc index out of range");
        }
        sys->sys.addConstraintEqualRadius(sys->arcs[a.index], sys->arcs[b.index], sys->tag);
        return okResult();
    }
    // Mixed circle/arc -- addConstraintEqualRadius(Circle&, Arc&) only has
    // one argument order in planegcs, so normalize to it.
    KRadiusEntityRef circleRef = (a.kind == K_RADIUS_ENTITY_CIRCLE) ? a : b;
    KRadiusEntityRef arcRef = (a.kind == K_RADIUS_ENTITY_ARC) ? a : b;
    if (circleRef.kind != K_RADIUS_ENTITY_CIRCLE || arcRef.kind != K_RADIUS_ENTITY_ARC) {
        return errorResult("k_sketch_add_constraint_equal_radius: invalid entity kinds");
    }
    if (circleRef.index >= sys->circles.size() || arcRef.index >= sys->arcs.size()) {
        return errorResult("k_sketch_add_constraint_equal_radius: index out of range");
    }
    sys->sys.addConstraintEqualRadius(sys->circles[circleRef.index], sys->arcs[arcRef.index], sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_distance(KSketchSystem* sys, KPointRef p1Ref, KPointRef p2Ref, double distance) {
    GCS::Point p1, p2;
    if (!resolvePoint(sys, p1Ref, p1) || !resolvePoint(sys, p2Ref, p2)) {
        return errorResult("k_sketch_add_constraint_distance: invalid point reference");
    }
    double* distParam = newConstant(sys, distance);
    sys->sys.addConstraintP2PDistance(p1, p2, distParam, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_angle(KSketchSystem* sys, uint32_t line1Index, uint32_t line2Index, double angleRadians) {
    if (line1Index >= sys->lines.size() || line2Index >= sys->lines.size()) {
        return errorResult("k_sketch_add_constraint_angle: line index out of range");
    }
    double* angleParam = newConstant(sys, angleRadians);
    sys->sys.addConstraintL2LAngle(sys->lines[line1Index], sys->lines[line2Index], angleParam, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_radius(KSketchSystem* sys, KRadiusEntityRef entity, double radius) {
    double* radiusParam = newConstant(sys, radius);
    if (entity.kind == K_RADIUS_ENTITY_CIRCLE) {
        if (entity.index >= sys->circles.size()) {
            return errorResult("k_sketch_add_constraint_radius: circle index out of range");
        }
        sys->sys.addConstraintCircleRadius(sys->circles[entity.index], radiusParam, sys->tag);
        return okResult();
    }
    if (entity.index >= sys->arcs.size()) {
        return errorResult("k_sketch_add_constraint_radius: arc index out of range");
    }
    sys->sys.addConstraintArcRadius(sys->arcs[entity.index], radiusParam, sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_constraint_fixed(KSketchSystem* sys, KPointRef pRef, double x, double y) {
    GCS::Point p;
    if (!resolvePoint(sys, pRef, p)) {
        return errorResult("k_sketch_add_constraint_fixed: invalid point reference");
    }
    sys->sys.addConstraintCoordinateX(p, newConstant(sys, x), sys->tag);
    sys->sys.addConstraintCoordinateY(p, newConstant(sys, y), sys->tag);
    return okResult();
}

KSketchResult k_sketch_add_drag_target(KSketchSystem* sys, KPointRef pRef, double x, double y) {
    GCS::Point p;
    if (!resolvePoint(sys, pRef, p)) {
        return errorResult("k_sketch_add_drag_target: invalid point reference");
    }
    // Negative tags go to the auxiliary subsystem (GCS.cpp, initSolution).
    sys->sys.addConstraintCoordinateX(p, newConstant(sys, x), -1);
    sys->sys.addConstraintCoordinateY(p, newConstant(sys, y), -1);
    return okResult();
}

KSketchResult k_sketch_add_constraint_point_on(KSketchSystem* sys, KPointRef pRef, KOnEntityKind kind, uint32_t index) {
    GCS::Point p;
    if (!resolvePoint(sys, pRef, p)) {
        return errorResult("k_sketch_add_constraint_point_on: invalid point reference");
    }
    switch (kind) {
    case K_ON_LINE:
        if (index >= sys->lines.size()) return errorResult("k_sketch_add_constraint_point_on: line index out of range");
        sys->sys.addConstraintPointOnLine(p, sys->lines[index], sys->tag);
        return okResult();
    case K_ON_CIRCLE:
        if (index >= sys->circles.size()) return errorResult("k_sketch_add_constraint_point_on: circle index out of range");
        sys->sys.addConstraintPointOnCircle(p, sys->circles[index], sys->tag);
        return okResult();
    case K_ON_ARC:
        if (index >= sys->arcs.size()) return errorResult("k_sketch_add_constraint_point_on: arc index out of range");
        // On the arc's whole circle: a trimmed end sits exactly at the cut,
        // and planegcs's on-arc form also limits it to the span, which fights
        // an end that's meant to be the span's limit.
        sys->sys.addConstraintPointOnCircle(p, sys->arcs[index], sys->tag);
        return okResult();
    }
    return errorResult("k_sketch_add_constraint_point_on: unknown entity kind");
}

void k_sketch_set_tag(KSketchSystem* sys, int tag) { sys->tag = tag; }

KSketchResult k_sketch_solve(KSketchSystem* sys, bool isFine, int* outDOF, KSketchSolveStatus* outStatus) {
    try {
        sys->sys.declareUnknowns(sys->unknowns);
        sys->sys.initSolution();
        // DogLeg first, then Levenberg-Marquardt, then BFGS before giving up
        // (HANDOFF 6.4.4, as FreeCAD does): an edit one method can't solve
        // another often can -- it used to be rejected outright.
        int status = GCS::Failed;
        for (GCS::Algorithm alg : {GCS::DogLeg, GCS::LevenbergMarquardt, GCS::BFGS}) {
            status = sys->sys.solve(isFine, alg);
            if (status == GCS::Success || status == GCS::Converged) break;
        }
        if (status == GCS::Success || status == GCS::Converged) {
            sys->sys.applySolution();
        }
        *outStatus = static_cast<KSketchSolveStatus>(status);
        *outDOF = sys->sys.dofsNumber();
        return okResult();
    } catch (const std::exception& e) {
        return errorResult(e.what());
    } catch (...) {
        return errorResult("k_sketch_solve: unexpected exception");
    }
}

uint32_t k_sketch_conflicting(KSketchSystem* sys, int* outTags, uint32_t capacity) {
    GCS::VEC_I tags;
    sys->sys.getConflicting(tags);
    for (uint32_t i = 0; i < capacity && i < tags.size(); ++i) outTags[i] = tags[i];
    return static_cast<uint32_t>(tags.size());
}

uint32_t k_sketch_redundant(KSketchSystem* sys, int* outTags, uint32_t capacity) {
    GCS::VEC_I tags;
    sys->sys.getRedundant(tags);
    for (uint32_t i = 0; i < capacity && i < tags.size(); ++i) outTags[i] = tags[i];
    return static_cast<uint32_t>(tags.size());
}

uint32_t k_sketch_unmet(KSketchSystem* sys, int maxTag, double tolerance, int* outTags, uint32_t capacity) {
    uint32_t count = 0;
    try {
        for (int tag = 1; tag <= maxTag; ++tag) {
            double error = sys->sys.calculateConstraintErrorByTag(tag);
            if (std::isfinite(error) && error <= tolerance) continue;
            if (count < capacity && outTags) outTags[count] = tag;
            ++count;
        }
    } catch (...) {
    }
    return count;
}

KSketchResult k_sketch_point_position(KSketchSystem* sys, KPointRef pointRef, double* outX, double* outY) {
    GCS::Point p;
    if (!resolvePoint(sys, pointRef, p) || p.x == nullptr || p.y == nullptr) {
        return errorResult("k_sketch_point_position: invalid point reference");
    }
    *outX = *p.x;
    *outY = *p.y;
    return okResult();
}

KSketchResult k_sketch_radius(KSketchSystem* sys, KRadiusEntityRef entity, double* outRadius) {
    double* param = nullptr;
    if (!resolveRadiusParam(sys, entity, &param) || param == nullptr) {
        return errorResult("k_sketch_radius: invalid entity reference");
    }
    *outRadius = *param;
    return okResult();
}

KSketchResult k_sketch_arc_angles(KSketchSystem* sys, uint32_t arcIndex, double* outStartAngle, double* outEndAngle) {
    if (arcIndex >= sys->arcs.size()) {
        return errorResult("k_sketch_arc_angles: arc index out of range");
    }
    const GCS::Arc& arc = sys->arcs[arcIndex];
    *outStartAngle = *arc.startAngle;
    *outEndAngle = *arc.endAngle;
    return okResult();
}
