// SPDX-License-Identifier: GPL-3.0-or-later
// Darwinarium Metal Framebuffer Presenter Shader
// Note: This shader presents the guest's CPU-rendered Core Animation framebuffer
// (HostLink 'IDFB') onto the iOS CAMetalLayer with minimal copies, hardware cursor
// compositing ('IDCB'/'IDCP'), and optional Night Shift / True Tone 3x3 color matrix ('IDCX').
// It is NOT guest GPU acceleration (see ARCHITECTURE.md §4).

#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
};

struct DisplayUniforms {
    float3x3 colorMatrix;
    uint useColorMatrix;
    uint cursorVisible;
    float4 cursorRectNormalized; // x, y, w, h in [0..1]
};

vertex VertexOut darwinarium_fullscreen_vertex(uint vertexID [[vertex_id]]) {
    constexpr float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    constexpr float2 texCoords[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.texCoord = texCoords[vertexID];
    return out;
}

fragment float4 darwinarium_present_fragment(
    VertexOut in [[stage_in]],
    texture2d<float> guestFramebuffer [[texture(0)]],
    texture2d<float> hardwareCursor [[texture(1)]],
    constant DisplayUniforms &uniforms [[buffer(0)]]
) {
    constexpr sampler linearSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float4 color = guestFramebuffer.sample(linearSampler, in.texCoord);

    if (uniforms.cursorVisible != 0) {
        float2 cOrigin = uniforms.cursorRectNormalized.xy;
        float2 cSize = uniforms.cursorRectNormalized.zw;
        if (cSize.x > 0.0 && cSize.y > 0.0) {
            float2 rel = (in.texCoord - cOrigin) / cSize;
            if (rel.x >= 0.0 && rel.x <= 1.0 && rel.y >= 0.0 && rel.y <= 1.0) {
                float4 cur = hardwareCursor.sample(linearSampler, rel);
                color.rgb = mix(color.rgb, cur.rgb, cur.a);
            }
        }
    }

    if (uniforms.useColorMatrix != 0) {
        color.rgb = clamp(uniforms.colorMatrix * color.rgb, 0.0, 1.0);
    }

    return float4(color.rgb, 1.0);
}
