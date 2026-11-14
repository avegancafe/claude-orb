// The orb's Metal shaders, compiled at runtime with
// `MTLDevice.makeLibrary(source:options:)`. They live in a Swift string because
// the Command Line Tools don't ship the `metal` compiler, so `.metal` files
// can't be precompiled into a metallib.
//
// The `Uniforms` layout must match `OrbUniforms` in OrbRenderer.swift.

let orbShaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 model;       // spin and tilt
    float4x4 projection;  // orthographic, fits the orb to the view
    float4 spike;         // x height, y angular width, z sharpness, w count
    float4 warble;        // x amplitude, y speed, z scale, w time (seconds)
    float4 material;      // x roughness, y specular strength, z ambient
    float4 color;         // rgb
    float4 lightDir;      // xyz, towards the light
};

struct VertexOut {
    float4 position [[position]];
    float3 normal;
};

// Gradient noise, used for the warble.
static float3 hash3(float3 p) {
    p = float3(dot(p, float3(127.1, 311.7, 74.7)),
               dot(p, float3(269.5, 183.3, 246.1)),
               dot(p, float3(113.5, 271.9, 124.6)));
    return -1.0 + 2.0 * fract(sin(p) * 43758.5453123);
}

static float gradientNoise(float3 p) {
    float3 i = floor(p);
    float3 f = fract(p);
    float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float n000 = dot(hash3(i + float3(0, 0, 0)), f - float3(0, 0, 0));
    float n100 = dot(hash3(i + float3(1, 0, 0)), f - float3(1, 0, 0));
    float n010 = dot(hash3(i + float3(0, 1, 0)), f - float3(0, 1, 0));
    float n110 = dot(hash3(i + float3(1, 1, 0)), f - float3(1, 1, 0));
    float n001 = dot(hash3(i + float3(0, 0, 1)), f - float3(0, 0, 1));
    float n101 = dot(hash3(i + float3(1, 0, 1)), f - float3(1, 0, 1));
    float n011 = dot(hash3(i + float3(0, 1, 1)), f - float3(0, 1, 1));
    float n111 = dot(hash3(i + float3(1, 1, 1)), f - float3(1, 1, 1));
    return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
               mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

// Max with a rounded crease, so neighbouring spikes meet in a smooth valley
// instead of a jagged seam.
// The blend narrows to nothing as either side reaches 0, so the bare surface
// between spikes stays continuous.
static float smoothMax(float a, float b, float k) {
    k = min(k, 2.0 * min(a, b));
    if (k <= 0.0) { return max(a, b); }
    float h = max(k - abs(a - b), 0.0) / k;
    return max(a, b) + h * h * k * 0.25;
}

// Distance from the centre to the surface along unit direction p.
static float surfaceRadius(float3 p, constant Uniforms &U, const device float4 *spikeDirs) {
    // Spikes: a cone around each spike direction, taking the tallest one.
    float spikes = 0.0;
    uint count = uint(U.spike.w);
    for (uint i = 0; i < count; i++) {
        float c = clamp(dot(p, spikeDirs[i].xyz), -1.0, 1.0);
        float k = saturate(1.0 - acos(c) / U.spike.y);
        if (k > 0.0) {
            spikes = smoothMax(spikes, pow(k, U.spike.z), 0.12);
        }
    }

    // Warble: two layers of noise drifting against each other, so the surface
    // churns instead of sliding.
    float t = U.warble.w * U.warble.y;
    float3 q = p * U.warble.z;
    float w = gradientNoise(q + float3(0.0, t, 0.0))
            + 0.5 * gradientNoise(q * 2.03 + float3(t * 1.3, 0.0, -t * 0.7));

    return 1.0 + U.spike.x * spikes + U.warble.x * w;
}

static float3 surfacePoint(float3 dir, constant Uniforms &U, const device float4 *spikeDirs) {
    float3 p = normalize(dir);
    return p * surfaceRadius(p, U, spikeDirs);
}

vertex VertexOut orb_vertex(uint vid [[vertex_id]],
                            const device packed_float3 *positions [[buffer(0)]],
                            constant Uniforms &U [[buffer(1)]],
                            const device float4 *spikeDirs [[buffer(2)]]) {
    float3 p = normalize(float3(positions[vid]));

    // Recompute the normal from the displaced surface by finite differences,
    // so the lighting follows the spikes and the warble.
    float3 helper = abs(p.y) < 0.99 ? float3(0, 1, 0) : float3(1, 0, 0);
    float3 t1 = normalize(cross(p, helper));
    float3 t2 = cross(p, t1);
    const float e = 0.003;
    float3 p0 = surfacePoint(p, U, spikeDirs);
    float3 pa = surfacePoint(p + e * t1, U, spikeDirs);
    float3 pb = surfacePoint(p + e * t2, U, spikeDirs);
    float3 n = normalize(cross(pa - p0, pb - p0));
    if (dot(n, p) < 0.0) { n = -n; }

    VertexOut out;
    float4 world = U.model * float4(p0, 1.0);
    out.position = U.projection * world;
    out.normal = (U.model * float4(n, 0.0)).xyz;
    return out;
}

fragment float4 orb_fragment(VertexOut in [[stage_in]],
                             constant Uniforms &U [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    float3 l = normalize(U.lightDir.xyz);
    float3 v = float3(0.0, 0.0, 1.0);
    float3 h = normalize(l + v);

    float roughness = U.material.x;
    float specStrength = U.material.y;
    float ambient = U.material.z;

    // Soft wrapped diffuse plus a sky/ground ambient fill.
    float wrap = saturate((dot(n, l) + 0.3) / 1.3);
    float hemi = mix(0.55, 1.0, n.y * 0.5 + 0.5);
    float3 base = U.color.rgb;
    float3 diffuse = base * (ambient * hemi + (1.0 - ambient) * wrap);

    // A broad, faint highlight: semi-matte.
    float shininess = mix(80.0, 4.0, roughness);
    float spec = pow(saturate(dot(n, h)), shininess) * specStrength * saturate(dot(n, l));

    // Premultiplied alpha; the orb itself is fully opaque.
    return float4(saturate(diffuse + spec), 1.0);
}
"""#
