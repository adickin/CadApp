// KernelBridge.mm -- Objective-C++ implementation of KernelBridge.h.
//
// Per cad-app-design.md SS4.3, this is the only place in the codebase that
// touches OCCT's C++ types directly. Swift never sees them. Per SS4.4, every
// operation follows: run it, check IsDone(), run BRepCheck_Analyzer, and
// report failure through KResult rather than propagating a C++ exception
// across the bridge (we still catch Standard_Failure defensively, since OCCT
// does throw in some argument-validation paths despite the IsDone() idiom
// being the primary failure signal).
//
// Every edge-indexed function here (k_classify_edge_convexity,
// k_edges_parallel_to, k_nearest_edge_to_point, k_tangent_chain_from,
// k_fillet_edges, k_chamfer_edges, k_edge_count) enumerates a shape's edges
// via `enumerateEdges` below -- a plain TopExp_Explorer walk, deterministic
// for a given TopoDS_Shape -- so indices line up across calls on the same
// KShape.
//
// This file uses current OCCT 8.x names throughout (e.g.
// NCollection_List<TopoDS_Shape> instead of the deprecated
// TopTools_ListOfShape typedef), matching the toolkit-rename note already in
// CHANGELOG.md for Phase 1.

#import "include/KernelBridge.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepAlgoAPI_BooleanOperation.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAlgoAPI_Splitter.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <BRepBuilderAPI_GTransform.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <Geom_BezierCurve.hxx>
#include <TColgp_Array1OfPnt.hxx>
#include <ShapeFix_Face.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BOPTools_AlgoTools3D.hxx>
#include <IntTools_Context.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepGProp.hxx>
#include <BRepBndLib.hxx>
#include <BRep_Builder.hxx>
#include <Bnd_Box.hxx>
#include <TopoDS_Compound.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepLProp_SLProps.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepLib_ToolTriangulatedShape.hxx>

// ROADMAP.md U13: meshing limits how far a facet turns as well as how far
// it strays (radians). With the distance alone, a 5 mm cylinder seen from
// 150 mm came out with ~11 sides -- "it doesn't look totally round". 0.08 rad
// is ~4.6 deg a facet, ~80 round a circle. Shared by display, edge lines
// and STL so they stay glued together.
static const double kAngularDeflection = 0.08;
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <GeomAPI_ProjectPointOnSurf.hxx>
#include <BRepOffset_MakeSimpleOffset.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRep_Tool.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <GC_MakeCircle.hxx>
#include <GCPnts_AbscissaPoint.hxx>
#include <GProp_GProps.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom2d_Curve.hxx>
#include <Geom_Circle.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_List.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <Poly_Triangulation.hxx>
#include <STEPControl_StepModelType.hxx>
#include <STEPControl_Writer.hxx>
#include <ShapeFix_Shape.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <Standard_Failure.hxx>
#include <StlAPI_Writer.hxx>
#include <TColStd_Array1OfInteger.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Vertex.hxx>
#include <gp_Ax1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Circ.hxx>
#include <gp_Cone.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Sphere.hxx>
#include <gp_Torus.hxx>
#include <gp_Dir.hxx>
#include <gp_GTrsf.hxx>
#include <mutex>
#include <Extrema_ExtPC.hxx>
#include <ChFi3d.hxx>
#include <BOPAlgo_Alerts.hxx>
#include <sstream>
#include <string>
#include <BRepTools.hxx>
#include <set>
#include <ChFiDS_ErrorStatus.hxx>
#include <XCAFApp_Application.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <TDocStd_Document.hxx>
#include <TDataStd_Name.hxx>
#include <TCollection_ExtendedString.hxx>
#include <Quantity_Color.hxx>
#include <STEPCAFControl_Writer.hxx>
#include <Interface_Static.hxx>
#include <DESTEP_Parameters.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt.hxx>
#include <gp_Pnt2d.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

using EdgeFaceMap = NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher>;

/// A shape's topology, indexed once (HANDOFF 6.4.1). Every query used to
/// re-run `TopExp::MapShapes` -- and the ancestor maps -- on every call:
/// nearest-edge, convexity, tangent chains, face lookups, after every
/// re-mesh and through every fillet drag, on the main thread.
struct KTopology {
    /// In `TopExp::MapShapes` order: the indices every `k_*` call uses.
    std::vector<TopoDS_Edge> edges;
    std::vector<TopoDS_Face> faces;
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> edgeIndex;
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> faceIndex;
    EdgeFaceMap edgeFaces;
    EdgeFaceMap vertexEdges;
    /// Each edge's bounds, from its geometry (not a mesh): nearest-edge
    /// skips every edge whose box is farther than the best so far.
    std::vector<Bnd_Box> edgeBoxes;
};

static std::unique_ptr<KTopology> buildTopology(const TopoDS_Shape& shape) {
    auto t = std::make_unique<KTopology>();
    TopExp::MapShapes(shape, TopAbs_EDGE, t->edgeIndex);
    t->edges.reserve(t->edgeIndex.Extent());
    for (int i = 1; i <= t->edgeIndex.Extent(); ++i) t->edges.push_back(TopoDS::Edge(t->edgeIndex.FindKey(i)));
    TopExp::MapShapes(shape, TopAbs_FACE, t->faceIndex);
    t->faces.reserve(t->faceIndex.Extent());
    for (int i = 1; i <= t->faceIndex.Extent(); ++i) t->faces.push_back(TopoDS::Face(t->faceIndex.FindKey(i)));
    TopExp::MapShapesAndAncestors(shape, TopAbs_EDGE, TopAbs_FACE, t->edgeFaces);
    TopExp::MapShapesAndAncestors(shape, TopAbs_VERTEX, TopAbs_EDGE, t->vertexEdges);
    t->edgeBoxes.resize(t->edges.size());
    for (size_t i = 0; i < t->edges.size(); ++i) {
        try { BRepBndLib::Add(t->edges[i], t->edgeBoxes[i], false); } catch (...) { t->edgeBoxes[i].SetWhole(); }
    }
    return t;
}

/// A shape handed across the C boundary. Never changed once made, so its
/// topology is built the first time it's asked for and kept.
struct KShape {
    TopoDS_Shape shape;
    mutable std::once_flag topologyOnce{};
    mutable std::unique_ptr<KTopology> topologyCache{};

    const KTopology& topology() const {
        std::call_once(topologyOnce, [this] { topologyCache = buildTopology(shape); });
        return *topologyCache;
    }
};

namespace {

void setError(KResult& result, const char* message) {
    result.ok = false;
    std::strncpy(result.errorMessage, message, sizeof(result.errorMessage) - 1);
    result.errorMessage[sizeof(result.errorMessage) - 1] = '\0';
}

void setErrorFromException(KResult& result, const Standard_Failure& e) {
    char buf[256];
    std::snprintf(buf, sizeof(buf), "OCCT exception: %s", e.what());
    setError(result, buf);
}

std::vector<TopoDS_Edge> enumerateEdges(const TopoDS_Shape& shape) {
    // A plain TopExp_Explorer walk revisits every edge once per adjacent
    // face (an edge shared by two faces would appear twice), so this uses
    // TopExp::MapShapes instead -- an indexed map dedupes by TShape
    // identity while still giving a deterministic order for a given shape.
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> edgeMap;
    TopExp::MapShapes(shape, TopAbs_EDGE, edgeMap);
    std::vector<TopoDS_Edge> edges;
    edges.reserve(edgeMap.Extent());
    for (int i = 1; i <= edgeMap.Extent(); ++i) {
        edges.push_back(TopoDS::Edge(edgeMap.FindKey(i)));
    }
    return edges;
}

/// Same rationale/order as enumerateEdges, at the face level -- used to give
/// k_tessellate's per-vertex faceIds stable, deterministic values.
std::vector<TopoDS_Face> enumerateFaces(const TopoDS_Shape& shape) {
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> faceMap;
    TopExp::MapShapes(shape, TopAbs_FACE, faceMap);
    std::vector<TopoDS_Face> faces;
    faces.reserve(faceMap.Extent());
    for (int i = 1; i <= faceMap.Extent(); ++i) {
        faces.push_back(TopoDS::Face(faceMap.FindKey(i)));
    }
    return faces;
}

/// How far `p` is from `edge`: the nearest of its interior extrema and its
/// two ends (the ends aren't extrema of the curve), -1 if neither could be
/// found. What BRepExtrema_DistShapeShape answered, without building one
/// per edge per query.
double pointToEdgeDistance(const gp_Pnt& p, const TopoDS_Edge& edge) {
    double best = -1;
    auto consider = [&](double d) { if (best < 0 || d < best) best = d; };
    TopoDS_Vertex v1, v2;
    TopExp::Vertices(edge, v1, v2);
    if (!v1.IsNull()) consider(p.Distance(BRep_Tool::Pnt(v1)));
    if (!v2.IsNull()) consider(p.Distance(BRep_Tool::Pnt(v2)));
    if (!BRep_Tool::Degenerated(edge)) {
        BRepAdaptor_Curve curve(edge);
        Extrema_ExtPC extrema(p, curve);
        if (extrema.IsDone()) {
            for (int i = 1; i <= extrema.NbExt(); ++i) consider(std::sqrt(extrema.SquareDistance(i)));
        }
    }
    return best;
}

/// Fills `out` with `face`'s plane, or returns false if it isn't planar
/// (ROADMAP.md Phase 6b). `origin` is the face's centre of mass -- always on
/// the plane for a planar face, and the stable, geometry-derived point a
/// `SketchPlaneRef.face` stores to find this same face again later.
/// `normal` is flipped for a REVERSED face so it always points out of the
/// material, matching faceNormalNearEdge's convention above.
bool fillFacePlane(const TopoDS_Face& face, uint32_t faceIndex, KFacePlane& out) {
    BRepAdaptor_Surface surface(face, true);
    if (surface.GetType() != GeomAbs_Plane) {
        return false;
    }
    gp_Pln plane = surface.Plane();
    gp_Dir normal = plane.Axis().Direction();
    if (face.Orientation() == TopAbs_REVERSED) {
        normal.Reverse();
    }

    GProp_GProps props;
    BRepGProp::SurfaceProperties(face, props);
    gp_Pnt centre = props.CentreOfMass();
    // A planar face's centre of mass is on its own plane analytically, but
    // project anyway so `origin` is exactly on it regardless of how the
    // integration rounded.
    gp_Pnt origin = centre.Translated(gp_Vec(normal) * -(gp_Vec(plane.Location(), centre).Dot(gp_Vec(normal))));

    out.faceIndex = faceIndex;
    out.originX = origin.X();
    out.originY = origin.Y();
    out.originZ = origin.Z();
    out.normalX = normal.X();
    out.normalY = normal.Y();
    out.normalZ = normal.Z();
    return true;
}

KIndexList makeIndexList(const std::vector<uint32_t>& values) {
    KIndexList list{nullptr, 0};
    list.count = static_cast<uint32_t>(values.size());
    if (!values.empty()) {
        list.indices = static_cast<uint32_t*>(std::malloc(values.size() * sizeof(uint32_t)));
        std::memcpy(list.indices, values.data(), values.size() * sizeof(uint32_t));
    }
    return list;
}

gp_Pnt edgeMidpoint(const TopoDS_Edge& edge) {
    BRepAdaptor_Curve curve(edge);
    double t = (curve.FirstParameter() + curve.LastParameter()) / 2.0;
    return curve.Value(t);
}

/// Outward normal of `face` near where `edge` touches it. False if the edge
/// has no pcurve on this face (shouldn't happen for a genuine adjacency) or
/// the surface has no well-defined normal there (e.g. a degenerate patch).
bool faceNormalNearEdge(const TopoDS_Face& face, const TopoDS_Edge& edge, gp_Dir& outNormal) {
    double first = 0, last = 0;
    Handle(Geom2d_Curve) pcurve = BRep_Tool::CurveOnSurface(edge, face, first, last);
    if (pcurve.IsNull()) {
        return false;
    }
    gp_Pnt2d uv = pcurve->Value((first + last) / 2.0);
    BRepAdaptor_Surface surface(face, true);
    BRepLProp_SLProps props(surface, uv.X(), uv.Y(), 1, 1e-6);
    if (!props.IsNormalDefined()) {
        return false;
    }
    outNormal = props.Normal();
    if (face.Orientation() == TopAbs_REVERSED) {
        outNormal.Reverse();
    }
    return true;
}

/// Tangent vector of `edge` at whichever of its two endpoints is closest to
/// `vertex` -- i.e. the curve's own local direction as it arrives at/departs
/// from that vertex, independent of the edge's TopAbs_Orientation flag.
gp_Vec edgeTangentAtVertex(const TopoDS_Edge& edge, const TopoDS_Vertex& vertex) {
    BRepAdaptor_Curve curve(edge);
    gp_Pnt vertexPoint = BRep_Tool::Pnt(vertex);
    double first = curve.FirstParameter();
    double last = curve.LastParameter();
    gp_Pnt pFirst, pLast;
    gp_Vec tFirst, tLast;
    curve.D1(first, pFirst, tFirst);
    curve.D1(last, pLast, tLast);
    return (pFirst.Distance(vertexPoint) <= pLast.Distance(vertexPoint)) ? tFirst : tLast;
}

double edgeLength(const TopoDS_Edge& edge) {
    BRepAdaptor_Curve curve(edge);
    return GCPnts_AbscissaPoint::Length(curve);
}

/// Appends " -- <hint>" to `result.errorMessage`'s existing content, up to
/// the buffer's fixed size -- used to hedge a base failure message with one
/// or more heuristic diagnoses (cad-app-design.md SS8.1: "since OCCT will
/// not tell us why, guess -- and hedge") without discarding it.
void appendHint(KResult& result, const std::string& hint) {
    size_t used = std::strlen(result.errorMessage);
    size_t remaining = sizeof(result.errorMessage) - used - 1;
    if (remaining < hint.size() + 4) {
        return; // no room left -- drop the hint rather than truncate it oddly
    }
    std::strncat(result.errorMessage, " -- ", remaining);
    used = std::strlen(result.errorMessage);
    std::strncat(result.errorMessage, hint.c_str(), sizeof(result.errorMessage) - used - 1);
}

/// SS8.1's heuristic diagnosis for a failed fillet/chamfer, appended to
/// `result`'s already-set base error message. Never definitive -- OCCT gives
/// no root cause for IsDone() == false, so both checks below are guesses the
/// user can disregard.
/// What OCCT says went wrong in a fillet: which contours (runs of edges)
/// failed and how, and corners it couldn't close.
std::string filletFailureReport(const BRepFilletAPI_MakeFillet& fillet) {
    std::string out;
    int edgesFailed = 0;
    std::set<std::string> reasons;
    for (int i = 1; i <= fillet.NbFaultyContours(); ++i) {
        const int contour = fillet.FaultyContour(i);
        edgesFailed += fillet.NbEdges(contour);
        switch (fillet.StripeStatus(contour)) {
        case ChFiDS_WalkingFailure: reasons.insert("the round couldn't be carried along an edge -- too big for a face it meets?"); break;
        case ChFiDS_StartsolFailure: reasons.insert("the round couldn't be started on an edge -- too big for it?"); break;
        case ChFiDS_TwistedSurface: reasons.insert("the round would twist on itself -- too big for a curve it follows?"); break;
        default: reasons.insert("an edge couldn't be rounded"); break;
        }
    }
    if (edgesFailed > 0) out += std::to_string(edgesFailed) + (edgesFailed == 1 ? " edge" : " edges") + " couldn't be rounded";
    for (const std::string& r : reasons) out += (out.empty() ? "" : "; ") + r;
    if (fillet.NbFaultyVertices() > 0) {
        out += (out.empty() ? "" : "; ") + std::string("a corner where rounded edges meet couldn't be closed");
    }
    return out.empty() ? "it didn't complete" : out;
}

void appendFilletChamferDiagnosis(KResult& result, const TopoDS_Shape& shape,
                                   const std::vector<TopoDS_Edge>& allEdges,
                                   const std::vector<uint32_t>& requestedIndices,
                                   double radiusOrDistance) {
    EdgeFaceMap vertexEdges; // reused container type; keyed by vertex here
    TopExp::MapShapesAndAncestors(shape, TopAbs_VERTEX, TopAbs_EDGE, vertexEdges);

    // "radius >= half the shortest adjacent edge": among edges sharing a
    // vertex with any requested edge (excluding the requested edges
    // themselves), find the shortest.
    double shortestAdjacent = -1;
    // "corner blends... not well supported": how many *requested* edges
    // converge at each vertex.
    NCollection_IndexedDataMap<TopoDS_Shape, int, TopTools_ShapeMapHasher> requestedPerVertex;

    for (uint32_t idx : requestedIndices) {
        if (idx >= allEdges.size()) {
            continue;
        }
        const TopoDS_Edge& edge = allEdges[idx];
        TopoDS_Vertex v1, v2;
        TopExp::Vertices(edge, v1, v2);
        TopoDS_Vertex vertices[2] = {v1, v2};

        for (const TopoDS_Vertex& v : vertices) {
            if (v.IsNull()) {
                continue;
            }

            int mapIndex = requestedPerVertex.FindIndex(v);
            if (mapIndex == 0) {
                requestedPerVertex.Add(v, 1);
            } else {
                requestedPerVertex(mapIndex) += 1;
            }

            if (!vertexEdges.Contains(v)) {
                continue;
            }
            const NCollection_List<TopoDS_Shape>& adjacent = vertexEdges.FindFromKey(v);
            for (NCollection_List<TopoDS_Shape>::Iterator it(adjacent); it.More(); it.Next()) {
                TopoDS_Edge candidate = TopoDS::Edge(it.Value());
                if (candidate.IsSame(edge)) {
                    continue;
                }
                double len = edgeLength(candidate);
                if (shortestAdjacent < 0 || len < shortestAdjacent) {
                    shortestAdjacent = len;
                }
            }
        }
    }

    if (shortestAdjacent >= 0 && radiusOrDistance >= shortestAdjacent / 2.0) {
        appendHint(result, "radius may be too large for this feature");
    }

    for (int i = 1; i <= requestedPerVertex.Extent(); ++i) {
        if (requestedPerVertex(i) >= 3) {
            appendHint(result, "corner blends at this vertex are not well supported; try filleting fewer edges");
            break;
        }
    }
}

} // namespace

KShape* k_make_box(double dx, double dy, double dz) {
    try {
        BRepPrimAPI_MakeBox mkBox(dx, dy, dz);
        mkBox.Build(); // BRepPrimAPI_MakeBox's constructor only sets up the
                        // wedge; Done() (and thus IsDone()) isn't set until
                        // Build()/Solid() actually runs.
        if (!mkBox.IsDone()) {
            return nullptr;
        }
        return new KShape{mkBox.Shape()};
    } catch (const Standard_Failure&) {
        return nullptr;
    } catch (...) {
        return nullptr;
    }
}

KShape* k_make_cylinder(double baseX, double baseY, double baseZ,
                         double axisX, double axisY, double axisZ,
                         double radius, double height) {
    try {
        gp_Vec axisVec(axisX, axisY, axisZ);
        if (axisVec.Magnitude() < 1e-12) {
            return nullptr;
        }
        gp_Ax2 axis(gp_Pnt(baseX, baseY, baseZ), gp_Dir(axisVec));
        BRepPrimAPI_MakeCylinder mkCyl(axis, radius, height);
        mkCyl.Build();
        if (!mkCyl.IsDone()) {
            return nullptr;
        }
        return new KShape{mkCyl.Shape()};
    } catch (const Standard_Failure&) {
        return nullptr;
    } catch (...) {
        return nullptr;
    }
}

KShape* k_make_cone(double baseX, double baseY, double baseZ, double axisX, double axisY, double axisZ,
                     double baseRadius, double topRadius, double height) {
    try {
        gp_Vec axisVec(axisX, axisY, axisZ);
        if (axisVec.Magnitude() < 1e-12 || height <= 0) return nullptr;
        gp_Ax2 axis(gp_Pnt(baseX, baseY, baseZ), gp_Dir(axisVec));
        BRepPrimAPI_MakeCone mkCone(axis, baseRadius, topRadius, height);
        mkCone.Build();
        if (!mkCone.IsDone()) return nullptr;
        return new KShape{mkCone.Shape()};
    } catch (...) {
        return nullptr;
    }
}

KResult k_transform_shape(const KShape* shape, const double matrix[16], KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (shape == nullptr) {
        setError(result, "k_transform_shape: shape is null");
        return result;
    }

    try {
        // A rigid (or uniformly scaled) matrix goes through gp_Trsf and
        // BRepBuilderAPI_Transform, not BRepBuilderAPI_GTransform.
        //
        // This is not an optimization. GTransform runs every surface through
        // BRepTools_GTrsfModification, which re-approximates it -- so a box's
        // six planes come back as general surfaces that BRepAdaptor_Surface
        // no longer reports as GeomAbs_Plane, even for an identity transform.
        // Datum placement (Evaluator's `.placement`) goes through here for
        // every primitive and every sketch profile, so before this branch
        // *nothing* in a document had an analytic planar face at all, and
        // sketching on a face (ROADMAP.md Phase 6b) found no plane to sit on.
        // Measured, not assumed: a Shape.box has 6 planar faces, the same box
        // through an identity `.placement` had 0.
        //
        // gp_Trsf::SetValues is itself the test -- it accepts a matrix that
        // is orthogonal up to a uniform scale and throws
        // Standard_ConstructionError otherwise, which is exactly the class of
        // matrix BRepBuilderAPI_Transform can handle. A genuinely non-rigid
        // matrix (SS3.3 allows one) still falls through to GTransform.
        TopoDS_Shape transformed;
        bool rigid = true;
        gp_Trsf trsf;
        try {
            trsf.SetValues(
                matrix[0], matrix[1], matrix[2], matrix[3],
                matrix[4], matrix[5], matrix[6], matrix[7],
                matrix[8], matrix[9], matrix[10], matrix[11]);
        } catch (const Standard_Failure&) {
            rigid = false;
        } catch (...) {
            rigid = false;
        }

        if (rigid) {
            BRepBuilderAPI_Transform transform(shape->shape, trsf, false);
            if (!transform.IsDone()) {
                setError(result, "transform did not complete (IsDone() == false)");
                return result;
            }
            transformed = transform.Shape();
        } else {
            gp_GTrsf gtrsf;
            for (int row = 0; row < 3; ++row) {
                for (int col = 0; col < 4; ++col) {
                    gtrsf.SetValue(row + 1, col + 1, matrix[row * 4 + col]);
                }
            }
            BRepBuilderAPI_GTransform transform(shape->shape, gtrsf, false);
            if (!transform.IsDone()) {
                setError(result, "transform did not complete (IsDone() == false)");
                return result;
            }
            transformed = transform.Shape();
        }

        // A rigid move can't make a valid shape invalid, and checking was
        // most of an extrude's time (U13 round 5: ~40 ms of 55 for a line
        // of text on the Mac, every drag step). A scale or shear can.
        if (!rigid) {
            BRepCheck_Analyzer analyzer(transformed);
            if (!analyzer.IsValid()) {
                setError(result, "transform result failed BRepCheck_Analyzer validation");
                return result;
            }
        }

        *outShape = new KShape{transformed};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

namespace {

/// Why a boolean failed, in words, from OCCT's report (HANDOFF 6.4.3: it
/// said only "IsDone() == false").
std::string booleanFailureReason(const BRepAlgoAPI_BooleanOperation& operation) {
    struct Known { occ::handle<Standard_Type> type; const char* words; };
    const Known known[] = {
        {STANDARD_TYPE(BOPAlgo_AlertSelfInterferingShape), "a body crosses itself"},
        {STANDARD_TYPE(BOPAlgo_AlertAcquiredSelfIntersection), "the result would cross itself"},
        {STANDARD_TYPE(BOPAlgo_AlertIntersectionOfPairOfShapesFailed), "two of the faces couldn't be intersected"},
        {STANDARD_TYPE(BOPAlgo_AlertIntersectionFailed), "the faces couldn't be intersected"},
        {STANDARD_TYPE(BOPAlgo_AlertBuildingPCurveFailed), "an edge couldn't be placed on its face"},
        {STANDARD_TYPE(BOPAlgo_AlertTooSmallEdge), "an edge is too small to work with"},
        {STANDARD_TYPE(BOPAlgo_AlertNotSplittableEdge), "an edge couldn't be split"},
        {STANDARD_TYPE(BOPAlgo_AlertSolidBuilderFailed), "the result couldn't be made solid"},
        {STANDARD_TYPE(BOPAlgo_AlertShellSplitterFailed), "the result's shell couldn't be split"},
        {STANDARD_TYPE(BOPAlgo_AlertBuilderFailed), "the result couldn't be built"},
        {STANDARD_TYPE(BOPAlgo_AlertNullInputShapes), "a body is empty"},
        {STANDARD_TYPE(BOPAlgo_AlertEmptyShape), "a body is empty"},
        {STANDARD_TYPE(BOPAlgo_AlertUnsupportedType), "a body is of a kind it can't combine"},
    };
    for (const Known& k : known) {
        if (operation.HasError(k.type)) return k.words;
    }
    std::ostringstream dump;
    operation.DumpErrors(dump);
    std::string text = dump.str();
    return text.empty() ? "it didn't complete" : text;
}

/// `op` on `target` with every one of `tools` at once -- one boolean, one
/// unify, one check, whatever the count (HANDOFF 6.4.2: a pattern of N ran
/// N-1 booleans, each with its own unify and check).
KResult runBoolean(const KShape* target, const KShape* const* tools, uint32_t toolCount, KBooleanOp op,
                   double fuzzyValue, bool explainNearTouching, KShape** outShape, KIndexList* outSectionEdges) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;
    if (outSectionEdges != nullptr) {
        outSectionEdges->indices = nullptr;
        outSectionEdges->count = 0;
    }
    if (target == nullptr || toolCount == 0) {
        setError(result, "k_boolean: shape is null");
        return result;
    }
    for (uint32_t i = 0; i < toolCount; ++i) {
        if (tools[i] == nullptr) {
            setError(result, "k_boolean: shape is null");
            return result;
        }
    }

    try {
        std::unique_ptr<BRepAlgoAPI_BooleanOperation> operation;
        switch (op) {
        case K_BOOLEAN_UNION:
            operation.reset(new BRepAlgoAPI_Fuse());
            break;
        case K_BOOLEAN_SUBTRACT:
            operation.reset(new BRepAlgoAPI_Cut());
            break;
        case K_BOOLEAN_INTERSECT:
            operation.reset(new BRepAlgoAPI_Common());
            break;
        }

        // The two-shape constructors (e.g. BRepAlgoAPI_Fuse(s1, s2)) call
        // Build() internally, before SetFuzzyValue could take effect -- the
        // default constructor + SetArguments/SetTools split is the only way
        // to set fuzzy tolerance (cad-app-design.md SS8.1's retry ladder)
        // before the first Build().
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(target->shape);
        NCollection_List<TopoDS_Shape> toolList;
        for (uint32_t i = 0; i < toolCount; ++i) toolList.Append(tools[i]->shape);
        operation->SetArguments(arguments);
        operation->SetTools(toolList);
        if (fuzzyValue > 0) {
            operation->SetFuzzyValue(fuzzyValue);
        }
        // U13 round 5 (extrusions slow on the phone): every core -- text is
        // hundreds of small faces against a few big ones (a line of text
        // joined to a cylinder: 112 -> 90 ms on the Mac). Oriented boxes
        // were measured too and didn't help.
        operation->SetRunParallel(true);
        // Leave the inputs alone: without this the operation may change the
        // tolerances of the arguments' own sub-shapes in place -- and those
        // are cached shapes the main thread is reading (picking,
        // highlighting) while this runs.
        operation->SetNonDestructive(true);
        operation->Build();

        if (!operation->IsDone() || operation->HasErrors()) {
            const std::string reason = "the boolean failed: " + booleanFailureReason(*operation);
            setError(result, reason.c_str());
            // SS8.1: "faces are nearly touching" -- a hedge, not a diagnosis;
            // near-but-nonzero separation between the operands is the
            // textbook near-tangent-face failure mode. Only on the ladder's
            // last rung (HANDOFF 6.4.3): it was computed on every retry.
            if (explainNearTouching) {
                static constexpr double kNearTangentThreshold = 0.01; // mm
                for (uint32_t i = 0; i < toolCount; ++i) {
                    BRepExtrema_DistShapeShape distance(target->shape, tools[i]->shape);
                    if (distance.IsDone() && distance.NbSolution() > 0 && distance.Value() > 0
                        && distance.Value() < kNearTangentThreshold) {
                        appendHint(result, "faces are nearly touching");
                        break;
                    }
                }
            }
            return result;
        }

        TopoDS_Shape resultShape = operation->Shape();

        // cad-app-design.md SS4.4 step 4: not optional. Skipping this leaves
        // spurious coplanar-face seams that break fillets downstream.
        ShapeUpgrade_UnifySameDomain unify(resultShape, true, true, false);
        unify.Build();
        resultShape = unify.Shape();

        // Serial: the parallel check measured 48 ms against 20 for the same
        // text-on-cylinder result -- thread overhead swamps the work.
        BRepCheck_Analyzer analyzer(resultShape);
        if (!analyzer.IsValid()) {
            setError(result, "boolean result failed BRepCheck_Analyzer validation");
            return result;
        }

        if (outSectionEdges != nullptr) {
            // JunctionRef.between's "edges shared between the boundaries of
            // A and B" (cad-app-design.md SS3.4) -- BRepAlgoAPI's own
            // SectionEdges() gives exactly the intersection-curve edges
            // between the two operands. Matched back onto the *returned*
            // (post-unify) shape by geometric midpoint proximity rather than
            // TopoDS_Shape identity, since UnifySameDomain may have replaced
            // some edge/face TShapes even where it left the geometry alone.
            std::vector<TopoDS_Edge> resultEdges = enumerateEdges(resultShape);
            std::vector<gp_Pnt> resultMidpoints;
            resultMidpoints.reserve(resultEdges.size());
            for (const TopoDS_Edge& e : resultEdges) {
                resultMidpoints.push_back(edgeMidpoint(e));
            }

            std::vector<uint32_t> sectionIndices;
            const NCollection_List<TopoDS_Shape>& sectionEdges = operation->SectionEdges();
            for (NCollection_List<TopoDS_Shape>::Iterator it(sectionEdges); it.More(); it.Next()) {
                TopoDS_Edge sectionEdge = TopoDS::Edge(it.Value());
                gp_Pnt sectionMid = edgeMidpoint(sectionEdge);

                double bestDist = -1;
                int bestIndex = -1;
                for (size_t i = 0; i < resultMidpoints.size(); ++i) {
                    double d = sectionMid.Distance(resultMidpoints[i]);
                    if (bestDist < 0 || d < bestDist) {
                        bestDist = d;
                        bestIndex = static_cast<int>(i);
                    }
                }

                static constexpr double kMatchTolerance = 1e-3; // mm
                if (bestIndex >= 0 && bestDist < kMatchTolerance) {
                    uint32_t idx = static_cast<uint32_t>(bestIndex);
                    if (std::find(sectionIndices.begin(), sectionIndices.end(), idx) == sectionIndices.end()) {
                        sectionIndices.push_back(idx);
                    }
                }
            }
            *outSectionEdges = makeIndexList(sectionIndices);
        }

        *outShape = new KShape{resultShape};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "k_boolean: unexpected exception");
    }
    return result;
}

} // namespace

KResult k_boolean(const KShape* target, const KShape* tool, KBooleanOp op, double fuzzyValue, bool explainNearTouching,
                   KShape** outShape, KIndexList* outSectionEdges) {
    const KShape* tools[] = {tool};
    return runBoolean(target, tools, 1, op, fuzzyValue, explainNearTouching, outShape, outSectionEdges);
}

KResult k_boolean_many(const KShape* target, const KShape* const* tools, uint32_t toolCount, KBooleanOp op,
                       double fuzzyValue, bool explainNearTouching, KShape** outShape) {
    return runBoolean(target, tools, toolCount, op, fuzzyValue, explainNearTouching, outShape, nullptr);
}

uint32_t k_edge_count(const KShape* shape) {
    if (shape == nullptr) {
        return 0;
    }
    return static_cast<uint32_t>(shape->topology().edges.size());
}

KResult k_classify_edge_convexity(const KShape* shape, KIndexList* outConvex, KIndexList* outConcave) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    outConvex->indices = nullptr;
    outConvex->count = 0;
    outConcave->indices = nullptr;
    outConcave->count = 0;

    if (shape == nullptr) {
        setError(result, "k_classify_edge_convexity: shape is null");
        return result;
    }

    try {
        const KTopology& topology = shape->topology();
        const std::vector<TopoDS_Edge>& edges = topology.edges;
        const EdgeFaceMap& edgeFaces = topology.edgeFaces;

        // HANDOFF 6.4.1: each edge is classified from the two faces' local
        // geometry (ChFi3d::DefineConnectType, what OCCT's own fillets use,
        // orientation-aware) -- a solid classifier probe per edge took 578 ms
        // on a 376-face body. The probe is kept for the edges that test
        // can't decide.
        //
        // The probe, as before: classifying by a cross product of the two
        // face normals is antisymmetric in their order, and
        // NCollection_List's ancestor order isn't canonical. The two outward
        // normals n1/n2 split the space round the edge into four quadrants;
        // n1-n2 points into a "mixed" one -- empty beside a convex edge,
        // material beside a concave one -- whichever order the faces come in.
        std::unique_ptr<BRepClass3d_SolidClassifier> classifier;
        static constexpr double kProbeDistance = 1e-3; // mm
        static constexpr double kClassifyTolerance = 1e-6;
        static constexpr double kSinTolerance = 1e-6;

        std::vector<uint32_t> convex;
        std::vector<uint32_t> concave;

        for (uint32_t i = 0; i < edges.size(); ++i) {
            const TopoDS_Edge& edge = edges[i];
            if (!edgeFaces.Contains(edge)) {
                continue;
            }
            const NCollection_List<TopoDS_Shape>& faces = edgeFaces.FindFromKey(edge);
            if (faces.Extent() != 2) {
                continue; // only classify manifold two-face edges
            }

            NCollection_List<TopoDS_Shape>::Iterator it(faces);
            TopoDS_Face face1 = TopoDS::Face(it.Value());
            it.Next();
            TopoDS_Face face2 = TopoDS::Face(it.Value());

            switch (ChFi3d::DefineConnectType(edge, face1, face2, kSinTolerance, true)) {
            case ChFiDS_Convex: convex.push_back(i); continue;
            case ChFiDS_Concave: concave.push_back(i); continue;
            case ChFiDS_Tangential: case ChFiDS_FreeBound: continue; // smooth or open: neither
            case ChFiDS_Mixed: case ChFiDS_Other: break; // undecided: probe
            }

            gp_Dir n1, n2;
            if (!faceNormalNearEdge(face1, edge, n1) || !faceNormalNearEdge(face2, edge, n2)) {
                continue;
            }

            gp_Vec diff = gp_Vec(n1) - gp_Vec(n2);
            if (diff.Magnitude() < 1e-9) {
                continue; // faces ~coplanar at this edge -- not meaningfully convex or concave
            }

            if (!classifier) classifier = std::make_unique<BRepClass3d_SolidClassifier>(shape->shape);
            gp_Pnt probe = edgeMidpoint(edge).Translated(diff.Normalized() * kProbeDistance);
            classifier->Perform(probe, kClassifyTolerance);
            switch (classifier->State()) {
            case TopAbs_OUT:
                convex.push_back(i);
                break;
            case TopAbs_IN:
                concave.push_back(i);
                break;
            default:
                break; // ON/UNKNOWN: ambiguous at this probe distance, skip
            }
        }

        *outConvex = makeIndexList(convex);
        *outConcave = makeIndexList(concave);
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_edges_parallel_to(const KShape* shape, double dx, double dy, double dz,
                             double angleToleranceDegrees, KIndexList* out) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    out->indices = nullptr;
    out->count = 0;

    if (shape == nullptr) {
        setError(result, "k_edges_parallel_to: shape is null");
        return result;
    }

    try {
        gp_Vec target(dx, dy, dz);
        if (target.Magnitude() < 1e-12) {
            setError(result, "k_edges_parallel_to: zero direction vector");
            return result;
        }

        double tolRad = angleToleranceDegrees * M_PI / 180.0;
        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        std::vector<uint32_t> matches;

        for (uint32_t i = 0; i < edges.size(); ++i) {
            BRepAdaptor_Curve curve(edges[i]);
            double tMid = (curve.FirstParameter() + curve.LastParameter()) / 2.0;
            gp_Pnt p;
            gp_Vec tangent;
            curve.D1(tMid, p, tangent);
            if (tangent.Magnitude() < 1e-12) {
                continue;
            }
            double angle = tangent.Angle(target); // [0, pi]
            double deviation = std::min(angle, M_PI - angle); // parallel, either direction
            if (deviation <= tolRad) {
                matches.push_back(i);
            }
        }

        *out = makeIndexList(matches);
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_nearest_edge_to_point(const KShape* shape, double px, double py, double pz,
                                 uint32_t* outIndex) {
    double distance = 0;
    return k_nearest_edge_to_point_distance(shape, px, py, pz, outIndex, &distance);
}

KResult k_edge_midpoint(const KShape* shape, uint32_t edgeIndex, double outPoint[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_edge_midpoint: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        if (edgeIndex >= edges.size()) {
            setError(result, "k_edge_midpoint: edge index out of range");
            return result;
        }
        const TopoDS_Edge& edge = edges[edgeIndex];
        gp_Pnt p;
        if (BRep_Tool::Degenerated(edge)) {
            TopoDS_Vertex v1, v2;
            TopExp::Vertices(edge, v1, v2);
            p = BRep_Tool::Pnt(v1);
        } else {
            BRepAdaptor_Curve curve(edge);
            const double first = curve.FirstParameter(), last = curve.LastParameter();
            const double length = GCPnts_AbscissaPoint::Length(curve, first, last);
            GCPnts_AbscissaPoint half(curve, length / 2, first);
            p = curve.Value(half.IsDone() ? half.Parameter() : (first + last) / 2);
        }
        outPoint[0] = p.X();
        outPoint[1] = p.Y();
        outPoint[2] = p.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "k_edge_midpoint: unexpected exception");
    }
    return result;
}

KResult k_nearest_edge_to_point_distance(const KShape* shape, double px, double py, double pz,
                                          uint32_t* outIndex, double* outDistance) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';

    if (shape == nullptr) {
        setError(result, "k_nearest_edge_to_point: shape is null");
        return result;
    }

    try {
        gp_Pnt target(px, py, pz);
        const KTopology& topology = shape->topology();
        const std::vector<TopoDS_Edge>& edges = topology.edges;
        if (edges.empty()) {
            setError(result, "k_nearest_edge_to_point: shape has no edges");
            return result;
        }

        // HANDOFF 6.4.1: nearest box first, and an edge is measured only
        // while its box could still beat the best (was one
        // BRepExtrema_DistShapeShape per edge: 2.4 ms on a 376-face body).
        Bnd_Box here;
        here.Add(target);
        std::vector<std::pair<double, uint32_t>> order;
        order.reserve(edges.size());
        for (uint32_t i = 0; i < edges.size(); ++i) {
            const Bnd_Box& box = topology.edgeBoxes[i];
            order.emplace_back(box.IsWhole() || box.IsVoid() ? 0.0 : box.Distance(here), i);
        }
        std::sort(order.begin(), order.end());

        double bestDist = -1;
        uint32_t bestIndex = 0;
        for (const auto& [boxDistance, i] : order) {
            if (bestDist >= 0 && boxDistance > bestDist + 1e-9) break;
            double d = pointToEdgeDistance(target, edges[i]);
            if (d < 0) continue;
            // Ties go to the lower index, as the old in-order scan had them.
            if (bestDist < 0 || d < bestDist - 1e-12 || (std::abs(d - bestDist) <= 1e-12 && i < bestIndex)) {
                bestDist = d;
                bestIndex = i;
            }
        }

        if (bestDist < 0) {
            setError(result, "k_nearest_edge_to_point: distance computation failed for every edge");
            return result;
        }

        *outIndex = bestIndex;
        if (outDistance != nullptr) *outDistance = bestDist;
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "k_nearest_edge_to_point: unexpected exception");
    }
    return result;
}

KResult k_tangent_chain_from(const KShape* shape, uint32_t seedIndex,
                              double angleToleranceDegrees, KIndexList* out) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    out->indices = nullptr;
    out->count = 0;

    if (shape == nullptr) {
        setError(result, "k_tangent_chain_from: shape is null");
        return result;
    }

    try {
        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        if (seedIndex >= edges.size()) {
            setError(result, "k_tangent_chain_from: seedIndex out of range");
            return result;
        }

        const EdgeFaceMap& vertexEdges = shape->topology().vertexEdges; // keyed by vertex
        const auto& edgeIndex = shape->topology().edgeIndex;

        double angleTolRad = angleToleranceDegrees * M_PI / 180.0;

        std::vector<bool> visited(edges.size(), false);
        std::vector<uint32_t> chain;
        std::vector<uint32_t> frontier;
        visited[seedIndex] = true;
        chain.push_back(seedIndex);
        frontier.push_back(seedIndex);

        while (!frontier.empty()) {
            uint32_t current = frontier.back();
            frontier.pop_back();
            const TopoDS_Edge& currentEdge = edges[current];

            TopoDS_Vertex v1, v2;
            TopExp::Vertices(currentEdge, v1, v2);
            TopoDS_Vertex vertices[2] = {v1, v2};

            for (const TopoDS_Vertex& v : vertices) {
                if (v.IsNull() || !vertexEdges.Contains(v)) {
                    continue;
                }
                const NCollection_List<TopoDS_Shape>& adjacent = vertexEdges.FindFromKey(v);
                for (NCollection_List<TopoDS_Shape>::Iterator it(adjacent); it.More(); it.Next()) {
                    // Its index from the cached map (HANDOFF 6.4.1: this
                    // scanned every edge for each neighbour).
                    const int found = edgeIndex.FindIndex(it.Value());
                    if (found < 1) continue;
                    const size_t i = static_cast<size_t>(found - 1);
                    if (visited[i]) continue;
                    gp_Vec t1 = edgeTangentAtVertex(currentEdge, v);
                    gp_Vec t2 = edgeTangentAtVertex(edges[i], v);
                    if (t1.Magnitude() < 1e-12 || t2.Magnitude() < 1e-12) {
                        continue;
                    }
                    double angle = t1.Angle(t2); // [0, pi]
                    // Continuity through the shared vertex: near-parallel
                    // or near-antiparallel, since each edge's own D1
                    // direction is independent of chain traversal order.
                    double deviation = std::min(angle, M_PI - angle);
                    if (deviation <= angleTolRad) {
                        visited[i] = true;
                        uint32_t idx = static_cast<uint32_t>(i);
                        chain.push_back(idx);
                        frontier.push_back(idx);
                    }
                }
            }
        }

        *out = makeIndexList(chain);
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_fillet_edges(const KShape* shape, const uint32_t* edgeIndices, uint32_t edgeCount,
                        double radius, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (shape == nullptr) {
        setError(result, "k_fillet_edges: shape is null");
        return result;
    }
    if (edgeCount == 0) {
        setError(result, "k_fillet_edges: no edges given");
        return result;
    }

    try {
        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        std::vector<uint32_t> requestedIndices(edgeIndices, edgeIndices + edgeCount);
        BRepFilletAPI_MakeFillet mkFillet(shape->shape);
        for (uint32_t idx : requestedIndices) {
            if (idx >= edges.size()) {
                setError(result, "k_fillet_edges: edge index out of range");
                return result;
            }
            mkFillet.Add(radius, edges[idx]);
        }
        mkFillet.Build();

        if (!mkFillet.IsDone()) {
            // OCCT's own account first (HANDOFF 6.4.7), then the hints.
            const std::string why = "the fillet failed: " + filletFailureReport(mkFillet);
            setError(result, why.c_str());
            appendFilletChamferDiagnosis(result, shape->shape, edges, requestedIndices, radius);
            return result;
        }

        TopoDS_Shape filleted = mkFillet.Shape();
        BRepCheck_Analyzer analyzer(filleted);
        if (!analyzer.IsValid()) {
            setError(result, "fillet result failed BRepCheck_Analyzer validation");
            appendFilletChamferDiagnosis(result, shape->shape, edges, requestedIndices, radius);
            return result;
        }

        *outShape = new KShape{filleted};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_chamfer_edges(const KShape* shape, const uint32_t* edgeIndices, uint32_t edgeCount,
                         double distance, bool hasAngle, double angleDegrees, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (shape == nullptr) {
        setError(result, "k_chamfer_edges: shape is null");
        return result;
    }
    if (edgeCount == 0) {
        setError(result, "k_chamfer_edges: no edges given");
        return result;
    }

    try {
        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        std::vector<uint32_t> requestedIndices(edgeIndices, edgeIndices + edgeCount);
        const EdgeFaceMap& edgeFaces = shape->topology().edgeFaces;
        const auto& faceIndex = shape->topology().faceIndex;

        BRepFilletAPI_MakeChamfer mkChamfer(shape->shape);
        for (uint32_t idx : requestedIndices) {
            if (idx >= edges.size()) {
                setError(result, "k_chamfer_edges: edge index out of range");
                return result;
            }
            const TopoDS_Edge& edge = edges[idx];
            if (!hasAngle) {
                mkChamfer.Add(distance, edge);
                continue;
            }
            if (!edgeFaces.Contains(edge) || edgeFaces.FindFromKey(edge).IsEmpty()) {
                setError(result, "k_chamfer_edges: edge has no adjacent face for an angle chamfer");
                return result;
            }
            // The face the angle is measured from: the edge's face with the
            // lowest index, the same one every rebuild (HANDOFF 6.4.7: the
            // ancestor list's first isn't canonical, and the chamfer's
            // long side could flip between rebuilds).
            TopoDS_Face face;
            int lowest = 0;
            for (NCollection_List<TopoDS_Shape>::Iterator it(edgeFaces.FindFromKey(edge)); it.More(); it.Next()) {
                const int index = faceIndex.FindIndex(it.Value());
                if (index > 0 && (lowest == 0 || index < lowest)) { lowest = index; face = TopoDS::Face(it.Value()); }
            }
            if (face.IsNull()) face = TopoDS::Face(edgeFaces.FindFromKey(edge).First());
            mkChamfer.AddDA(distance, angleDegrees * M_PI / 180.0, edge, face);
        }
        mkChamfer.Build();

        if (!mkChamfer.IsDone()) {
            setError(result, "chamfer did not complete (IsDone() == false)");
            appendFilletChamferDiagnosis(result, shape->shape, edges, requestedIndices, distance);
            return result;
        }

        TopoDS_Shape chamfered = mkChamfer.Shape();
        BRepCheck_Analyzer analyzer(chamfered);
        if (!analyzer.IsValid()) {
            setError(result, "chamfer result failed BRepCheck_Analyzer validation");
            appendFilletChamferDiagnosis(result, shape->shape, edges, requestedIndices, distance);
            return result;
        }

        *outShape = new KShape{chamfered};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

double k_max_tolerance(const KShape* shape) {
    if (shape == nullptr) {
        return 0.0;
    }
    try {
        double maxTolerance = 0.0;

        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> vertices;
        TopExp::MapShapes(shape->shape, TopAbs_VERTEX, vertices);
        for (int i = 1; i <= vertices.Extent(); ++i) {
            maxTolerance = std::max(maxTolerance, BRep_Tool::Tolerance(TopoDS::Vertex(vertices.FindKey(i))));
        }

        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        for (const TopoDS_Edge& edge : edges) {
            maxTolerance = std::max(maxTolerance, BRep_Tool::Tolerance(edge));
        }

        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        for (const TopoDS_Face& face : faces) {
            maxTolerance = std::max(maxTolerance, BRep_Tool::Tolerance(face));
        }

        return maxTolerance;
    } catch (const Standard_Failure&) {
        return 0.0;
    } catch (...) {
        return 0.0;
    }
}

KResult k_fix_shape(const KShape* shape, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (shape == nullptr) {
        setError(result, "k_fix_shape: shape is null");
        return result;
    }

    try {
        Handle(ShapeFix_Shape) fixer = new ShapeFix_Shape(shape->shape);
        fixer->Perform();
        TopoDS_Shape fixed = fixer->Shape();

        BRepCheck_Analyzer analyzer(fixed);
        if (!analyzer.IsValid()) {
            setError(result, "k_fix_shape: result failed BRepCheck_Analyzer validation");
            return result;
        }

        *outShape = new KShape{fixed};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

void k_free_index_list(KIndexList* list) {
    if (list == nullptr) {
        return;
    }
    std::free(list->indices);
    list->indices = nullptr;
    list->count = 0;
}

KResult k_tessellate(const KShape* shape, double deflection, KMeshOut* out) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    out->vertices = nullptr;
    out->vertexCount = 0;
    out->indices = nullptr;
    out->indexCount = 0;
    out->faceIds = nullptr;
    out->normals = nullptr;

    if (shape == nullptr) {
        setError(result, "k_tessellate: shape is null");
        return result;
    }

    try {
        TopoDS_Shape s = shape->shape;
        // Meshed once (HANDOFF 6.4.6): k_tessellate and k_edge_polylines are
        // called on the same copy, and the second mesher pass re-checked the
        // whole mesh (~12 ms) to change nothing.
        if (!BRepTools::Triangulation(s, deflection)) {
            BRepMesh_IncrementalMesh mesher(s, deflection, false, kAngularDeflection, true);
            if (!mesher.IsDone()) {
                setError(result, "tessellation did not complete (IsDone() == false)");
                return result;
            }
        }

        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        std::vector<float> verts;
        std::vector<uint32_t> idx;
        std::vector<uint32_t> faceIds;
        std::vector<float> normals;

        for (uint32_t faceIdx = 0; faceIdx < faces.size(); ++faceIdx) {
            const TopoDS_Face& face = faces[faceIdx];
            TopLoc_Location loc;
            Handle(Poly_Triangulation) tri = BRep_Tool::Triangulation(face, loc);
            if (tri.IsNull()) {
                continue;
            }

            const gp_Trsf& trsf = loc.Transformation();
            uint32_t baseIndex = static_cast<uint32_t>(verts.size() / 3);
            bool reversed = (face.Orientation() == TopAbs_REVERSED);
            // The surface's own normal at every node (U13): smooth shading
            // across a curved face instead of one flat shade per triangle.
            if (!tri->HasNormals()) BRepLib_ToolTriangulatedShape::ComputeNormals(face, tri);

            for (int i = 1; i <= tri->NbNodes(); ++i) {
                gp_Pnt p = tri->Node(i).Transformed(trsf);
                verts.push_back(static_cast<float>(p.X()));
                verts.push_back(static_cast<float>(p.Y()));
                verts.push_back(static_cast<float>(p.Z()));
                faceIds.push_back(faceIdx);
                gp_Dir n = tri->HasNormals() ? tri->Normal(i) : gp_Dir(0, 0, 1);
                n.Transform(trsf);
                if (reversed) n.Reverse();
                normals.push_back(static_cast<float>(n.X()));
                normals.push_back(static_cast<float>(n.Y()));
                normals.push_back(static_cast<float>(n.Z()));
            }

            for (int i = 1; i <= tri->NbTriangles(); ++i) {
                int n1, n2, n3;
                tri->Triangle(i).Get(n1, n2, n3);
                if (reversed) {
                    std::swap(n1, n2);
                }
                idx.push_back(baseIndex + static_cast<uint32_t>(n1 - 1));
                idx.push_back(baseIndex + static_cast<uint32_t>(n2 - 1));
                idx.push_back(baseIndex + static_cast<uint32_t>(n3 - 1));
            }
        }

        out->vertexCount = static_cast<uint32_t>(verts.size() / 3);
        out->indexCount = static_cast<uint32_t>(idx.size());

        if (out->vertexCount > 0) {
            out->vertices = static_cast<float*>(std::malloc(verts.size() * sizeof(float)));
            std::memcpy(out->vertices, verts.data(), verts.size() * sizeof(float));
            out->faceIds = static_cast<uint32_t*>(std::malloc(faceIds.size() * sizeof(uint32_t)));
            std::memcpy(out->faceIds, faceIds.data(), faceIds.size() * sizeof(uint32_t));
            out->normals = static_cast<float*>(std::malloc(normals.size() * sizeof(float)));
            std::memcpy(out->normals, normals.data(), normals.size() * sizeof(float));
        }
        if (out->indexCount > 0) {
            out->indices = static_cast<uint32_t*>(std::malloc(idx.size() * sizeof(uint32_t)));
            std::memcpy(out->indices, idx.data(), idx.size() * sizeof(uint32_t));
        }

        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

void k_free_mesh(KMeshOut* out) {
    if (out == nullptr) {
        return;
    }
    std::free(out->vertices);
    std::free(out->indices);
    std::free(out->faceIds);
    std::free(out->normals);
    out->vertices = nullptr;
    out->indices = nullptr;
    out->faceIds = nullptr;
    out->normals = nullptr;
    out->vertexCount = 0;
    out->indexCount = 0;
}

KResult k_edge_polylines(const KShape* shape, double deflection, KEdgePolylinesOut* out) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    out->points = nullptr;
    out->pointCount = 0;
    out->polylineStart = nullptr;
    out->polylineLength = nullptr;
    out->polylineEdgeIndex = nullptr;
    out->polylineCount = 0;

    if (shape == nullptr) {
        setError(result, "k_edge_polylines: shape is null");
        return result;
    }

    try {
        TopoDS_Shape s = shape->shape;
        // Meshed once (HANDOFF 6.4.6): k_tessellate and k_edge_polylines are
        // called on the same copy, and the second mesher pass re-checked the
        // whole mesh (~12 ms) to change nothing.
        if (!BRepTools::Triangulation(s, deflection)) {
            BRepMesh_IncrementalMesh mesher(s, deflection, false, kAngularDeflection, true);
            if (!mesher.IsDone()) {
                setError(result, "tessellation did not complete (IsDone() == false)");
                return result;
            }
        }

        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        EdgeFaceMap edgeFaces;
        TopExp::MapShapesAndAncestors(s, TopAbs_EDGE, TopAbs_FACE, edgeFaces);

        std::vector<float> points;
        std::vector<uint32_t> polylineStart;
        std::vector<uint32_t> polylineLength;
        std::vector<uint32_t> polylineEdgeIndex;

        for (uint32_t edgeIdx = 0; edgeIdx < edges.size(); ++edgeIdx) {
            const TopoDS_Edge& edge = edges[edgeIdx];
            if (BRep_Tool::Degenerated(edge)) {
                continue; // e.g. a cone apex -- zero-length, nothing to draw
            }
            // A seam (where a cylinder's surface wraps round to meet itself)
            // isn't an edge anyone drew: drawn, it could be picked, and a
            // fillet on it fails.
            if (edgeFaces.Contains(edge)) {
                bool seam = false;
                for (const TopoDS_Shape& f : edgeFaces.FindFromKey(edge)) {
                    if (BRep_Tool::IsClosed(edge, TopoDS::Face(f))) { seam = true; break; }
                }
                if (seam) continue;
            }

            std::vector<gp_Pnt> pts;

            // Primary path: pull the polyline OCCT already computed against
            // one adjacent face's triangulation (cad-app-design.md SS6.1) --
            // this is what keeps the edge line glued to the tessellated
            // surface instead of drifting off it at high curvature.
            if (edgeFaces.Contains(edge)) {
                const NCollection_List<TopoDS_Shape>& faces = edgeFaces.FindFromKey(edge);
                if (!faces.IsEmpty()) {
                    TopoDS_Face face = TopoDS::Face(faces.First());
                    TopLoc_Location loc;
                    Handle(Poly_Triangulation) tri = BRep_Tool::Triangulation(face, loc);
                    if (!tri.IsNull()) {
                        Handle(Poly_PolygonOnTriangulation) polygon =
                            BRep_Tool::PolygonOnTriangulation(edge, tri, loc);
                        if (!polygon.IsNull()) {
                            const gp_Trsf& trsf = loc.Transformation();
                            const TColStd_Array1OfInteger& nodes = polygon->Nodes();
                            pts.reserve(nodes.Length());
                            for (int i = nodes.Lower(); i <= nodes.Upper(); ++i) {
                                pts.push_back(tri->Node(nodes.Value(i)).Transformed(trsf));
                            }
                        }
                    }
                }
            }

            // Fallback: no polygon-on-triangulation available (free edge
            // with no adjacent face, or a face whose triangulation doesn't
            // carry one) -- sample the edge's own 3D curve directly so
            // every edge still produces a drawable polyline.
            if (pts.size() < 2) {
                pts.clear();
                BRepAdaptor_Curve curve(edge);
                static constexpr int kFallbackSamples = 12;
                double first = curve.FirstParameter();
                double last = curve.LastParameter();
                for (int i = 0; i < kFallbackSamples; ++i) {
                    double t = first + (last - first) * static_cast<double>(i) / static_cast<double>(kFallbackSamples - 1);
                    pts.push_back(curve.Value(t));
                }
            }

            if (pts.size() < 2) {
                continue;
            }

            polylineStart.push_back(static_cast<uint32_t>(points.size() / 3));
            polylineLength.push_back(static_cast<uint32_t>(pts.size()));
            polylineEdgeIndex.push_back(edgeIdx);
            for (const gp_Pnt& p : pts) {
                points.push_back(static_cast<float>(p.X()));
                points.push_back(static_cast<float>(p.Y()));
                points.push_back(static_cast<float>(p.Z()));
            }
        }

        out->pointCount = static_cast<uint32_t>(points.size() / 3);
        out->polylineCount = static_cast<uint32_t>(polylineStart.size());

        if (out->pointCount > 0) {
            out->points = static_cast<float*>(std::malloc(points.size() * sizeof(float)));
            std::memcpy(out->points, points.data(), points.size() * sizeof(float));
        }
        if (out->polylineCount > 0) {
            out->polylineStart = static_cast<uint32_t*>(std::malloc(polylineStart.size() * sizeof(uint32_t)));
            std::memcpy(out->polylineStart, polylineStart.data(), polylineStart.size() * sizeof(uint32_t));
            out->polylineLength = static_cast<uint32_t*>(std::malloc(polylineLength.size() * sizeof(uint32_t)));
            std::memcpy(out->polylineLength, polylineLength.data(), polylineLength.size() * sizeof(uint32_t));
            out->polylineEdgeIndex = static_cast<uint32_t*>(std::malloc(polylineEdgeIndex.size() * sizeof(uint32_t)));
            std::memcpy(out->polylineEdgeIndex, polylineEdgeIndex.data(), polylineEdgeIndex.size() * sizeof(uint32_t));
        }

        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

void k_free_edge_polylines(KEdgePolylinesOut* out) {
    if (out == nullptr) {
        return;
    }
    std::free(out->points);
    std::free(out->polylineStart);
    std::free(out->polylineLength);
    std::free(out->polylineEdgeIndex);
    out->points = nullptr;
    out->polylineStart = nullptr;
    out->polylineLength = nullptr;
    out->polylineEdgeIndex = nullptr;
    out->pointCount = 0;
    out->polylineCount = 0;
}

KResult k_make_face_from_profile(const KProfileSegment* segments, uint32_t count, KShape** outFace) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outFace = nullptr;

    if (segments == nullptr || count == 0) {
        setError(result, "k_make_face_from_profile: no segments given");
        return result;
    }

    try {
        if (count == 1 && segments[0].kind == K_PROFILE_CIRCLE) {
            const KProfileSegment& seg = segments[0];
            gp_Ax2 axis(gp_Pnt(seg.centerX, seg.centerY, 0), gp_Dir(0, 0, 1));
            GC_MakeCircle mkCircle(gp_Circ(axis, seg.radius));
            if (!mkCircle.IsDone()) {
                setError(result, "k_make_face_from_profile: degenerate circle");
                return result;
            }
            TopoDS_Edge edge = BRepBuilderAPI_MakeEdge(mkCircle.Value());
            BRepBuilderAPI_MakeWire mkWire(edge);
            if (!mkWire.IsDone()) {
                setError(result, "k_make_face_from_profile: circle wire construction failed");
                return result;
            }
            BRepBuilderAPI_MakeFace mkFace(mkWire.Wire(), true);
            if (!mkFace.IsDone()) {
                setError(result, "k_make_face_from_profile: circle face construction failed");
                return result;
            }
            *outFace = new KShape{mkFace.Shape()};
            result.ok = true;
            return result;
        }

        BRepBuilderAPI_MakeWire mkWire;
        for (uint32_t i = 0; i < count; ++i) {
            const KProfileSegment& seg = segments[i];
            switch (seg.kind) {
            case K_PROFILE_LINE: {
                gp_Pnt p1(seg.p1x, seg.p1y, 0);
                gp_Pnt p2(seg.p2x, seg.p2y, 0);
                if (p1.Distance(p2) < 1e-9) {
                    setError(result, "k_make_face_from_profile: degenerate line segment");
                    return result;
                }
                mkWire.Add(BRepBuilderAPI_MakeEdge(p1, p2));
                break;
            }
            case K_PROFILE_ARC: {
                gp_Ax2 axis(gp_Pnt(seg.centerX, seg.centerY, 0), gp_Dir(0, 0, 1));
                gp_Circ circ(axis, seg.radius);
                // `true` (sense): CCW from startAngle to endAngle, matching
                // planegcs's own "arcs assumed to be walked counterclockwise"
                // convention (Geo.h's DeriVector2::CalculateNormal doc).
                GC_MakeArcOfCircle mkArc(circ, seg.startAngle, seg.endAngle, true);
                if (!mkArc.IsDone()) {
                    setError(result, "k_make_face_from_profile: degenerate arc segment");
                    return result;
                }
                TopoDS_Edge arcEdge = BRepBuilderAPI_MakeEdge(mkArc.Value());
                if (seg.reversed) {
                    arcEdge.Reverse();
                }
                mkWire.Add(arcEdge);
                break;
            }
            case K_PROFILE_CIRCLE:
                setError(result, "k_make_face_from_profile: a circle segment must be the only segment");
                return result;
            }
            if (!mkWire.IsDone()) {
                setError(result, "k_make_face_from_profile: wire construction failed -- profile may not be a single connected loop (consecutive segments must share endpoints)");
                return result;
            }
        }

        BRepBuilderAPI_MakeFace mkFace(mkWire.Wire(), true);
        if (!mkFace.IsDone()) {
            setError(result, "k_make_face_from_profile: face construction failed -- profile may be open or self-intersecting");
            return result;
        }

        TopoDS_Shape face = mkFace.Shape();
        BRepCheck_Analyzer analyzer(face);
        if (!analyzer.IsValid()) {
            setError(result, "k_make_face_from_profile: result failed BRepCheck_Analyzer validation");
            return result;
        }

        *outFace = new KShape{face};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_make_faces_from_curves(const KCurveSegment* segments, const uint32_t* loopSegmentCounts, uint32_t loopCount,
                                 const uint32_t* loopsPerFace, uint32_t faceCount, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;
    if (segments == nullptr || loopSegmentCounts == nullptr || loopsPerFace == nullptr || faceCount == 0) {
        setError(result, "k_make_faces_from_curves: nothing to build");
        return result;
    }
    try {
        // Each loop as a wire of exact edges, end to end.
        std::vector<TopoDS_Wire> wires;
        size_t offset = 0;
        for (uint32_t l = 0; l < loopCount; ++l) {
            BRepBuilderAPI_MakeWire mkWire;
            uint32_t added = 0;
            for (uint32_t i = 0; i < loopSegmentCounts[l]; ++i) {
                const KCurveSegment& seg = segments[offset + i];
                int n = seg.kind == K_CURVE_LINE ? 2 : (seg.kind == K_CURVE_QUAD ? 3 : 4);
                gp_Pnt first(seg.p[0], seg.p[1], 0), last(seg.p[2 * (n - 1)], seg.p[2 * (n - 1) + 1], 0);
                if (first.Distance(last) < 1e-9 && seg.kind == K_CURVE_LINE) continue;
                if (seg.kind == K_CURVE_LINE) {
                    mkWire.Add(BRepBuilderAPI_MakeEdge(first, last));
                } else {
                    TColgp_Array1OfPnt poles(1, n);
                    for (int k = 0; k < n; ++k) poles.SetValue(k + 1, gp_Pnt(seg.p[2 * k], seg.p[2 * k + 1], 0));
                    Handle(Geom_BezierCurve) curve = new Geom_BezierCurve(poles);
                    mkWire.Add(BRepBuilderAPI_MakeEdge(curve));
                }
                if (!mkWire.IsDone()) {
                    setError(result, "k_make_faces_from_curves: a loop's pieces don't join end to end");
                    return result;
                }
                ++added;
            }
            offset += loopSegmentCounts[l];
            if (added == 0) {
                setError(result, "k_make_faces_from_curves: an empty loop");
                return result;
            }
            wires.push_back(mkWire.Wire());
        }

        std::vector<TopoDS_Shape> faces;
        uint32_t next = 0;
        for (uint32_t f = 0; f < faceCount; ++f) {
            uint32_t n = loopsPerFace[f];
            if (n == 0 || next + n > wires.size()) {
                setError(result, "k_make_faces_from_curves: face loop counts don't add up");
                return result;
            }
            BRepBuilderAPI_MakeFace mkFace(wires[next], true);
            if (!mkFace.IsDone()) {
                setError(result, "k_make_faces_from_curves: an outline didn't make a face");
                return result;
            }
            for (uint32_t h = 1; h < n; ++h) mkFace.Add(wires[next + h]);
            next += n;
            // Orient the outline and the holes properly, whichever way they
            // were drawn (a font's contours go either way).
            ShapeFix_Face fix(mkFace.Face());
            fix.FixOrientation();
            fix.Perform();
            faces.push_back(fix.Face());
        }

        if (faces.size() == 1) {
            *outShape = new KShape{faces[0]};
        } else {
            BRep_Builder builder;
            TopoDS_Compound compound;
            builder.MakeCompound(compound);
            for (const auto& face : faces) builder.Add(compound, face);
            *outShape = new KShape{compound};
        }
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_extrude_face(const KShape* face, double dx, double dy, double dz, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (face == nullptr) {
        setError(result, "k_extrude_face: face is null");
        return result;
    }

    try {
        gp_Vec direction(dx, dy, dz);
        if (direction.Magnitude() < 1e-12) {
            setError(result, "k_extrude_face: zero extrude vector");
            return result;
        }

        BRepPrimAPI_MakePrism mkPrism(face->shape, direction);
        mkPrism.Build();
        if (!mkPrism.IsDone()) {
            setError(result, "extrude did not complete (IsDone() == false)");
            return result;
        }

        TopoDS_Shape extruded = mkPrism.Shape();
        // No BRepCheck (HANDOFF 6.4.9): a valid face swept along a straight
        // line is valid by construction, and the check cost as much as the
        // sweep. (A revolve keeps its check: a profile crossing its axis
        // makes a solid that isn't.)

        *outShape = new KShape{extruded};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_revolve_face(const KShape* face,
                        double axisOx, double axisOy, double axisOz,
                        double axisDx, double axisDy, double axisDz,
                        double angleDegrees, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (face == nullptr) {
        setError(result, "k_revolve_face: face is null");
        return result;
    }

    try {
        gp_Vec axisDir(axisDx, axisDy, axisDz);
        if (axisDir.Magnitude() < 1e-12) {
            setError(result, "k_revolve_face: zero axis direction");
            return result;
        }
        gp_Ax1 axis(gp_Pnt(axisOx, axisOy, axisOz), gp_Dir(axisDir));

        BRepPrimAPI_MakeRevol mkRevol(face->shape, axis, angleDegrees * M_PI / 180.0);
        mkRevol.Build();
        if (!mkRevol.IsDone()) {
            setError(result, "revolve did not complete (IsDone() == false)");
            return result;
        }

        TopoDS_Shape revolved = mkRevol.Shape();
        BRepCheck_Analyzer analyzer(revolved);
        if (!analyzer.IsValid()) {
            setError(result, "revolve result failed BRepCheck_Analyzer validation");
            return result;
        }

        *outShape = new KShape{revolved};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

uint32_t k_face_count(const KShape* shape) {
    if (shape == nullptr) {
        return 0;
    }
    return static_cast<uint32_t>(shape->topology().faces.size());
}

KResult k_face_plane(const KShape* shape, uint32_t faceIndex, KFacePlane* outPlane) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';

    if (shape == nullptr) {
        setError(result, "k_face_plane: shape is null");
        return result;
    }

    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_face_plane: face index is out of range for this shape");
            return result;
        }
        if (!fillFacePlane(faces[faceIndex], faceIndex, *outPlane)) {
            setError(result, "that face isn't flat -- a sketch needs a planar face to sit on");
            return result;
        }
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_planar_face_at_point(const KShape* shape, double px, double py, double pz,
                                double nx, double ny, double nz,
                                double angleToleranceDegrees, KFacePlane* outPlane) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';

    if (shape == nullptr) {
        setError(result, "k_planar_face_at_point: shape is null");
        return result;
    }

    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        gp_Pnt target(px, py, pz);
        TopoDS_Vertex targetVertex = BRepBuilderAPI_MakeVertex(target).Vertex();

        double referenceLength = std::sqrt(nx * nx + ny * ny + nz * nz);
        if (referenceLength < 1e-12) {
            setError(result, "k_planar_face_at_point: reference normal is degenerate");
            return result;
        }
        double minCosine = std::cos(angleToleranceDegrees * M_PI / 180.0);

        double bestDist = -1;
        KFacePlane best{};
        for (uint32_t i = 0; i < faces.size(); ++i) {
            KFacePlane candidate{};
            if (!fillFacePlane(faces[i], i, candidate)) {
                continue; // not planar -- never a sketch plane, so never a candidate
            }
            double cosine = (candidate.normalX * nx + candidate.normalY * ny + candidate.normalZ * nz)
                / referenceLength;
            if (cosine < minCosine) {
                continue; // faces the wrong way -- see the header's note on why this comes first
            }
            BRepExtrema_DistShapeShape extrema(faces[i], targetVertex);
            if (!extrema.IsDone() || extrema.NbSolution() == 0) {
                continue;
            }
            double d = extrema.Value();
            if (bestDist < 0 || d < bestDist) {
                bestDist = d;
                best = candidate;
            }
        }

        if (bestDist < 0) {
            setError(result,
                     "the sketch's reference face is gone -- this body has no flat face pointing the same way near where the sketch was placed");
            return result;
        }

        *outPlane = best;
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_extract_face(const KShape* shape, uint32_t faceIndex, KShape** outFace) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outFace = nullptr;
    if (shape == nullptr) {
        setError(result, "k_extract_face: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_extract_face: face index is out of range for this shape");
            return result;
        }
        // Keep the face's own orientation so its outward normal survives.
        *outFace = new KShape{faces[faceIndex]};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_shell(const KShape* shape, const uint32_t* openFaces, uint32_t openCount, double thickness, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;
    if (shape == nullptr) {
        setError(result, "k_shell: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        NCollection_List<TopoDS_Shape> closing;
        for (uint32_t i = 0; i < openCount; ++i) {
            if (openFaces[i] >= faces.size()) {
                setError(result, "k_shell: face index is out of range for this shape");
                return result;
            }
            closing.Append(faces[openFaces[i]]);
        }
        if (openCount == 0) {
            // Measured (U11 spike): a closed shell comes back as the cavity
            // alone, not the walls around it.
            setError(result, "shell needs at least one open face");
            return result;
        }
        GProp_GProps before;
        BRepGProp::VolumeProperties(shape->shape, before);
        // Walls meeting in the middle aren't a shell. (The spike found the
        // ShapeFix rescue below will otherwise "succeed" at an impossible
        // thickness.)
        Bnd_Box bounds;
        BRepBndLib::AddOptimal(shape->shape, bounds, false, false);
        double x0, y0, z0, x1, y1, z1;
        bounds.Get(x0, y0, z0, x1, y1, z1);
        if (2 * thickness >= std::min({x1 - x0, y1 - y0, z1 - z0})) {
            setError(result, "the walls would meet in the middle -- try a thinner shell");
            return result;
        }
        // Intersection joins first (sharp outer corners stay sharp inside),
        // then arc joins -- the spike found each rescuing cases the other
        // fails. Negative offset: the walls grow inward from the outer skin,
        // so the part keeps its outside size.
        const char* lastError = "shell did not complete -- the walls may be thicker than a feature allows";
        struct Attempt { GeomAbs_JoinType join; bool intersection; bool fix; };
        const Attempt attempts[] = {
            {GeomAbs_Intersection, true, false}, {GeomAbs_Arc, false, false}, {GeomAbs_Arc, true, false},
            {GeomAbs_Arc, false, true}, {GeomAbs_Intersection, false, true},
        };
        for (const Attempt& attempt : attempts) {
            BRepOffsetAPI_MakeThickSolid maker;
            maker.MakeThickSolidByJoin(shape->shape, closing, -thickness, 1e-3, BRepOffset_Skin, attempt.intersection, false, attempt.join);
            if (!maker.IsDone()) continue;
            TopoDS_Shape shelled = maker.Shape();
            if (attempt.fix) {
                Handle(ShapeFix_Shape) fixer = new ShapeFix_Shape(shelled);
                fixer->Perform();
                shelled = fixer->Shape();
            }
            BRepCheck_Analyzer analyzer(shelled);
            if (!analyzer.IsValid()) {
                lastError = "shell produced an invalid solid -- try a thinner wall or fewer open faces";
                continue;
            }
            // MakeThickSolid can report success having hollowed nothing (the
            // spike's filleted box): the walls must have taken material out.
            GProp_GProps after;
            BRepGProp::VolumeProperties(shelled, after);
            if (after.Mass() <= 0 || after.Mass() > before.Mass() * 0.98) {
                lastError = "shell left the body solid -- OCCT couldn't offset one of its faces";
                continue;
            }
            // A repaired result can be "valid" with ~1mm tolerances (the
            // spike's filleted box): too loose for anything built on it.
            KShape probe{shelled};
            if (k_max_tolerance(&probe) > 0.01) {
                lastError = "shell came out too inexact to build on -- OCCT couldn't hollow it cleanly";
                continue;
            }
            // Walls grow inward: a result poking outside the body (the spike's
            // repaired filleted box came back 1mm taller) is wrong, not a shell.
            Bnd_Box outBounds;
            BRepBndLib::AddOptimal(shelled, outBounds, false, false);
            double a0, b0, c0, a1, b1, c1;
            outBounds.Get(a0, b0, c0, a1, b1, c1);
            const double slack = 1e-3 + thickness * 0.01;
            if (a0 < x0 - slack || b0 < y0 - slack || c0 < z0 - slack || a1 > x1 + slack || b1 > y1 + slack || c1 > z1 + slack) {
                lastError = "shell came out larger than the body -- OCCT couldn't hollow it cleanly";
                continue;
            }
            *outShape = new KShape{shelled};
            result.ok = true;
            return result;
        }
        setError(result, lastError);
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_face_normal_at(const KShape* shape, uint32_t faceIndex, double px, double py, double pz, double outNormal[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_face_normal_at: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_face_normal_at: face index is out of range for this shape");
            return result;
        }
        const TopoDS_Face& face = faces[faceIndex];
        GeomAPI_ProjectPointOnSurf projector(gp_Pnt(px, py, pz), BRep_Tool::Surface(face));
        if (projector.NbPoints() == 0) {
            setError(result, "k_face_normal_at: the point doesn't project onto the face");
            return result;
        }
        double u, v;
        projector.LowerDistanceParameters(u, v);
        BRepAdaptor_Surface surface(face);
        BRepLProp_SLProps props(surface, u, v, 1, 1e-6);
        if (!props.IsNormalDefined()) {
            setError(result, "k_face_normal_at: no normal there");
            return result;
        }
        gp_Dir n = props.Normal();
        if (face.Orientation() == TopAbs_REVERSED) n.Reverse();
        outNormal[0] = n.X(); outNormal[1] = n.Y(); outNormal[2] = n.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_thicken_face(const KShape* shape, uint32_t faceIndex, double distance, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;
    if (shape == nullptr) {
        setError(result, "k_thicken_face: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_thicken_face: face index is out of range for this shape");
            return result;
        }
        BRepOffset_MakeSimpleOffset maker(faces[faceIndex], distance);
        maker.SetBuildSolidFlag(true);
        maker.Perform();
        if (!maker.IsDone()) {
            setError(result, "offsetting that face did not complete -- the distance may be larger than its curvature allows");
            return result;
        }
        TopoDS_Shape solid = maker.GetResultShape();
        // Measured (U11 spike): offsetting a flat face outward comes back
        // inside out (negative volume); booleans need it the right way out.
        GProp_GProps props;
        BRepGProp::VolumeProperties(solid, props);
        if (props.Mass() < 0) solid.Reverse();
        BRepCheck_Analyzer analyzer(solid);
        if (!analyzer.IsValid()) {
            setError(result, "offsetting that face produced an invalid solid");
            return result;
        }
        *outShape = new KShape{solid};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_point_in_face(const KShape* shape, uint32_t faceIndex, double outPoint[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_point_in_face: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_point_in_face: face index is out of range for this shape");
            return result;
        }
        gp_Pnt p;
        gp_Pnt2d uv;
        occ::handle<IntTools_Context> context = new IntTools_Context();
        if (BOPTools_AlgoTools3D::PointInFace(faces[faceIndex], p, uv, context) != 0) {
            // No interior point found (shouldn't happen for a valid face):
            // fall back on the centre of mass.
            GProp_GProps props;
            BRepGProp::SurfaceProperties(faces[faceIndex], props);
            p = props.CentreOfMass();
        }
        outPoint[0] = p.X();
        outPoint[1] = p.Y();
        outPoint[2] = p.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "k_point_in_face: unexpected failure");
    }
    return result;
}

KResult k_curved_face_at_point(const KShape* shape, double px, double py, double pz, uint32_t* outIndex) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_curved_face_at_point: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        TopoDS_Vertex target = BRepBuilderAPI_MakeVertex(gp_Pnt(px, py, pz)).Vertex();
        double bestDist = -1;
        uint32_t best = 0;
        for (uint32_t i = 0; i < faces.size(); ++i) {
            KFacePlane plane{};
            if (fillFacePlane(faces[i], i, plane)) continue; // flat: not a candidate
            BRepExtrema_DistShapeShape extrema(faces[i], target);
            if (!extrema.IsDone() || extrema.NbSolution() == 0) continue;
            if (bestDist < 0 || extrema.Value() < bestDist) {
                bestDist = extrema.Value();
                best = i;
            }
        }
        if (bestDist < 0) {
            setError(result, "no curved face left near the one picked");
            return result;
        }
        *outIndex = best;
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "k_curved_face_at_point: unexpected failure");
    }
    return result;
}

KResult k_face_centroid(const KShape* shape, uint32_t faceIndex, double outPoint[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_face_centroid: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_face_centroid: face index is out of range for this shape");
            return result;
        }
        GProp_GProps props;
        BRepGProp::SurfaceProperties(faces[faceIndex], props);
        gp_Pnt c = props.CentreOfMass();
        outPoint[0] = c.X();
        outPoint[1] = c.Y();
        outPoint[2] = c.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

double k_volume(const KShape* shape) {
    if (shape == nullptr) {
        return 0;
    }
    try {
        GProp_GProps props;
        BRepGProp::VolumeProperties(shape->shape, props);
        return props.Mass();
    } catch (const Standard_Failure&) {
        return 0;
    } catch (...) {
        return 0;
    }
}

KResult k_mass_properties(const KShape* shape, double* outVolume, double* outArea, double outCentre[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_mass_properties: shape is null");
        return result;
    }
    try {
        GProp_GProps volume;
        BRepGProp::VolumeProperties(shape->shape, volume);
        GProp_GProps surface;
        BRepGProp::SurfaceProperties(shape->shape, surface);
        *outVolume = volume.Mass();
        *outArea = surface.Mass();
        const gp_Pnt c = volume.CentreOfMass();
        outCentre[0] = c.X(); outCentre[1] = c.Y(); outCentre[2] = c.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_min_distance(const KShape* a, const KShape* b, double* outDistance, double outPointA[3], double outPointB[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (a == nullptr || b == nullptr) {
        setError(result, "k_min_distance: shape is null");
        return result;
    }
    try {
        BRepExtrema_DistShapeShape distance(a->shape, b->shape);
        if (!distance.IsDone() || distance.NbSolution() == 0) {
            setError(result, "the distance couldn't be measured");
            return result;
        }
        *outDistance = distance.Value();
        const gp_Pnt pa = distance.PointOnShape1(1), pb = distance.PointOnShape2(1);
        outPointA[0] = pa.X(); outPointA[1] = pa.Y(); outPointA[2] = pa.Z();
        outPointB[0] = pb.X(); outPointB[1] = pb.Y(); outPointB[2] = pb.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_bounding_box(const KShape* shape, double outBox[6]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_bounding_box: shape is null");
        return result;
    }
    try {
        Bnd_Box box;
        // From the exact geometry, never the triangulation: the App
        // tessellates shapes on a background thread, and reading a face's
        // triangulation while BRepMesh writes it crashed (ROADMAP.md U7).
        BRepBndLib::Add(shape->shape, box, false);
        if (box.IsVoid()) {
            setError(result, "k_bounding_box: shape is empty");
            return result;
        }
        box.Get(outBox[0], outBox[1], outBox[2], outBox[3], outBox[4], outBox[5]);
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_copy_shape(const KShape* shape, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;
    if (shape == nullptr) {
        setError(result, "k_copy_shape: shape is null");
        return result;
    }
    try {
        BRepBuilderAPI_Copy copier(shape->shape, true, false);
        *outShape = new KShape{copier.Shape()};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_make_compound(const KShape* const* shapes, uint32_t count, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;
    try {
        TopoDS_Compound compound;
        BRep_Builder builder;
        builder.MakeCompound(compound);
        for (uint32_t i = 0; i < count; ++i) {
            if (shapes[i] != nullptr) {
                builder.Add(compound, shapes[i]->shape);
            }
        }
        *outShape = new KShape{compound};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

// MARK: - ROADMAP.md Phase U12: axes, Replace Face, section faces

KResult k_edge_axis(const KShape* shape, uint32_t edgeIndex, double outOrigin[3], double outDirection[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_edge_axis: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Edge>& edges = shape->topology().edges;
        if (edgeIndex >= edges.size()) {
            setError(result, "k_edge_axis: edge index is out of range for this shape");
            return result;
        }
        BRepAdaptor_Curve curve(edges[edgeIndex]);
        gp_Pnt o;
        gp_Dir d;
        switch (curve.GetType()) {
        case GeomAbs_Line: {
            o = curve.Value(curve.FirstParameter());
            d = curve.Line().Direction();
            break;
        }
        case GeomAbs_Circle: {
            gp_Circ c = curve.Circle();
            o = c.Location();
            d = c.Axis().Direction();
            break;
        }
        default:
            setError(result, "that edge is neither straight nor round, so it has no axis");
            return result;
        }
        outOrigin[0] = o.X(); outOrigin[1] = o.Y(); outOrigin[2] = o.Z();
        outDirection[0] = d.X(); outDirection[1] = d.Y(); outDirection[2] = d.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_face_axis(const KShape* shape, uint32_t faceIndex, double outOrigin[3], double outDirection[3]) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (shape == nullptr) {
        setError(result, "k_face_axis: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_face_axis: face index is out of range for this shape");
            return result;
        }
        BRepAdaptor_Surface surface(faces[faceIndex], true);
        gp_Ax1 axis;
        switch (surface.GetType()) {
        case GeomAbs_Cylinder: axis = surface.Cylinder().Axis(); break;
        case GeomAbs_Cone: axis = surface.Cone().Axis(); break;
        case GeomAbs_Sphere: axis = surface.Sphere().Position().Axis(); break;
        case GeomAbs_Torus: axis = surface.Torus().Axis(); break;
        default:
            setError(result, "that face isn't round, so it has no axis");
            return result;
        }
        gp_Pnt o = axis.Location();
        gp_Dir d = axis.Direction();
        outOrigin[0] = o.X(); outOrigin[1] = o.Y(); outOrigin[2] = o.Z();
        outDirection[0] = d.X(); outDirection[1] = d.Y(); outDirection[2] = d.Z();
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

namespace {

/// A square planar face `half` mm either way of `origin`'s projection onto
/// the plane -- an "infinite" plane, big enough to cut anything in reach.
TopoDS_Face bigPlanarFace(const gp_Pln& plane, const gp_Pnt& near, double half) {
    double u = 0, v = 0;
    gp_Vec offset(plane.Location(), near);
    u = offset.Dot(gp_Vec(plane.XAxis().Direction()));
    v = offset.Dot(gp_Vec(plane.YAxis().Direction()));
    return BRepBuilderAPI_MakeFace(plane, u - half, u + half, v - half, v + half).Face();
}

/// `face`'s surface grown so it cuts everything within `half` of `near`: a
/// plane as a big square, a cylinder or cone as its whole turn over a long
/// stretch of its axis, a sphere whole; any other surface as the face itself.
TopoDS_Face extendedTargetFace(const TopoDS_Face& face, const gp_Pnt& near, double half) {
    BRepAdaptor_Surface surface(face, true);
    switch (surface.GetType()) {
    case GeomAbs_Plane:
        return bigPlanarFace(surface.Plane(), near, half);
    case GeomAbs_Cylinder: {
        gp_Cylinder c = surface.Cylinder();
        double along = gp_Vec(c.Location(), near).Dot(gp_Vec(c.Axis().Direction()));
        return BRepBuilderAPI_MakeFace(c, 0, 2 * M_PI, along - half, along + half).Face();
    }
    case GeomAbs_Cone: {
        gp_Cone c = surface.Cone();
        // Along the cone's own generator, never through its apex.
        double apexV = -c.RefRadius() / std::sin(c.SemiAngle());
        double v0 = surface.FirstVParameter(), v1 = surface.LastVParameter();
        double lo = std::max(apexV + 1e-6 * std::abs(apexV) + 1e-9, std::min(v0, v1) - half);
        double hi = std::max(v0, v1) + half;
        if (apexV > std::max(v0, v1)) { hi = std::min(apexV - 1e-9, hi); lo = std::min(v0, v1) - half; }
        return BRepBuilderAPI_MakeFace(c, 0, 2 * M_PI, lo, hi).Face();
    }
    case GeomAbs_Sphere:
        return BRepBuilderAPI_MakeFace(surface.Sphere()).Face();
    default:
        return face;
    }
}

TopoDS_Shape prismOf(const TopoDS_Face& face, const gp_Vec& v) {
    BRepPrimAPI_MakePrism maker(face, v);
    maker.Build();
    TopoDS_Shape solid = maker.Shape();
    GProp_GProps props;
    BRepGProp::VolumeProperties(solid, props);
    if (props.Mass() < 0) solid.Reverse();
    return solid;
}

double bboxDiagonal(const TopoDS_Shape& shape) {
    Bnd_Box box;
    BRepBndLib::Add(shape, box);
    if (box.IsVoid()) return 0;
    return std::sqrt(box.SquareExtent());
}

} // namespace

KResult k_replace_face_tools(const KShape* shape, uint32_t faceIndex,
                             const KShape* target, uint32_t targetFaceIndex,
                             double ox, double oy, double oz, double nx, double ny, double nz,
                             KShape** outAdd, KShape** outRemove) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outAdd = nullptr;
    *outRemove = nullptr;
    if (shape == nullptr) {
        setError(result, "k_replace_face_tools: shape is null");
        return result;
    }
    try {
        const std::vector<TopoDS_Face>& faces = shape->topology().faces;
        if (faceIndex >= faces.size()) {
            setError(result, "k_replace_face_tools: face index is out of range for this shape");
            return result;
        }
        const TopoDS_Face& face = faces[faceIndex];
        KFacePlane plane{};
        if (!fillFacePlane(face, faceIndex, plane)) {
            setError(result, "Replace Face moves a flat face -- that one is curved");
            return result;
        }
        gp_Pnt pA(plane.originX, plane.originY, plane.originZ);
        gp_Dir nA(plane.normalX, plane.normalY, plane.normalZ);

        // Long enough to cross the target from anywhere on the body.
        double reach = bboxDiagonal(shape->shape);
        TopoDS_Face tool;
        if (target != nullptr) {
            const std::vector<TopoDS_Face>& targetFaces = target->topology().faces;
            if (targetFaceIndex >= targetFaces.size()) {
                setError(result, "k_replace_face_tools: target face index is out of range");
                return result;
            }
            Bnd_Box box;
            BRepBndLib::Add(targetFaces[targetFaceIndex], box);
            if (!box.IsVoid()) {
                double x0, y0, z0, x1, y1, z1;
                box.Get(x0, y0, z0, x1, y1, z1);
                reach += pA.Distance(gp_Pnt((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)) + std::sqrt(box.SquareExtent());
            }
            BRepAdaptor_Surface ts(targetFaces[targetFaceIndex], true);
            if (ts.GetType() == GeomAbs_Plane && std::abs(ts.Plane().Axis().Direction().Dot(nA)) < 0.02) {
                setError(result, "the target is square to the face -- the face can't be moved onto it");
                return result;
            }
            tool = extendedTargetFace(targetFaces[targetFaceIndex], pA, 4 * reach + 100);
        } else {
            gp_Dir nt(nx, ny, nz);
            if (std::abs(nt.Dot(nA)) < 0.02) {
                setError(result, "the target plane is square to the face -- the face can't be moved onto it");
                return result;
            }
            gp_Pnt o(ox, oy, oz);
            reach += pA.Distance(o);
            tool = bigPlanarFace(gp_Pln(o, nt), pA, 4 * reach + 100);
        }
        double L = 2 * reach + 10;
        TopoDS_Shape out = prismOf(face, gp_Vec(nA) * L);
        TopoDS_Shape in = prismOf(face, gp_Vec(nA) * -L);

        BRepAlgoAPI_Splitter splitter;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(out);
        arguments.Append(in);
        NCollection_List<TopoDS_Shape> tools;
        tools.Append(tool);
        splitter.SetArguments(arguments);
        splitter.SetTools(tools);
        splitter.Build();
        if (!splitter.IsDone()) {
            setError(result, "cutting the face's sweep with the target did not complete");
            return result;
        }

        // Keep the pieces that start at the face and stop at the target --
        // not the ones running on to the sweep's far end.
        double tol = 1e-6 * L + 1e-6;
        BRep_Builder builder;
        TopoDS_Compound adds, removes;
        builder.MakeCompound(adds);
        builder.MakeCompound(removes);
        int addCount = 0, removeCount = 0;
        for (TopExp_Explorer solids(splitter.Shape(), TopAbs_SOLID); solids.More(); solids.Next()) {
            const TopoDS_Shape& piece = solids.Current();
            double lo = 1e300, hi = -1e300;
            for (TopExp_Explorer vs(piece, TopAbs_VERTEX); vs.More(); vs.Next()) {
                double s = gp_Vec(pA, BRep_Tool::Pnt(TopoDS::Vertex(vs.Current()))).Dot(gp_Vec(nA));
                lo = std::min(lo, s);
                hi = std::max(hi, s);
            }
            GProp_GProps props;
            BRepGProp::VolumeProperties(piece, props);
            if (std::abs(props.Mass()) < 1e-9) continue;
            double side = gp_Vec(pA, props.CentreOfMass()).Dot(gp_Vec(nA));
            if (side > 0) {
                if (std::abs(lo) > tol || hi >= L - tol) continue;
                builder.Add(adds, piece);
                ++addCount;
            } else {
                if (std::abs(hi) > tol || lo <= -L + tol) continue;
                builder.Add(removes, piece);
                ++removeCount;
            }
        }
        if (addCount == 0 && removeCount == 0) {
            setError(result, "the target doesn't cross the face's way -- nothing to move it onto");
            return result;
        }
        if (addCount > 0) *outAdd = new KShape{adds};
        if (removeCount > 0) *outRemove = new KShape{removes};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_section_faces(const KShape* shape, double ox, double oy, double oz, double nx, double ny, double nz,
                        KShape** outFaces) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outFaces = nullptr;
    if (shape == nullptr) {
        setError(result, "k_section_faces: shape is null");
        return result;
    }
    try {
        gp_Pnt o(ox, oy, oz);
        double half = 2 * bboxDiagonal(shape->shape) + 10;
        Bnd_Box box;
        BRepBndLib::Add(shape->shape, box);
        gp_Pnt near = o;
        if (!box.IsVoid()) {
            double x0, y0, z0, x1, y1, z1;
            box.Get(x0, y0, z0, x1, y1, z1);
            near = gp_Pnt((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2);
        }
        TopoDS_Face cutter = bigPlanarFace(gp_Pln(o, gp_Dir(nx, ny, nz)), near, half);
        // Every core, and the input left alone (HANDOFF 6.4.9; cf. k_boolean).
        BRepAlgoAPI_Common common;
        NCollection_List<TopoDS_Shape> sectionArguments, sectionTools;
        sectionArguments.Append(shape->shape);
        sectionTools.Append(cutter);
        common.SetArguments(sectionArguments);
        common.SetTools(sectionTools);
        common.SetRunParallel(true);
        common.SetNonDestructive(true);
        common.Build();
        if (!common.IsDone()) {
            setError(result, "sectioning the body did not complete");
            return result;
        }
        TopoDS_Shape cut = common.Shape();
        bool any = false;
        for (TopExp_Explorer fs(cut, TopAbs_FACE); fs.More(); fs.Next()) { any = true; break; }
        if (any) *outFaces = new KShape{cut};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_export_step(const KShape* shape, const char* path) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';

    if (shape == nullptr) {
        setError(result, "k_export_step: shape is null");
        return result;
    }

    try {
        STEPControl_Writer writer;
        IFSelect_ReturnStatus status = writer.Transfer(shape->shape, STEPControl_AsIs);
        if (status != IFSelect_RetDone) {
            setError(result, "STEPControl_Writer::Transfer failed");
            return result;
        }
        status = writer.Write(path);
        if (status != IFSelect_RetDone) {
            setError(result, "STEPControl_Writer::Write failed");
            return result;
        }
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_export_step_parts(const KShape* const* shapes, const char* const* names, uint32_t count,
                            double red, double green, double blue, const char* path) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    if (count == 0) {
        setError(result, "k_export_step_parts: nothing to export");
        return result;
    }
    try {
        // HANDOFF 6.4.8: through an XCAF document, so each body is a named
        // part with a colour -- STEPControl_Writer wrote one anonymous shape
        // in AP214 (whatever the header said), and a slicer or another CAD
        // app showed "Unnamed".
        occ::handle<XCAFApp_Application> app = XCAFApp_Application::GetApplication();
        occ::handle<TDocStd_Document> doc;
        app->NewDocument("MDTV-XCAF", doc);
        occ::handle<XCAFDoc_ShapeTool> shapeTool = XCAFDoc_DocumentTool::ShapeTool(doc->Main());
        occ::handle<XCAFDoc_ColorTool> colorTool = XCAFDoc_DocumentTool::ColorTool(doc->Main());
        const Quantity_Color colour(red, green, blue, Quantity_TOC_sRGB);
        for (uint32_t i = 0; i < count; ++i) {
            if (shapes[i] == nullptr) continue;
            TDF_Label label = shapeTool->AddShape(shapes[i]->shape, false);
            if (names != nullptr && names[i] != nullptr) {
                TDataStd_Name::Set(label, TCollection_ExtendedString(names[i], true));
            }
            colorTool->SetColor(label, colour, XCAFDoc_ColorGen);
        }
        // OCCT 8 takes these from parameters, not the global settings (which
        // the writer's own set-up resets to AP214IS).
        STEPCAFControl_Writer writer;
        writer.SetNameMode(true);
        writer.SetColorMode(true);
        DESTEP_Parameters parameters;
        parameters.InitFromStatic();
        parameters.WriteSchema = DESTEP_Parameters::WriteMode_StepSchema_AP242DIS;
        parameters.WriteUnit = UnitsMethods_LengthUnit_Millimeter;
        if (!writer.Transfer(doc, parameters, STEPControl_AsIs)) {
            setError(result, "STEP export: the parts couldn't be written");
            app->Close(doc);
            return result;
        }
        IFSelect_ReturnStatus status = writer.Write(path);
        app->Close(doc);
        if (status != IFSelect_RetDone) {
            setError(result, "STEP export: the file couldn't be written");
            return result;
        }
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

KResult k_export_stl(const KShape* shape, double deflection, const char* path) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';

    if (shape == nullptr) {
        setError(result, "k_export_stl: shape is null");
        return result;
    }

    try {
        // A copy: meshing writes into the shape, and the one passed in is
        // shared with the evaluator's cache and the main thread.
        TopoDS_Shape copy = BRepBuilderAPI_Copy(shape->shape, true, false).Shape();
        BRepMesh_IncrementalMesh mesher(copy, deflection, false, kAngularDeflection, true);
        if (!mesher.IsDone()) {
            setError(result, "STL export: tessellation did not complete");
            return result;
        }
        StlAPI_Writer writer;
        writer.ASCIIMode() = false; // binary: about a fifth the size (it was writing text)
        if (!writer.Write(copy, path)) {
            setError(result, "StlAPI_Writer::Write failed");
            return result;
        }
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    } catch (...) {
        // Not only OCCT's own: std::bad_alloc and the like must not
        // unwind into Swift (HANDOFF 6.4.5).
        setError(result, "unexpected exception in the geometry kernel");
    }
    return result;
}

void k_release_shape(KShape* shape) {
    delete shape;
}
