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
    float4 tower;         // x body angular width, y tip narrowness, z tip share, w valley width
    float4 marks;         // x mark count, y cos of a mark's reach, z how far round a mark the hover ripple stays out
    float4 pin;           // rgb pin colour
    float4 hover;         // x hover ring count, y ring half-width
    float4 material;      // z ambient
    float4 color;         // rgb
    float4 lightDir;      // xyz, towards the light
    float4 shading;       // x model (0 smooth, 1 cel), y roughness, z specular strength, w smooth rim power
    float4 cel;           // x band count, y specular cutoff, z specular tone, w ink tone
    float4 celThresholds; // where bands 1, 2, 3 begin
    float4 celTones;      // bands 0...3, as multipliers on the colour
    float4 outline;       // x outer ink width, y pin ink width, z interior line width, w object units per NDC depth
    float4 lines;         // x interior line threshold (depth gap), y fade, z band edge softness (pixels)
    float4 rim;           // rgb smooth shading's rim-light tint, w its strength (0 for none)
};

// Buffer 2 ("waves") holds the wave height at each render-mesh point, from
// the fluid simulation (`OrbFluid`).
//
// Buffer 3 ("marks") holds two entries per mark: anchor (xyz) and tower
// height (w); tower tip direction (xyz) and valley mound height (w).
//
// Buffer 4 ("hover") holds two entries per hover ring: origin (xyz) and ring
// radius (w); ring height (x). Buffer 5 ("pins") holds one entry per pin:
// anchor (xyz) and the stem's base along it (w). Buffer 6 ("surface") holds
// the displaced surface, worked out once a frame by `orb_radius` and
// `orb_normals`.
//
// ORB_FETCH (set by the renderer) is 1 on GPUs that can read the framebuffer
// in a fragment shader (Apple GPUs). Colour attachment 1 then holds the
// orb's depth at each pixel, so the ink passes can tell the outer outline
// from interior lines and measure how far an edge stands in front.

struct VertexOut {
    float4 position [[position]];
    float3 normal;
};

// One vertex of the displaced surface, in object space.
struct SurfaceVertex {
    float4 position;  // xyz
    float4 normal;    // xyz
};

// Marks: each session's tower and the valley its pulling left. Returns the
// height they add (x), and how much of the hover ripple they let through
// (y, 0...1): none round a mark, so the pointer never moves one.
//
// A tower is a soft body with a narrower tip on top, like ferrofluid under
// a magnet; its tip leans with its bounce. A valley is a low mound inside a
// shallow moat holding the same volume (a 2D Ricker wavelet).
// PROVISIONAL: "How do sessions shape the terrain?"
static float2 markField(float3 p, constant Uniforms &U, constant float4 *marks) {
    uint count = uint(U.marks.x);
    float width = U.tower.x;
    float sigma = U.tower.w;
    float height = 0.0;
    float hoverKeep = 1.0;
    for (uint i = 0; i < count; i++) {
        float4 m0 = marks[2 * i];
        float4 m1 = marks[2 * i + 1];
        float c = dot(p, m0.xyz);
        if (c < U.marks.y) { continue; }
        float a = acos(clamp(c, -1.0, 1.0));

        float xb = a / width;
        float body = exp(-3.0 * xb * xb);
        float at = acos(clamp(dot(p, m1.xyz), -1.0, 1.0));
        float xt = at / (width * U.tower.y);
        float tip = exp(-3.0 * xt * xt);
        height += m0.w * mix(body, tip, U.tower.z);

        float u = a * a / (2.0 * sigma * sigma);
        height += m1.w * (1.0 - u) * exp(-u);

        float present = saturate(max(abs(m0.w), m1.w) * 50.0);
        hoverKeep *= 1.0 - present * smoothstep(1.6 * U.marks.z, 0.9 * U.marks.z, a);
    }
    return float2(height, hoverKeep);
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

// Pass 1: each render-mesh point displaced to the surface: the core sphere,
// the marks, the waves, and the hover ripple on the bare surface.
kernel void orb_radius(uint vid [[thread_position_in_grid]],
                       const device packed_float3 *positions [[buffer(0)]],
                       constant Uniforms &U [[buffer(1)]],
                       const device float *waves [[buffer(2)]],
                       constant float4 *marks [[buffer(3)]],
                       constant float4 *hover [[buffer(4)]],
                       device SurfaceVertex *surface [[buffer(6)]],
                       constant uint &count [[buffer(7)]]) {
    if (vid >= count) { return; }
    float3 p = normalize(float3(positions[vid]));
    float2 mark = markField(p, U, marks);
    float r = 1.0 + mark.x + waves[vid] + mark.y * hoverField(p, U, hover);
    surface[vid].position = float4(p * r, 1.0);
}

// Pass 2: each point's normal from the displaced triangles round it,
// weighted by their area.
kernel void orb_normals(uint vid [[thread_position_in_grid]],
                        const device uint *indices [[buffer(0)]],
                        const device uint *faceStart [[buffer(1)]],
                        const device uint *faces [[buffer(2)]],
                        constant float &winding [[buffer(3)]],
                        device SurfaceVertex *surface [[buffer(6)]],
                        constant uint &count [[buffer(7)]]) {
    if (vid >= count) { return; }
    float3 n = float3(0.0);
    for (uint k = faceStart[vid]; k < faceStart[vid + 1]; k++) {
        uint f = faces[k];
        float3 a = surface[indices[3 * f]].position.xyz;
        float3 b = surface[indices[3 * f + 1]].position.xyz;
        float3 c = surface[indices[3 * f + 2]].position.xyz;
        n += cross(b - a, c - a);
    }
    float3 p = surface[vid].position.xyz;
    n = length(n) > 0.0 ? normalize(winding * n) : normalize(p);
    surface[vid].normal = float4(n, 0.0);
}

// The orb's vertex, pushed `extrude` further out along its normal (an ink
// hull; 0 for the orb itself).
static VertexOut orbVertex(uint vid, const device SurfaceVertex *surface, constant Uniforms &U, float extrude) {
    SurfaceVertex v = surface[vid];
    VertexOut out;
    float4 world = U.model * float4(v.position.xyz + extrude * v.normal.xyz, 1.0);
    out.position = U.projection * world;
    out.normal = (U.model * float4(v.normal.xyz, 0.0)).xyz;
    return out;
}

vertex VertexOut orb_vertex(uint vid [[vertex_id]],
                            const device SurfaceVertex *surface [[buffer(6)]],
                            constant Uniforms &U [[buffer(1)]]) {
    return orbVertex(vid, surface, U, 0.0);
}

// The outer ink outline: the surface pushed out along its normals, drawn
// with its front faces culled, so only the rim sticking out past the orb's
// silhouette survives.
vertex VertexOut orb_outline_vertex(uint vid [[vertex_id]],
                                    const device SurfaceVertex *surface [[buffer(6)]],
                                    constant Uniforms &U [[buffer(1)]]) {
    return orbVertex(vid, surface, U, U.outline.x);
}

// Interior lines: a thinner hull. Its rim lands on the orb where a tower's
// edge passes in front of the body behind it.
vertex VertexOut orb_line_vertex(uint vid [[vertex_id]],
                                 const device SurfaceVertex *surface [[buffer(6)]],
                                 constant Uniforms &U [[buffer(1)]]) {
    return orbVertex(vid, surface, U, U.outline.z);
}

// How far `edge` is past `threshold`, eased over `softness` (fwidth units of
// `edge`), so band edges are clean, one-pixel steps rather than jaggies.
static float step01(float threshold, float edge, float softness) {
    float w = max(fwidth(edge) * softness, 1e-5);
    return smoothstep(threshold - w, threshold + w, edge);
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
    float soft = U.lines.z;

    int bands = int(U.cel.x);
    float tone = U.celTones[0];
    for (int i = 1; i < bands; i++) {
        tone = mix(tone, U.celTones[i], step01(U.celThresholds[i - 1], light, soft));
    }
    float3 colour = base * tone;
    float spec = step01(U.cel.y, dot(n, h), soft) * step(0.0, dot(n, l));
    colour = mix(colour, mix(base, float3(1.0), U.cel.z), spec);
    return saturate(colour);
}

// Smooth, semi-matte shading: soft wrapped diffuse plus a sky/ground ambient
// fill, a broad, faint highlight, and (if the theme has one) a fresnel rim
// light round the silhouette. The view looks down -z, so n.z is facing.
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
    float3 rim = U.rim.rgb * U.rim.w * pow(1.0 - saturate(n.z), max(U.shading.w, 1.0));
    return saturate(diffuse + spec + rim);
}

// The theme's shading model. A new model is a new function and a new case here
// (and in `ShadingModel` on the Swift side).
static float3 shade(VertexOut in, float3 base, constant Uniforms &U) {
    switch (int(U.shading.x)) {
        case 1: return celShade(normalize(in.normal), base, U);
        default: return smoothShade(normalize(in.normal), base, U);
    }
}

static float3 inkColour(constant Uniforms &U) {
    return saturate(U.color.rgb * U.cel.w);
}

// The pin keeps its own red in every theme. Cel cuts it into the same bands
// as the orb; smooth shading gives it a small, glossier highlight than the orb's.
static float3 pinShade(VertexOut in, constant Uniforms &U) {
    float3 n = normalize(in.normal);
    if (int(U.shading.x) == 1) { return celShade(n, U.pin.rgb, U); }
    float3 l = normalize(U.lightDir.xyz);
    float3 h = normalize(l + float3(0.0, 0.0, 1.0));
    float wrap = saturate((dot(n, l) + 0.3) / 1.3);
    float3 diffuse = U.pin.rgb * (0.45 + 0.55 * wrap);
    float spec = pow(saturate(dot(n, h)), 24.0) * 0.25;
    return saturate(diffuse + spec);
}

#if ORB_FETCH
// Solids write their colour and, to attachment 1, their depth.
struct SolidOut {
    float4 colour [[color(0)]];
    float depth [[color(1)]];
};

fragment SolidOut orb_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    // Premultiplied alpha; the orb itself is fully opaque.
    return { float4(shade(in, U.color.rgb, U), 1.0), in.position.z };
}

fragment SolidOut pin_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return { float4(pinShade(in, U), 1.0), in.position.z };
}

// The outer outline only where nothing solid was drawn: round the silhouette.
fragment float4 outline_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]],
                                 float solidDepth [[color(1)]]) {
    if (solidDepth <= 1.0) { discard_fragment(); }
    return float4(inkColour(U), 1.0);
}

// Interior lines only on the orb, where the edge stands in front of the
// surface behind it by more than the threshold: a tower passing in front of
// the body, not a shallow fold of the waves. They ease in over the fade, so
// short fragments at a line's ends taper instead of leaving specks.
fragment float4 line_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]],
                              float4 under [[color(0)]], float solidDepth [[color(1)]]) {
    if (solidDepth > 1.0) { discard_fragment(); }
    float gap = (solidDepth - in.position.z) * U.outline.w;
    float k = smoothstep(U.lines.x, U.lines.x + max(U.lines.y, 1e-5), gap);
    if (k <= 0.0) { discard_fragment(); }
    return float4(mix(under.rgb, inkColour(U), k), 1.0);
}
#else
// Without framebuffer reads the hull can't tell the silhouette from the
// interior: the outer outline also inks every fold it pokes through, and
// there's no separate interior-line pass.
fragment float4 orb_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return float4(shade(in, U.color.rgb, U), 1.0);
}

fragment float4 pin_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return float4(pinShade(in, U), 1.0);
}

fragment float4 outline_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return float4(inkColour(U), 1.0);
}
#endif

// Ink round the pins: always drawn, they're small and stand clear.
fragment float4 ink_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return float4(inkColour(U), 1.0);
}

// Pins: solid, never moved by the waves. Each instance stands on its anchor
// at its tower's tip and rides only the orb's spin.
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
"""#
