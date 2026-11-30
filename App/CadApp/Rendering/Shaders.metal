#include <metal_stdlib>
using namespace metal;

// Must match Renderer.swift's `Uniforms` field-for-field (size/order/type) --
// see that file's comment for why a hand-matched layout is safe here.
struct Uniforms {
    float4x4 modelViewProjection;
    float4 eye;          // xyz used, w padding
    float2 viewportSize; // drawable size, pixels
    float lineWidthPx;
    uint highlightId;    // 0 = none; otherwise a face/edge id per the
                          // encoding documented on Renderer.pickIdFlag
    uint lineKind;        // 0 = B-Rep edge, 1 = sketch stroke, 2 = active
                          // sketch plane's grid/axis, 3 = dimension
                          // annotation, 4 = point-drag snap highlight
                          // (ROADMAP.md Phase 4's bool widened in Phase 5b,
                          // 5c added dimensions, 5e added the snap
                          // highlight)
    float4 clipPlane;     // ROADMAP.md Phase U11 section view: xyz normal,
                          // w offset -- fragments with dot(n, p) > w are cut
                          // away; a zero normal means no section.
};

static bool sectionCuts(constant Uniforms& u, float3 p) {
    return any(u.clipPlane.xyz != 0.0) && dot(u.clipPlane.xyz, p) > u.clipPlane.w;
}

constant float3 kSectionColor = float3(0.85, 0.45, 0.35);

// Edge ids are flagged with the top bit so the same [[color(1)]] id-buffer
// texel can hold either a face id or an edge id (cad-app-design.md SS6.2:
// "picking is a single texel read") -- must match Renderer.edgeIdFlag.
constant uint kEdgeIdFlag = 0x80000000u;

// ROADMAP.md Phase U1: what's selected, packed by Renderer.selectionWords --
// [0] face-range count, [1] edge-range count, then kMaxSelectionRanges
// (lo, hi) face-id pairs, then as many edge-index pairs. Half-open ranges,
// unencoded ids (a whole body is its face range, one face a range of one).
constant uint kMaxSelectionRanges = 32;

static bool inRanges(constant uint* sel, uint count, uint offset, uint id) {
    for (uint i = 0; i < count && i < kMaxSelectionRanges; ++i) {
        uint lo = sel[offset + 2 * i];
        uint hi = sel[offset + 2 * i + 1];
        if (id >= lo && id < hi) return true;
    }
    return false;
}

static bool faceSelected(constant uint* sel, uint faceId) {
    return inRanges(sel, sel[0], 2, faceId);
}

static bool edgeSelected(constant uint* sel, uint edgeIndex) {
    return inRanges(sel, sel[1], 2 + 2 * kMaxSelectionRanges, edgeIndex);
}

constant float3 kSelectionColor = float3(0.25, 0.6, 1.0);

// ---- Faces -----------------------------------------------------------

struct FaceVertexIn {
    float3 position [[attribute(0)]];
    uint faceId [[attribute(1)]];
    float3 normal [[attribute(2)]];
};

struct FaceVertexOut {
    float4 clipPosition [[position]];
    float3 worldPosition;
    float3 normal;
    uint faceId [[flat]];
};

struct FaceFragmentOut {
    float4 color [[color(0)]];
    uint id [[color(1)]];
};

vertex FaceVertexOut vertex_main(FaceVertexIn in [[stage_in]],
                                  constant Uniforms& uniforms [[buffer(1)]]) {
    FaceVertexOut out;
    out.worldPosition = in.position;
    out.clipPosition = uniforms.modelViewProjection * float4(in.position, 1.0);
    out.normal = in.normal;
    out.faceId = in.faceId;
    return out;
}

// Matte, low-specular shading per cad-app-design.md SS6.2 ("reflective CAD
// models are unreadable"). No normal buffer -- flat per-triangle shading
// derived from screen-space derivatives of world position (works because
// OCCT triangulation gives every triangle a well-defined flat normal even
// on a curved face).
//
// The same per-triangle normal also drives a view-dependent rim darkening:
// a fragment whose normal is nearly perpendicular to the view direction is
// on the model's outline as seen right now. This is SS6.2's "silhouette
// edges for readability on curved surfaces" -- deliberately done as a
// fragment-shader rim effect rather than a separate silhouette-geometry
// pass (which would need a whole new kernel-bridge surface: shared
// mesh-edge adjacency + per-triangle normals, recomputed every frame the
// camera moves). A cylinder's rounded side has no BREP edge on its visible
// silhouette contour, and grazing-angle darkening lands exactly there --
// same readability win, far less machinery. Worth revisiting only if manual
// testing shows the rim reads as "shading," not "outline."
fragment FaceFragmentOut fragment_main(FaceVertexOut in [[stage_in]],
                                        constant Uniforms& uniforms [[buffer(1)]],
                                        constant uint* selection [[buffer(2)]]) {
    // ROADMAP.md U12: the section's real cut faces (lineKind 10), lying on
    // the cut plane -- never clipped by it, never pickable, lit gently so the
    // cut reads as a surface rather than a flat sticker.
    if (uniforms.lineKind == 10) {
        float3 cdx = dfdx(in.worldPosition);
        float3 cdy = dfdy(in.worldPosition);
        float3 cn = normalize(cross(cdx, cdy));
        float facing = abs(dot(cn, normalize(uniforms.eye.xyz - in.worldPosition)));
        FaceFragmentOut cut;
        cut.color = float4(kSectionColor * (0.7 + 0.3 * facing), 1.0);
        cut.id = 0;
        return cut;
    }
    if (sectionCuts(uniforms, in.worldPosition)) discard_fragment();
    // ROADMAP.md U13: the surface's own normal, interpolated -- a curved face
    // shades smoothly instead of showing every facet. Flat per-triangle
    // shading from screen-space derivatives only where there's no normal.
    float3 dx = dfdx(in.worldPosition);
    float3 dy = dfdy(in.worldPosition);
    float3 flatNormal = normalize(cross(dx, dy));
    float3 normal = length(in.normal) > 0.5 ? normalize(in.normal) : flatNormal;
    // Interpolated normals can tip past the camera at a silhouette; keep
    // them on the side being seen so the rim reads as an outline.
    if (dot(normal, flatNormal) < 0) normal = -normal;

    float3 lightDir = normalize(float3(0.4, 0.8, 0.6));
    float diffuse = max(dot(normal, lightDir), 0.0);
    float ambient = 0.35;

    float3 baseColor = float3(0.72, 0.74, 0.78);

    uint encodedId = in.faceId + 1;
    if (faceSelected(selection, in.faceId)) {
        baseColor = mix(baseColor, kSelectionColor, 0.55);
    }
    if (uniforms.highlightId == encodedId) {
        baseColor = mix(baseColor, float3(1.0, 0.65, 0.15), 0.45);
    }

    float3 viewDir = normalize(uniforms.eye.xyz - in.worldPosition);
    float grazing = 1.0 - abs(dot(normal, viewDir));
    float rim = smoothstep(0.75, 0.98, grazing);

    float3 shaded = baseColor * (ambient + diffuse * 0.65);
    float3 withRim = mix(shaded, float3(0.05, 0.05, 0.06), rim * 0.6);

    FaceFragmentOut out;
    out.color = float4(withRim, 1.0);
    out.id = encodedId;
    return out;
}

// ---- Edges -------------------------------------------------------------
//
// Metal has no line width (cad-app-design.md SS6.2), so each polyline
// segment is expanded into a screen-space quad here: every vertex carries
// its own endpoint plus the segment's *other* endpoint and a +-1 side, and
// the perpendicular offset is computed in an aspect-corrected pseudo-pixel
// space (NDC scaled by half the viewport size) rather than true framebuffer
// pixels -- that avoids needing to know Metal's NDC y-orientation at all,
// since the same scale-and-unscale is applied symmetrically to both
// endpoints and inverted afterward.

struct EdgeVertexIn {
    float3 ownPosition [[attribute(0)]];
    float3 otherPosition [[attribute(1)]];
    float side [[attribute(2)]];
    uint edgeId [[attribute(3)]];
};

struct EdgeVertexOut {
    float4 clipPosition [[position]];
    float3 worldPosition;
    uint edgeId [[flat]];
};

struct EdgeFragmentOut {
    float4 color [[color(0)]];
    uint id [[color(1)]];
};

vertex EdgeVertexOut vertex_edge(EdgeVertexIn in [[stage_in]],
                                  constant Uniforms& uniforms [[buffer(1)]]) {
    float4 clipOwn = uniforms.modelViewProjection * float4(in.ownPosition, 1.0);
    float4 clipOther = uniforms.modelViewProjection * float4(in.otherPosition, 1.0);

    float2 ndcOwn = clipOwn.xy / max(clipOwn.w, 1e-5);
    float2 ndcOther = clipOther.xy / max(clipOther.w, 1e-5);

    float2 halfViewport = uniforms.viewportSize * 0.5;
    float2 screenOwn = ndcOwn * halfViewport;
    float2 screenOther = ndcOther * halfViewport;

    float2 dir = screenOther - screenOwn;
    float dirLen = length(dir);
    float2 dirN = dirLen > 1e-5 ? dir / dirLen : float2(1.0, 0.0);
    float2 normal = float2(-dirN.y, dirN.x);

    float2 screenPos = screenOwn + normal * (uniforms.lineWidthPx * 0.5) * in.side;
    float2 ndcPos = screenPos / halfViewport;

    EdgeVertexOut out;
    // Nudge toward the camera in clip space so a wide-line edge quad wins
    // the depth test against the adjacent face triangles it's coincident
    // with -- otherwise it z-fights with the surface it's drawn on top of.
    out.clipPosition = float4(ndcPos * clipOwn.w, clipOwn.z - 0.0002 * clipOwn.w, clipOwn.w);
    out.worldPosition = in.ownPosition;
    out.edgeId = in.edgeId;
    return out;
}

fragment EdgeFragmentOut fragment_edge(EdgeVertexOut in [[stage_in]],
                                        constant Uniforms& uniforms [[buffer(1)]],
                                        constant uint* selection [[buffer(2)]]) {
    // Sketch strokes (ROADMAP.md Phase 4): a distinct blue tint, and never
    // written to the ID-buffer picking space (id 0 = background) -- sketch
    // entities aren't pickable through the B-Rep face/edge picking path in
    // v1.
    if (uniforms.lineKind == 1) {
        EdgeFragmentOut out;
        out.color = float4(0.25, 0.55, 1.0, 1.0);
        out.id = 0;
        return out;
    }

    // Active sketch plane's grid/axes (ROADMAP.md Phase 5b): `in.edgeId` is
    // repurposed here (these lines aren't pickable, and aren't per-entity)
    // as a kind tag -- 1 = X axis (red), 2 = Y axis (green), else a plain
    // grid line (dim neutral).
    // The world Z axis beside the ground grid (kind 6, U13); 1/2/3 = X/Y/Z.
    if (uniforms.lineKind == 6) {
        EdgeFragmentOut out;
        float3 color = in.edgeId == 1 ? float3(0.75, 0.25, 0.25)
                     : in.edgeId == 2 ? float3(0.25, 0.65, 0.35)
                     : in.edgeId == 3 ? float3(0.30, 0.45, 0.90)
                                      : float3(0.24, 0.25, 0.28);
        out.color = float4(color, 1.0);
        out.id = 0;
        return out;
    }

    // Real dimension annotations (ROADMAP.md Phase 5c): extension lines,
    // offset dimension line, arrowheads -- a warm amber, distinct from the
    // sketch-stroke blue and the grid/axis colors above.
    if (uniforms.lineKind == 3) {
        EdgeFragmentOut out;
        out.color = float4(0.95, 0.8, 0.3, 1.0);
        out.id = 0;
        return out;
    }

    // 3D measurements (ROADMAP.md Phase 6j): `in.edgeId` is a colour tag --
    // 0 = fixed (same body) teal, 1 = editable (between bodies) orange,
    // 2 = a pick waiting for its partner, white.
    if (uniforms.lineKind == 7) {
        EdgeFragmentOut out;
        float3 color = in.edgeId == 0 ? float3(0.2, 0.8, 0.75)
                     : in.edgeId == 1 ? float3(1.0, 0.55, 0.15)
                                      : float3(1.0, 1.0, 1.0);
        out.color = float4(color, 1.0);
        out.id = 0;
        return out;
    }

    // Construction planes (ROADMAP.md Phase U2): a muted violet outline,
    // the selection blue when selected (`in.edgeId` 1).
    if (uniforms.lineKind == 8) {
        EdgeFragmentOut out;
        out.color = float4(in.edgeId == 1 ? kSelectionColor : float3(0.6, 0.5, 0.85), 1.0);
        out.id = 0;
        return out;
    }

    // The Move gizmo and snap guides (ROADMAP.md Phase U8), drawn over the
    // model: `in.edgeId` 1/2/3 = the X/Y/Z rotation ring (the axis colours),
    // 4 = a dotted snap guide (bright magenta), 5 = the pivot (white).
    if (uniforms.lineKind == 9) {
        EdgeFragmentOut out;
        float3 color = in.edgeId == 1 ? float3(0.95, 0.3, 0.3)
                     : in.edgeId == 2 ? float3(0.3, 0.85, 0.4)
                     : in.edgeId == 3 ? float3(0.35, 0.55, 1.0)
                     : in.edgeId == 4 ? float3(1.0, 0.35, 0.9)
                     : in.edgeId == 6 ? kSectionColor
                                      : float3(1.0, 1.0, 1.0);
        out.color = float4(color, 1.0);
        out.id = 0;
        return out;
    }

    // The outline of the section's cut faces (ROADMAP.md U12, UI design doc
    // SS8: "wireframe silhouettes on the cut faces"): a dark rust line round
    // every cut, on the plane, so never clipped by it.
    if (uniforms.lineKind == 11) {
        EdgeFragmentOut out;
        out.color = float4(kSectionColor * 0.35, 1.0);
        out.id = 0;
        return out;
    }

    // Snap-candidate highlight while dragging an existing sketch point
    // (ROADMAP.md Phase 5e) -- bright cyan, distinct from every other kind.
    if (uniforms.lineKind == 4) {
        EdgeFragmentOut out;
        out.color = float4(0.3, 0.95, 0.95, 1.0);
        out.id = 0;
        return out;
    }

    // The sketch region currently selected for extrude/revolve (ROADMAP.md
    // Phase 6a) -- a saturated green that reads as "this face is armed",
    // clearly apart from the sketch-stroke blue it's drawn on top of and
    // from the snap-highlight cyan.
    // What a Pencil tap would pick in the open sketch, as it hovers -- the
    // model's hover orange.
    if (uniforms.lineKind == 12) {
        EdgeFragmentOut out;
        out.color = float4(1.0, 0.65, 0.15, 1.0);
        out.id = 0;
        return out;
    }

    if (uniforms.lineKind == 5) {
        EdgeFragmentOut out;
        out.color = float4(0.35, 0.95, 0.45, 1.0);
        out.id = 0;
        return out;
    }

    if (sectionCuts(uniforms, in.worldPosition)) discard_fragment();
    uint encodedId = kEdgeIdFlag | (in.edgeId + 1);
    bool highlighted = (uniforms.highlightId == encodedId);
    float3 color = highlighted ? float3(1.0, 0.65, 0.15)
                 : edgeSelected(selection, in.edgeId) ? kSelectionColor
                                                      : float3(0.05, 0.05, 0.06);

    EdgeFragmentOut out;
    out.color = float4(color, 1.0);
    out.id = encodedId;
    return out;
}

// MARK: - Grid (ROADMAP.md U13)
//
// One procedural grid per plane: a quad around where the camera looks, with
// the lines worked out per pixel -- so the spacing can follow the zoom, minor
// lines fade before they crowd, and the whole grid fades with distance and at
// grazing angles. Must match Renderer.GridParams field for field.

struct GridParams {
    float4 origin;
    float4 u;
    float4 v;
    float4 uColor;   // the line along u (v = 0); alpha 0: none
    float4 vColor;   // the line along v (u = 0)
    float4 steps;    // minor, major, quad half-size, fade radius (mm)
    float4 misc;     // strength, head-on only, quad centre (u, v)
};

struct GridVertexOut {
    float4 position [[position]];
    float2 local;
    float3 world;
};

vertex GridVertexOut vertex_grid(uint vid [[vertex_id]],
                                 constant Uniforms& uniforms [[buffer(1)]],
                                 constant GridParams& g [[buffer(3)]]) {
    const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(1, 1),
                                float2(-1, -1), float2(1, 1), float2(-1, 1) };
    float2 local = g.misc.zw + corners[vid] * g.steps.z;
    float3 world = g.origin.xyz + g.u.xyz * local.x + g.v.xyz * local.y;
    GridVertexOut out;
    out.position = uniforms.modelViewProjection * float4(world, 1.0);
    out.local = local;
    out.world = world;
    return out;
}

// How much of a line of `widthPx` pixels covers this pixel, for lines every
// `step` along each axis.
static float gridLines(float2 p, float step, float widthPx) {
    float2 cell = p / step;
    float2 d = abs(fract(cell - 0.5) - 0.5) / (fwidth(cell) * widthPx);
    return 1.0 - min(min(d.x, d.y), 1.0);
}

static float axisLine(float c, float widthPx) {
    return 1.0 - min(abs(c) / (fwidth(c) * widthPx), 1.0);
}

fragment EdgeFragmentOut fragment_grid(GridVertexOut in [[stage_in]],
                                       constant Uniforms& uniforms [[buffer(1)]],
                                       constant GridParams& g [[buffer(3)]]) {
    float2 p = in.local;
    // Minor lines go before they're a few pixels apart (they'd be a haze).
    float2 perPixel = fwidth(p / g.steps.x);
    float density = max(perPixel.x, perPixel.y);
    float minor = gridLines(p, g.steps.x, 1.0) * (1.0 - smoothstep(0.12, 0.3, density));
    float major = gridLines(p, g.steps.y, 1.5);

    float3 color = float3(0.55, 0.57, 0.62);
    float alpha = max(minor * 0.16, major * 0.34);
    if (g.uColor.a > 0) {
        float a = axisLine(p.y, 1.8);
        color = mix(color, g.uColor.rgb, a);
        alpha = max(alpha, a * 0.85);
    }
    if (g.vColor.a > 0) {
        float a = axisLine(p.x, 1.8);
        color = mix(color, g.vColor.rgb, a);
        alpha = max(alpha, a * 0.85);
    }

    // Fade out towards the quad's edge, and at grazing angles; the upright
    // world planes (head-on only) show only when looked at square on.
    alpha *= 1.0 - smoothstep(g.steps.w * 0.5, g.steps.w, length(p - g.misc.zw));
    float3 normal = normalize(cross(g.u.xyz, g.v.xyz));
    float facing = abs(dot(normal, normalize(uniforms.eye.xyz - in.world)));
    alpha *= g.misc.y > 0.5 ? smoothstep(0.985, 0.998, facing) : smoothstep(0.04, 0.3, facing);
    alpha *= g.misc.x;
    if (alpha < 0.004) discard_fragment();

    EdgeFragmentOut out;
    out.color = float4(color, alpha);
    out.id = 0;
    return out;
}
