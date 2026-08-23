#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 modelViewProjection;
};

struct VertexIn {
    float3 position [[attribute(0)]];
};

struct VertexOut {
    float4 clipPosition [[position]];
    float3 worldPosition;
};

vertex VertexOut vertex_main(VertexIn in [[stage_in]],
                              constant Uniforms& uniforms [[buffer(1)]]) {
    VertexOut out;
    out.worldPosition = in.position;
    out.clipPosition = uniforms.modelViewProjection * float4(in.position, 1.0);
    return out;
}

// Matte, low-specular shading per cad-app-design.md SS6.2 ("reflective CAD
// models are unreadable"). No normal buffer yet (Phase 1 scope) -- flat
// per-triangle shading is derived from screen-space derivatives of world
// position, a standard trick that avoids needing per-vertex normals at all.
fragment float4 fragment_main(VertexOut in [[stage_in]]) {
    float3 dx = dfdx(in.worldPosition);
    float3 dy = dfdy(in.worldPosition);
    float3 normal = normalize(cross(dx, dy));

    float3 lightDir = normalize(float3(0.4, 0.8, 0.6));
    float diffuse = max(dot(normal, lightDir), 0.0);
    float ambient = 0.35;

    float3 baseColor = float3(0.72, 0.74, 0.78);
    float3 color = baseColor * (ambient + diffuse * 0.65);
    return float4(color, 1.0);
}
