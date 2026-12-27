#include <metal_stdlib>
using namespace metal;

// Keep in sync with app/lib/ambient-gl.ts. The iPhone player has no live spectrum feed.
struct AmbientVertex {
    float4 position [[position]];
    float2 uv;
};

vertex AmbientVertex ambientVertex(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv };
}

static float ambientHash(float2 p) {
    return fract(sin(dot(p, float2(127.1f, 311.7f))) * 43758.5453f);
}

static float ambientNoise(float2 p) {
    float2 i = floor(p), f = fract(p), u = f * f * (3.0f - 2.0f * f);
    return mix(mix(ambientHash(i), ambientHash(i + float2(1, 0)), u.x),
               mix(ambientHash(i + float2(0, 1)), ambientHash(i + 1.0f), u.x), u.y);
}

static float fbm(float2 p) {
    return ambientNoise(p) * 0.65f + ambientNoise(p * 2.03f + 17.1f) * 0.35f;
}

static float2 spin(float2 p, float angle) {
    float s = sin(angle), c = cos(angle);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

static float3 tapArt(texture2d<float> art, float2 at, float lod) {
    constexpr sampler s(coord::normalized, address::mirrored_repeat, filter::linear, mip_filter::linear);
    float resolution = float(art.get_width()) / exp2(lod);
    float2 x = at * resolution + 0.5f, i = floor(x), f = x - i;
    f = f * f * (3.0f - 2.0f * f);
    return art.sample(s, (i + f - 0.5f) / resolution, level(lod)).rgb;
}

static float3 sampleArt(texture2d<float> art, float2 a, float2 b) {
    return (tapArt(art, a, 2.0f) + tapArt(art, b, 3.0f)) * 0.5f;
}

fragment float4 ambientFragment(
    AmbientVertex in [[stage_in]],
    texture2d<float> previous [[texture(0)]],
    texture2d<float> current [[texture(1)]],
    constant float4 &look [[buffer(0)]],
    constant float4 &grading [[buffer(1)]]
) {
    float aspect = look.x, t = look.y;
    float2 p = (in.uv * 2.0f - 1.0f) * float2(aspect, 1) / max(1.0f, aspect * 0.8f);
    float2 q = p + 0.62f * (float2(fbm(p * 1.3f + t * 0.11f),
                                    fbm(p * 1.3f + float2(5.2f, 1.3f) - t * 0.09f)) - 0.5f);
    q += 0.372f * (float2(fbm(q * 2.1f - t * 0.07f + 3.7f),
                           fbm(q * 2.1f + t * 0.08f + 9.1f)) - 0.5f);
    float2 a = spin(q, t * 0.07f) / 3.2f + 0.5f;
    float2 b = spin(q, -t * 0.05f + 1.7f) / 4.4f + 0.5f;
    float3 c = mix(sampleArt(previous, a, b), sampleArt(current, a, b), look.z);
    float luma = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
    c = saturate(mix(grading.x, grading.y, luma) + (c - luma) * grading.z) * 0.96f;
    c *= 1.0f - saturate(look.w + grading.w * smoothstep(0.15f, 0.85f, in.uv.x));
    c += (ambientHash(in.position.xy) + ambientHash(in.position.xy + 19.19f) - 1.0f) / 255.0f;
    return float4(saturate(c), 1);
}
