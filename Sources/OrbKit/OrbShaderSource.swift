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
    float4 spike;         // x height, y body angular width, z tip narrowness, w tip share
    float4 flankRing;     // x cos of spike reach, y ring amount, z ring wavenumber, w ring phase
    float4 warble;        // x amplitude, y speed, z scale, w time (seconds)
    float4 warbleDetail;  // x octaves, y lacunarity, z gain, w per-octave speed-up
    float4 flow;          // x warble warp, y flank warp, z drop count, w flank ring reach
    float4 drop;          // x ring wavenumber
    float4 marks;         // x mark count, y valley ripple wavenumber, z peak width, w valley width
    float4 pin;           // rgb pin colour
    float4 hover;         // x hover ring count, y ring half-width
    float4 material;      // z ambient, w spike count
    float4 color;         // rgb
    float4 lightDir;      // xyz, towards the light
    float4 shading;       // x model (0 smooth, 1 cel), y roughness, z specular strength
    float4 cel;           // x band count, y specular cutoff, z specular tone, w ink tone
    float4 celThresholds; // where bands 1, 2, 3 begin
    float4 celTones;      // bands 0...3, as multipliers on the colour
    float4 outline;       // x orb outline width, y pin outline width
};

// Buffer 2 ("shape") holds, per frame: for each spike, its body (xyz
// direction, w height multiplier) then its tip (xyz direction, w width
// multiplier); then two per drop: centre (xyz) and ring height (w), then
// ring radius (x) and envelope width (y), both in radians.
//
// Buffer 3 ("marks") holds three entries per mark: anchor (xyz) and peak
// height (w); peak tip direction (xyz) and valley depth (w); valley ripple
// height (x), ripple phase (y) and how strongly it clears spikes (z).
//
// Buffer 4 ("hover") holds two entries per hover ring: origin (xyz) and ring
// radius (w); ring height (x). Buffer 5 ("pins") holds one entry per pin:
// anchor (xyz) and the stem's base along it (w).

struct VertexOut {
    float4 position [[position]];
    float3 normal;
};

// Integer hash (pcg3d) to a gradient in -1...1. Exact for any cell
// coordinate, so the noise stays smooth however far time has carried it.
static float3 hash3(float3 cell) {
    uint3 v = as_type<uint3>(int3(cell)) * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return float3(v) * (2.0 / 4294967295.0) - 1.0;
}

static float gradientNoise(float3 p) {
    float3 i = floor(p);
    float3 f = p - i;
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

// A slowly churning vector field. It warps the warble's own coordinates and
// drags the spikes sideways, so both fold and gurgle instead of sliding.
static float3 flowField(float3 p, constant Uniforms &U) {
    float t = U.warble.w * U.warble.y;
    float3 q = p * U.warble.z;
    return float3(gradientNoise(q + float3(0.0, t * 0.7, 0.0)),
                  gradientNoise(q + float3(5.2, -t * 0.6, 1.3)),
                  gradientNoise(q + float3(-3.1, 2.7, t * 0.8)));
}

// Spikes, in units of the average spike height.
//
// Each spike is a soft gaussian body with a narrower gaussian tip on top, so
// it has rounded flanks and a rounded point, like ferrofluid. The tip's axis
// leans off the body's, so the spike bends. Rings of bulge climb each spike
// by modulating its width with a wave along the angle from its axis. Spikes
// are summed rather than max-ed, so neighbours melt into each other like
// metaballs instead of meeting at a crease.
static float spikeField(float3 p, constant Uniforms &U, constant float4 *shape) {
    float total = 0.0;
    uint count = uint(U.material.w);
    for (uint i = 0; i < count; i++) {
        float4 body = shape[2 * i];
        float4 tip = shape[2 * i + 1];
        float c = dot(p, body.xyz);
        if (c < U.flankRing.x) { continue; }
        float a = acos(clamp(c, -1.0, 1.0));
        // Rings fade out towards the spike's foot, so they climb the spike
        // instead of terracing the core around it. 2.39996 rad (the golden
        // angle) staggers them from spike to spike.
        float xr = a / (U.spike.y * U.flow.w);
        float ring = 1.0 + U.flankRing.y * exp(-xr * xr)
                         * sin(U.flankRing.z * a + U.flankRing.w + float(i) * 2.39996);
        float bodyWidth = U.spike.y * tip.w * ring;
        float xb = a / bodyWidth;
        float bodyShape = exp(-3.0 * xb * xb);
        float at = acos(clamp(dot(p, tip.xyz), -1.0, 1.0));
        float xt = at / (bodyWidth * U.spike.z);
        float tipShape = exp(-3.0 * xt * xt);
        total += body.w * mix(bodyShape, tipShape, U.spike.w);
    }
    return total;
}

// Warble, in units of its amplitude: big slow blobs plus finer, faster,
// weaker layers on top, all on warped coordinates.
static float warbleField(float3 p, float3 flow, constant Uniforms &U) {
    float t = U.warble.w * U.warble.y;
    float3 r = p * U.warble.z + U.flow.x * flow;
    float total = 0.0, amplitude = 1.0, frequency = 1.0, speed = 1.0;
    int octaves = int(U.warbleDetail.x);
    for (int o = 0; o < octaves; o++) {
        float s = (o % 2 == 0) ? 1.0 : -1.0;
        float3 drift = float3(0.5 * s, 1.0, -0.3 * s) * (t * speed);
        total += amplitude * gradientNoise(r * frequency + drift + float3(17.3 * o, 0.0, 9.1 * o));
        amplitude *= U.warbleDetail.z;
        frequency *= U.warbleDetail.y;
        speed *= U.warbleDetail.w;
    }
    return total;
}

// Drops: trains of circular rings spreading out across the surface from
// where each drop landed, by distance along the sphere. The train is a few
// crests under a travelling envelope that widens and fades; trains from
// different drops add up, so they interfere. Faded out right at the drop's
// centre and on its far side, where all the rings meet in a point.
static float dropField(float3 p, constant Uniforms &U, constant float4 *shape) {
    uint first = 2 * uint(U.material.w);
    uint count = uint(U.flow.z);
    float total = 0.0;
    for (uint i = 0; i < count; i++) {
        float4 d0 = shape[first + 2 * i];
        float4 d1 = shape[first + 2 * i + 1];
        float d = acos(clamp(dot(p, d0.xyz), -1.0, 1.0));
        float x = (d - d1.x) / d1.y;
        if (abs(x) > 3.0) { continue; }
        float envelope = exp(-x * x);
        float nearCentre = 1.0 - exp(-(d * d) / 0.02);
        float farSide = 1.0 - exp(-((3.14159265 - d) * (3.14159265 - d)) / 0.02);
        total += d0.w * envelope * nearCentre * farSide * cos(U.drop.x * (d - d1.x));
    }
    return total;
}

// Marks: each session's peak in the middle of its valley. Returns the height
// they add (x), how much of the spikes they leave standing (y, 0...1): a
// mark clears the spikes out of its valley so its peak reads as a mark, not
// as one more spike; and how much of the hover ripple they let through (z,
// 0...1): none across the valley, so the pointer never moves a mark.
//
// A working valley ripples with rings spreading from its centre. A waiting
// peak's twitch is already in its height and tip direction (worked out on
// the CPU).
// PROVISIONAL: "How do sessions shape the terrain?"
static float3 markField(float3 p, constant Uniforms &U, constant float4 *marks) {
    uint count = uint(U.marks.x);
    float peakWidth = U.marks.z;
    float valleyWidth = U.marks.w;
    float reachCos = cos(min(2.5 * valleyWidth, 3.14159));
    float height = 0.0;
    float keep = 1.0;
    float hoverKeep = 1.0;
    for (uint i = 0; i < count; i++) {
        float4 m0 = marks[3 * i];
        float4 m1 = marks[3 * i + 1];
        float4 m2 = marks[3 * i + 2];
        float c = dot(p, m0.xyz);
        if (c < reachCos) { continue; }
        float a = acos(clamp(c, -1.0, 1.0));
        float xv = a / valleyWidth;
        float valleyShape = exp(-3.0 * xv * xv);

        // Ripple rings fade in away from the centre (no dimple under the
        // peak) and out towards the valley's rim.
        float ring = 2.0 * 2.71828 * xv * xv * exp(-2.0 * xv * xv);
        float ripple = m2.x * ring * sin(U.marks.y * a - m2.y);

        float at = acos(clamp(dot(p, m1.xyz), -1.0, 1.0));
        float xp = at / peakWidth;
        float peak = m0.w * exp(-3.0 * xp * xp);

        height += peak - m1.w * valleyShape + ripple;
        keep *= 1.0 - m2.z * valleyShape;
        float present = saturate(max(m0.w, m1.w) * 50.0);  // any mark at all, however eroded
        hoverKeep *= 1.0 - present * smoothstep(1.6 * valleyWidth, 0.9 * valleyWidth, a);
    }
    return float3(height, keep, hoverKeep);
}

// Hover ripple: a single crisp ring (one crest between two shallow troughs)
// racing out from under the pointer. Unlike a working valley's fine, steady
// rings it is one pulse at a time, wide-ranging and fast.
static float hoverField(float3 p, constant Uniforms &U, constant float4 *hover) {
    uint count = uint(U.hover.x);
    float total = 0.0;
    for (uint i = 0; i < count; i++) {
        float4 h0 = hover[2 * i];
        float height = hover[2 * i + 1].x;
        float d = acos(clamp(dot(p, h0.xyz), -1.0, 1.0));
        float x = (d - h0.w) / U.hover.y;
        if (abs(x) > 3.0) { continue; }
        float nearCentre = 1.0 - exp(-(d * d) / 0.01);
        total += height * (1.0 - 2.0 * x * x) * exp(-x * x) * nearCentre;
    }
    return total;
}

// Distance from the centre to the surface along unit direction p: the core
// sphere plus one term per kind of shape.
static float surfaceRadius(float3 p, constant Uniforms &U, constant float4 *shape, constant float4 *marks,
                           constant float4 *hover) {
    float3 flow = flowField(p, U);
    float3 spikeP = normalize(p + U.flow.y * flow);
    float3 mark = markField(p, U, marks);
    return 1.0
         + mark.y * U.spike.x * spikeField(spikeP, U, shape)
         + U.warble.x * warbleField(p, flow, U)
         + dropField(p, U, shape)
         + mark.x
         // The hover ripple moves only the bare surface: marks' valleys keep it out.
         + mark.z * hoverField(p, U, hover);
}

static float3 surfacePoint(float3 dir, constant Uniforms &U, constant float4 *shape, constant float4 *marks,
                           constant float4 *hover) {
    float3 p = normalize(dir);
    return p * surfaceRadius(p, U, shape, marks, hover);
}

// The orb's vertex, displaced onto the surface and pushed `extrude` further
// out along its normal (the ink outline's hull; 0 for the orb itself).
static VertexOut orbVertex(uint vid, const device packed_float3 *positions, constant Uniforms &U,
                           constant float4 *shape, constant float4 *marks, constant float4 *hover,
                           float extrude) {
    float3 p = normalize(float3(positions[vid]));

    // Recompute the normal from the displaced surface by finite differences,
    // so the lighting follows the spikes and the warble.
    float3 helper = abs(p.y) < 0.99 ? float3(0, 1, 0) : float3(1, 0, 0);
    float3 t1 = normalize(cross(p, helper));
    float3 t2 = cross(p, t1);
    const float e = 0.003;
    float3 p0 = surfacePoint(p, U, shape, marks, hover);
    float3 pa = surfacePoint(p + e * t1, U, shape, marks, hover);
    float3 pb = surfacePoint(p + e * t2, U, shape, marks, hover);
    float3 n = normalize(cross(pa - p0, pb - p0));
    if (dot(n, p) < 0.0) { n = -n; }

    VertexOut out;
    float4 world = U.model * float4(p0 + extrude * n, 1.0);
    out.position = U.projection * world;
    out.normal = (U.model * float4(n, 0.0)).xyz;
    return out;
}

vertex VertexOut orb_vertex(uint vid [[vertex_id]],
                            const device packed_float3 *positions [[buffer(0)]],
                            constant Uniforms &U [[buffer(1)]],
                            constant float4 *shape [[buffer(2)]],
                            constant float4 *marks [[buffer(3)]],
                            constant float4 *hover [[buffer(4)]]) {
    return orbVertex(vid, positions, U, shape, marks, hover, 0.0);
}

// The ink outline: the same surface pushed out along its normals, drawn with
// its front faces culled. Only the rim of back faces that sticks out past the
// orb survives the depth test, as a line round the silhouette.
vertex VertexOut orb_outline_vertex(uint vid [[vertex_id]],
                                    const device packed_float3 *positions [[buffer(0)]],
                                    constant Uniforms &U [[buffer(1)]],
                                    constant float4 *shape [[buffer(2)]],
                                    constant float4 *marks [[buffer(3)]],
                                    constant float4 *hover [[buffer(4)]]) {
    return orbVertex(vid, positions, U, shape, marks, hover, U.outline.x);
}

// Cel shading: the light (ambient fill included) cut into hard bands, each a
// tone of the one colour, plus a hard-edged highlight lifted towards white.
static float3 celShade(float3 n, float3 base, constant Uniforms &U) {
    float3 l = normalize(U.lightDir.xyz);
    float3 h = normalize(l + float3(0.0, 0.0, 1.0));
    float ambient = U.material.z;
    float wrap = saturate((dot(n, l) + 0.3) / 1.3);
    float hemi = mix(0.55, 1.0, n.y * 0.5 + 0.5);
    float light = ambient * hemi + (1.0 - ambient) * wrap;

    int bands = int(U.cel.x);
    float tone = U.celTones[0];
    for (int i = 1; i < bands; i++) {
        if (light >= U.celThresholds[i - 1]) { tone = U.celTones[i]; }
    }
    float3 colour = base * tone;
    if (dot(n, h) > U.cel.y && dot(n, l) > 0.0) {
        colour = mix(base, float3(1.0), U.cel.z);
    }
    return saturate(colour);
}

// Smooth, semi-matte shading: soft wrapped diffuse plus a sky/ground ambient
// fill, and a broad, faint highlight.
static float3 smoothShade(float3 n, float3 base, constant Uniforms &U) {
    float3 l = normalize(U.lightDir.xyz);
    float3 h = normalize(l + float3(0.0, 0.0, 1.0));
    float roughness = U.shading.y;
    float specStrength = U.shading.z;
    float ambient = U.material.z;
    float wrap = saturate((dot(n, l) + 0.3) / 1.3);
    float hemi = mix(0.55, 1.0, n.y * 0.5 + 0.5);
    float3 diffuse = base * (ambient * hemi + (1.0 - ambient) * wrap);
    float shininess = mix(80.0, 4.0, roughness);
    float spec = pow(saturate(dot(n, h)), shininess) * specStrength * saturate(dot(n, l));
    return saturate(diffuse + spec);
}

// The theme's shading model. A new model is a new function and a new case here
// (and in `ShadingModel` on the Swift side).
static float3 shade(float3 n, float3 base, constant Uniforms &U) {
    switch (int(U.shading.x)) {
        case 1: return celShade(n, base, U);
        default: return smoothShade(n, base, U);
    }
}

fragment float4 orb_fragment(VertexOut in [[stage_in]],
                             constant Uniforms &U [[buffer(1)]]) {
    // Premultiplied alpha; the orb itself is fully opaque.
    return float4(shade(normalize(in.normal), U.color.rgb, U), 1.0);
}

// Ink: one flat dark orange, for the outlines of both the orb and the pins.
fragment float4 ink_fragment(VertexOut in [[stage_in]],
                             constant Uniforms &U [[buffer(1)]]) {
    return float4(saturate(U.color.rgb * U.cel.w), 1.0);
}

// Pins: solid, never warbled. Each instance stands on its anchor at the
// peak's height and rides only the orb's spin.
struct PinVertex {
    packed_float3 position;  // stem along +y from the pin's foot
    packed_float3 normal;
};

static VertexOut pinVertex(uint vid, uint iid, const device PinVertex *vertices, constant Uniforms &U,
                           constant float4 *pins, float extrude) {
    float4 pin = pins[iid];
    float3 up = normalize(pin.xyz);
    float3 helper = abs(up.y) < 0.99 ? float3(0, 1, 0) : float3(1, 0, 0);
    float3 t1 = normalize(cross(up, helper));
    float3 t2 = cross(up, t1);
    float3 local = float3(vertices[vid].position);
    float3 localNormal = float3(vertices[vid].normal);
    float3 p = up * (pin.w + local.y) + t1 * local.x + t2 * local.z;
    float3 n = t1 * localNormal.x + up * localNormal.y + t2 * localNormal.z;

    VertexOut out;
    out.position = U.projection * (U.model * float4(p + extrude * n, 1.0));
    out.normal = (U.model * float4(n, 0.0)).xyz;
    return out;
}

vertex VertexOut pin_vertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            const device PinVertex *vertices [[buffer(0)]],
                            constant Uniforms &U [[buffer(1)]],
                            constant float4 *pins [[buffer(5)]]) {
    return pinVertex(vid, iid, vertices, U, pins, 0.0);
}

vertex VertexOut pin_outline_vertex(uint vid [[vertex_id]],
                                    uint iid [[instance_id]],
                                    const device PinVertex *vertices [[buffer(0)]],
                                    constant Uniforms &U [[buffer(1)]],
                                    constant float4 *pins [[buffer(5)]]) {
    return pinVertex(vid, iid, vertices, U, pins, U.outline.y);
}

// The pin keeps its own red in every theme. Cel cuts it into the same bands
// as the orb; smooth shading gives it a small, glossier highlight than the orb's.
fragment float4 pin_fragment(VertexOut in [[stage_in]],
                             constant Uniforms &U [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    if (int(U.shading.x) == 1) { return float4(celShade(n, U.pin.rgb, U), 1.0); }
    float3 l = normalize(U.lightDir.xyz);
    float3 h = normalize(l + float3(0.0, 0.0, 1.0));
    float wrap = saturate((dot(n, l) + 0.3) / 1.3);
    float3 diffuse = U.pin.rgb * (0.45 + 0.55 * wrap);
    float spec = pow(saturate(dot(n, h)), 24.0) * 0.25;
    return float4(saturate(diffuse + spec), 1.0);
}
"""#
