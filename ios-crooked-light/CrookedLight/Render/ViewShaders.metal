// The live view's own passes (Android 1016 GlslPort.CAMERA / CAMERA_GHOST / BLIT). Hand-written: these move
// pictures, they don't style them.
#include <metal_stdlib>
using namespace metal;

constexpr sampler smpCam(coord::normalized, address::clamp_to_edge, filter::linear);

struct VOut2 { float4 pos [[position]]; };

// The camera frame (already upright 3:4 from the capture connection) into the viewfinder frame's own size.
// X0 = output uv -> camera uv: scale.xy offset.zw · X1 = outSize.xy mirror -
// X2 = first exposure: output uv -> its uv (scale.xy offset.zw) · X3 = ghostOn blend strength -
fragment float4 camera_frag(VOut2 in [[stage_in]], texture2d<float> cam [[texture(0)]], texture2d<float> ghost [[texture(1)]],
                            constant float4* X [[buffer(0)]]) {
    float2 uv = in.pos.xy / X[1].xy;
    if (X[1].z > 0.5) uv.x = 1.0 - uv.x;
    float3 d = cam.sample(smpCam, uv * X[0].xy + X[0].zw).rgb;
    if (X[3].x > 0.5) {
        float3 s = ghost.sample(smpCam, uv * X[2].xy + X[2].zw).rgb;
        int blend = int(X[3].y);
        float3 f = blend == 1 ? s + d - s * d : (blend == 2 ? max(s, d) : (blend == 3 ? s * d : s));
        d = mix(d, f, X[3].z);
    }
    return float4(d, 1.0);
}

// A finished picture onto the screen, filling the drawable.
fragment float4 blit_frag(VOut2 in [[stage_in]], texture2d<float> src [[texture(0)]], constant float4* X [[buffer(0)]]) {
    float2 uv = in.pos.xy / X[0].xy;
    return float4(src.sample(smpCam, uv).rgb, 1.0);
}
