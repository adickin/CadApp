// KernelBridge.h -- plain C, importable by Swift with zero friction.
//
// Per cad-app-design.md SS4.3: a hand-written C API is the boundary between
// Swift and OCCT. Opaque pointers only, ownership explicitly transferred,
// no C++ types here. The implementation (KernelBridge.mm) is Objective-C++
// and does the real work against OCCT's C++ API.
//
// Phase 1 (tracer bullet) scope only: box -> fillet-all-edges -> tessellate
// -> export STEP/STL. JunctionRef-based edge selection (cad-app-design.md
// SS3.4), the full Operation enum, and the memoized evaluator are Phase 2.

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

/// Flat triangle mesh + edge polylines for the Metal renderer. Phase 1 keeps
/// this minimal (no separately-pulled edge polylines yet -- that refinement
/// is SS6.1's "biggest visual-quality lever" and lands in the renderer-polish
/// phase). Populated by k_tessellate, released by k_free_mesh.
typedef struct {
    float* vertices;       // xyz, tightly packed: 3 floats per vertex
    uint32_t vertexCount;
    uint32_t* indices;     // 3 indices per triangle
    uint32_t indexCount;
} KMeshOut;

/// Creates a box with one corner at the origin. Never fails.
KShape* k_make_box(double dx, double dy, double dz);

/// Fillets every edge of `shape` at `radius`. Phase 1 shortcut: this is the
/// `EdgeFilter.all` case only (cad-app-design.md SS3.4) -- full JunctionRef
/// resolution (between/selection/nearPoint) is Phase 2 work, once there is a
/// document graph to resolve references against.
///
/// On success, `*outShape` is a newly allocated KShape the caller owns and
/// must release; `shape` is left untouched (never mutated in place, matching
/// the "clean rebuild for free" approach in SS8.2). On failure, `*outShape`
/// is left NULL and the caller keeps using its last-known-good shape.
KResult k_fillet_all_edges(const KShape* shape, double radius, KShape** outShape);

/// Tessellates `shape` at the given linear deflection (mm) into `out`.
/// `out` must be released with k_free_mesh when no longer needed.
KResult k_tessellate(const KShape* shape, double deflection, KMeshOut* out);

/// Frees the buffers inside a KMeshOut previously filled by k_tessellate.
/// Does not free `out` itself -- it's caller-owned (typically stack or
/// Swift-struct storage).
void k_free_mesh(KMeshOut* out);

/// Writes `shape` to `path` as STEP AP242. cad-app-design.md SS9: this is a
/// dumb solid (exact geometry, no feature history) -- expected and correct.
KResult k_export_step(const KShape* shape, const char* path);

/// Writes `shape` to `path` as binary STL, tessellated at `deflection` (mm).
KResult k_export_stl(const KShape* shape, double deflection, const char* path);

/// Releases a KShape returned by k_make_box or k_fillet_all_edges. Safe to
/// call with NULL.
void k_release_shape(KShape* shape);

#ifdef __cplusplus
}
#endif

#endif // CADAPP_KERNEL_BRIDGE_H
