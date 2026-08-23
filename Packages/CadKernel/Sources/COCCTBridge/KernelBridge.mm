// KernelBridge.mm -- Objective-C++ implementation of KernelBridge.h.
//
// Per cad-app-design.md SS4.3, this is the only place in the codebase that
// touches OCCT's C++ types directly. Swift never sees them. Per SS4.4, every
// operation follows: run it, check IsDone(), run BRepCheck_Analyzer, and
// report failure through KResult rather than propagating a C++ exception
// across the bridge (we still catch Standard_Failure defensively, since OCCT
// does throw in some argument-validation paths despite the IsDone() idiom
// being the primary failure signal).

#import "include/KernelBridge.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include <BRepCheck_Analyzer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRep_Tool.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <Poly_Triangulation.hxx>
#include <STEPControl_StepModelType.hxx>
#include <STEPControl_Writer.hxx>
#include <Standard_Failure.hxx>
#include <StlAPI_Writer.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>

struct KShape {
    TopoDS_Shape shape;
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
    }
}

KResult k_fillet_all_edges(const KShape* shape, double radius, KShape** outShape) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    *outShape = nullptr;

    if (shape == nullptr) {
        setError(result, "k_fillet_all_edges: shape is null");
        return result;
    }

    try {
        BRepFilletAPI_MakeFillet mkFillet(shape->shape);
        for (TopExp_Explorer exp(shape->shape, TopAbs_EDGE); exp.More(); exp.Next()) {
            mkFillet.Add(radius, TopoDS::Edge(exp.Current()));
        }
        mkFillet.Build();

        if (!mkFillet.IsDone()) {
            setError(result, "fillet did not complete (IsDone() == false) -- radius may be too "
                              "large for this shape's edges");
            return result;
        }

        TopoDS_Shape filleted = mkFillet.Shape();
        BRepCheck_Analyzer analyzer(filleted);
        if (!analyzer.IsValid()) {
            setError(result, "fillet result failed BRepCheck_Analyzer validation");
            return result;
        }

        *outShape = new KShape{filleted};
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    }
    return result;
}

KResult k_tessellate(const KShape* shape, double deflection, KMeshOut* out) {
    KResult result{};
    result.ok = false;
    result.errorMessage[0] = '\0';
    out->vertices = nullptr;
    out->vertexCount = 0;
    out->indices = nullptr;
    out->indexCount = 0;

    if (shape == nullptr) {
        setError(result, "k_tessellate: shape is null");
        return result;
    }

    try {
        TopoDS_Shape s = shape->shape;
        BRepMesh_IncrementalMesh mesher(s, deflection);
        if (!mesher.IsDone()) {
            setError(result, "tessellation did not complete (IsDone() == false)");
            return result;
        }

        std::vector<float> verts;
        std::vector<uint32_t> idx;

        for (TopExp_Explorer exp(s, TopAbs_FACE); exp.More(); exp.Next()) {
            const TopoDS_Face& face = TopoDS::Face(exp.Current());
            TopLoc_Location loc;
            Handle(Poly_Triangulation) tri = BRep_Tool::Triangulation(face, loc);
            if (tri.IsNull()) {
                continue;
            }

            const gp_Trsf& trsf = loc.Transformation();
            uint32_t baseIndex = static_cast<uint32_t>(verts.size() / 3);

            for (int i = 1; i <= tri->NbNodes(); ++i) {
                gp_Pnt p = tri->Node(i).Transformed(trsf);
                verts.push_back(static_cast<float>(p.X()));
                verts.push_back(static_cast<float>(p.Y()));
                verts.push_back(static_cast<float>(p.Z()));
            }

            bool reversed = (face.Orientation() == TopAbs_REVERSED);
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
        }
        if (out->indexCount > 0) {
            out->indices = static_cast<uint32_t*>(std::malloc(idx.size() * sizeof(uint32_t)));
            std::memcpy(out->indices, idx.data(), idx.size() * sizeof(uint32_t));
        }

        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    }
    return result;
}

void k_free_mesh(KMeshOut* out) {
    if (out == nullptr) {
        return;
    }
    std::free(out->vertices);
    std::free(out->indices);
    out->vertices = nullptr;
    out->indices = nullptr;
    out->vertexCount = 0;
    out->indexCount = 0;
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
        BRepMesh_IncrementalMesh mesher(shape->shape, deflection);
        if (!mesher.IsDone()) {
            setError(result, "STL export: tessellation did not complete");
            return result;
        }
        StlAPI_Writer writer;
        if (!writer.Write(shape->shape, path)) {
            setError(result, "StlAPI_Writer::Write failed");
            return result;
        }
        result.ok = true;
    } catch (const Standard_Failure& e) {
        setErrorFromException(result, e);
    }
    return result;
}

void k_release_shape(KShape* shape) {
    delete shape;
}
