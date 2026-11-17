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
    float4 marks;         // x mark count, y cos of a mark's reach
    float4 pin;           // rgb pin colour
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
    // The stylized models' own block. style: x time (wall-clock seconds,
    // wrapped), y view height and z view width (pixels). Then per model:
    // Jelly (2): A x absorption, y see-through, z backdrop level, w scatter;
    //   B x fresnel base, y ground level, z sky level, w wrap; C x specular
    //   strength, y shininess, z refractive index, w sheen; D x tower path,
    //   y tower path ramp, z chunk density, w chunk light; E x caustic
    //   strength, y caustic power, z caustic lift, w chunk rounding; F x
    //   caustic shimmer, y shimmer rate, z chunk cloudiness, w the bent
    //   path's share of the absorbing path. Fragment buffer 3 holds the
    //   body's inverse transform (entries 0...2, columns, xyz) with the
    //   chunks' wrap, glint and glint power (their w); 3 x chunk count, y
    //   sheen power, z shimmer scale; 4 xy the room's horizon band, zw the
    //   caustic's band in from the rim; 5 xy where it fades out at the
    //   silhouette; then four entries per chunk (`JellyChunks.shaderData`).
    // Sea urchin (3): A x paper lift, y dot cell (view heights, at the front
    //   of the orb), z unused, w grain; B x caustic strength, y scale, z speed,
    //   w sharpness; C x wrap, y fog, z depth darkening, w specular; D xy
    //   misregistration (which side the bare sliver shows), z ink gamma, w key
    //   line; E x smallest dot cell (pixels), y light level,
    //   z bubble count, w bubble ring (share of radius); F x paper grain. Fragment buffer 2
    //   holds the bubbles: centre (xy, view heights from the top left) and
    //   radius (z).
    float4 style;
    float4 styleA;
    float4 styleB;
    float4 styleC;
    float4 styleD;
    float4 styleE;
    float4 styleF;
};

// Buffer 2 ("waves") holds the wave height at each render-mesh point, from
// the fluid simulation (`OrbFluid`).
//
// Buffer 3 ("marks") holds two entries per mark: anchor (xyz) and tower
// height (w); tower tip direction (xyz) and valley mound height (w).
//
// Buffer 4 ("spikes") holds two entries per bristling spike: where it
// stands (xyz, a rest-frame direction) and its height (w); the render-mesh
// point nearest it (x) and its base radius (y). Buffer 7
// ("spikeShape") the theme's profile: x the flare's power, y roundness
// (0 pointed, 1 a dome), z the ink width round each spike.
//
// Buffer 5 ("pins") holds one entry per pin:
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
    // The surface point in object space (before the spin and tilt), where
    // the stylized models print their patterns, so the patterns turn with
    // the orb; and in the view's space (after them), where light falls.
    float3 object;
    float3 world;
};

// One vertex of the displaced surface, in object space.
struct SurfaceVertex {
    float4 position;  // xyz
    float4 normal;    // xyz
};

// Marks: each session's tower and the valley its pulling left. Returns the
// height they add.
//
// A tower is a soft body with a narrower tip on top, like ferrofluid under
// a magnet; its tip leans with its bounce. A valley is a low mound inside a
// shallow moat holding the same volume (a 2D Ricker wavelet).
// PROVISIONAL: "How do sessions shape the terrain?"
static float markField(float3 p, constant Uniforms &U, constant float4 *marks) {
    uint count = uint(U.marks.x);
    float width = U.tower.x;
    float sigma = U.tower.w;
    float height = 0.0;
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
    }
    return height;
}

// Pass 1: each render-mesh point displaced to the surface: the core sphere,
// the marks and the waves.
kernel void orb_radius(uint vid [[thread_position_in_grid]],
                       const device packed_float3 *positions [[buffer(0)]],
                       constant Uniforms &U [[buffer(1)]],
                       const device float *waves [[buffer(2)]],
                       constant float4 *marks [[buffer(3)]],
                       device SurfaceVertex *surface [[buffer(6)]],
                       constant uint &count [[buffer(7)]]) {
    if (vid >= count) { return; }
    float3 p = normalize(float3(positions[vid]));
    float r = 1.0 + markField(p, U, marks) + waves[vid];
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

// MARK: Stylized models (Jelly, Sea urchin)
//
// They keep their own noise, so they don't lean on the surface's.

static float styleHash(float3 p) {
    uint3 v = as_type<uint3>(int3(floor(p))) * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    return float(v.x + v.y + v.z) * (1.0 / 4294967295.0);
}

// Value noise in 0...1, smooth in p.
static float styleNoise(float3 p) {
    float3 i = floor(p);
    float3 f = p - i;
    float3 u = f * f * (3.0 - 2.0 * f);
    float a = mix(mix(styleHash(i), styleHash(i + float3(1, 0, 0)), u.x),
                  mix(styleHash(i + float3(0, 1, 0)), styleHash(i + float3(1, 1, 0)), u.x), u.y);
    float b = mix(mix(styleHash(i + float3(0, 0, 1)), styleHash(i + float3(1, 0, 1)), u.x),
                  mix(styleHash(i + float3(0, 1, 1)), styleHash(i + float3(1, 1, 1)), u.x), u.y);
    return mix(a, b, u.z);
}

// Object units across one view height: the stylized models size their
// patterns in view heights, as seen at the front of the orb.
static float objectPerView(constant Uniforms &U) {
    return 2.0 / U.projection[1][1];
}

// A grid of near-square cells printed on the orb: the sphere seen as a cube,
// each face split into n × n cells at equal angles (so they barely grow
// towards the corners). For rest-frame direction d, the face (0...5) and the
// cell coordinate across it, 0...n. With n whole, a cell edge runs along
// every cube edge, and a coordinate that is whole on one side is whole on the
// other, so a pattern that is periodic per cell and symmetric in its two
// axes meets itself across the seams.
struct SphereCell {
    float2 g;
    float face;
};

static SphereCell sphereCell(float3 d, float n) {
    float3 a = abs(d);
    float2 uv;
    float face;
    if (a.x >= a.y && a.x >= a.z) { uv = d.yz / a.x; face = d.x > 0.0 ? 0.0 : 1.0; }
    else if (a.y >= a.z) { uv = d.xz / a.y; face = d.y > 0.0 ? 2.0 : 3.0; }
    else { uv = d.xy / a.z; face = d.z > 0.0 ? 4.0 : 5.0; }
    float2 even = atan(uv) * (4.0 / M_PI_F);  // -1...1, equal angles
    return { (even * 0.5 + 0.5) * n, face };
}

// Whole cells per cube face for cells `cell` object units across at the front.
static float cellsPerFace(float cell) {
    return max(1.0, round(0.5 * M_PI_F / max(cell, 1e-4)));
}

// How many cells (of n per face) one pixel spans at rest-frame direction d:
// small facing the viewer, growing towards the silhouette. From d itself, so
// it doesn't jump at the cube's seams as the cell coordinate does.
static float cellsPerPixel(float3 d, float n) {
    float step = max(length(dfdx(d)), length(dfdy(d)));  // radians per pixel, the steeper way
    return step * n / (0.5 * M_PI_F);
}

// The orb's vertex, pushed `extrude` further out along its normal (an ink
// hull; 0 for the orb itself).
static VertexOut orbVertex(uint vid, const device SurfaceVertex *surface, constant Uniforms &U, float extrude) {
    SurfaceVertex v = surface[vid];
    VertexOut out;
    float4 world = U.model * float4(v.position.xyz + extrude * v.normal.xyz, 1.0);
    out.position = U.projection * world;
    out.normal = (U.model * float4(v.normal.xyz, 0.0)).xyz;
    out.object = v.position.xyz;
    out.world = world.xyz;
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

// Stylized models' shading (Jelly, Sea urchin).

// Jelly: see-through red jello, ray-traced through in one go. Each pixel
// follows its ray into the body, bent at the surface (refraction), through
// the core (the unit sphere in the rest frame; plus the tower it starts in,
// if it starts out past the core) and through any chunk on the way (boxes
// in the rest frame, `jelly` from entry 6). Along that path light is
// absorbed (Beer-Lambert, the chunks denser), so thin edges are clear and
// the deep middle a dark red; light scattered inside glows the jello's
// colour where it absorbs; the nearest chunk's faces are lit by the light
// that reaches them. On top: the room reflected (fresnel, all of it at the
// edge), a wet highlight, and a caustic glow opposite the light.
//
// The window can only dim what's behind it, by one alpha, never filter it:
// so alpha is how much the jello dims the desktop (green and blue's
// absorption blended towards the mean, by `seeThrough`), and the red it lets
// through past that is added as light over a backdrop of `backdropLevel`.
// The result is premultiplied, raising alpha under any light brighter than
// it, so a highlight stays a highlight.
static float4 shadeJelly(VertexOut in, constant Uniforms &U, constant float4 *jelly) {
    float3 n = normalize(in.normal);
    float3 l = normalize(U.lightDir.xyz);
    float3 v = float3(0.0, 0.0, 1.0);
    float3 base = max(U.color.rgb, float3(1e-3));
    float facing = saturate(n.z);
    float ambient = U.material.z;
    float third = 1.0 / 3.0;

    // The surface: the room reflected (Schlick's fresnel; brighter above
    // the horizon), a small, sharp wet highlight and a faint sheen.
    float fresnel = U.styleB.x + (1.0 - U.styleB.x) * pow(1.0 - facing, 5.0);
    float3 bounce = reflect(-v, n);
    float room = mix(U.styleB.y, U.styleB.z, smoothstep(jelly[4].x, jelly[4].y, bounce.y));
    float3 h = normalize(l + v);
    float nh = saturate(dot(n, h));
    float shine = U.styleC.x * pow(nh, U.styleC.y) + U.styleC.w * pow(nh, jelly[3].y);
    float3 surface = float3(fresnel * room + shine);

    // The ray, bent towards the middle, in the rest frame (jelly 0...2: the
    // body's transform undone), in view units.
    float3 bent = refract(-v, n, 1.0 / max(U.styleC.z, 1.0));
    if (dot(bent, bent) < 1e-6) { bent = -v; }
    float3 o = in.object;
    float3 d = jelly[0].xyz * bent.x + jelly[1].xyz * bent.y + jelly[2].xyz * bent.z;
    float a = max(dot(d, d), 1e-6);
    float b = dot(o, d);
    float disc = b * b - a * (dot(o, o) - 1.0);
    float enter = 0.0, leave = 0.0;
    if (disc > 0.0) {
        float root = sqrt(disc);
        enter = max((-b - root) / a, 0.0);
        leave = max((-b + root) / a, 0.0);
    }
    float tower = U.styleD.x * saturate((length(o) - 1.0) / max(U.styleD.y, 1e-4));
    // A bent ray never cuts a short chord (a ball lens), so the edges would
    // never thin out: the path absorbing the light is mostly the straight
    // one, a share of the way to the bent one. The bent ray finds the chunks.
    float3 s0 = -jelly[2].xyz;
    float a0 = max(dot(s0, s0), 1e-6), b0 = dot(o, s0);
    float disc0 = b0 * b0 - a0 * (dot(o, o) - 1.0);
    float straight = 0.0;
    if (disc0 > 0.0) {
        float root0 = sqrt(disc0);
        straight = max((-b0 + root0) / a0, 0.0) - max((-b0 - root0) / a0, 0.0);
    }
    float path = mix(straight, max(leave - enter, 0.0), U.styleF.w) + tower;

    // The chunks on that stretch: how much of it each fills, and the
    // nearest one's face.
    uint count = uint(jelly[3].x);
    float inChunks = 0.0, nearest = 1e9, chunkLength = 0.0, chunkTone = 1.0;
    float3 chunkNormal = float3(0.0, 0.0, 1.0);
    for (uint i = 0; i < count; i++) {
        float4 c0 = jelly[6 + 4 * i];
        float4 r0 = jelly[7 + 4 * i], r1 = jelly[8 + 4 * i], r2 = jelly[9 + 4 * i];
        float3 ext = float3(r0.w, r1.w, r2.w);
        float3 rel = o - c0.xyz;
        float bb = dot(rel, d);
        if (bb * bb - a * (dot(rel, rel) - dot(ext, ext)) <= 0.0) { continue; }  // misses its bounding sphere
        float3 lo = float3(dot(rel, r0.xyz), dot(rel, r1.xyz), dot(rel, r2.xyz));
        float3 ld = float3(dot(d, r0.xyz), dot(d, r1.xyz), dot(d, r2.xyz));
        float3 safe = select(ld, float3(1e-6), abs(ld) < 1e-6);
        float3 t1 = (-ext - lo) / safe, t2 = (ext - lo) / safe;
        float3 tmin = min(t1, t2), tmax = max(t1, t2);
        float tin = max(max(max(tmin.x, tmin.y), tmin.z), 0.0);
        float tout = min(min(min(tmax.x, tmax.y), tmax.z), leave);
        float len = tout - tin;
        if (len <= 0.0) { continue; }
        inChunks += len;
        if (tin < nearest) {
            nearest = tin;
            chunkLength = len;
            chunkTone = c0.w;
            // The face it enters by (the slab crossed last), its corners
            // rounded by bending the normal towards the box's middle.
            float3 axis = tmin.x >= tmin.y && tmin.x >= tmin.z ? float3(1.0, 0.0, 0.0)
                        : (tmin.y >= tmin.z ? float3(0.0, 1.0, 0.0) : float3(0.0, 0.0, 1.0));
            float3 local = -axis * sign(ld);
            float3 hit = (lo + ld * tin) / ext;
            local = normalize(mix(local, normalize(hit + float3(1e-5)), U.styleE.w));
            float3 rest = r0.xyz * local.x + r1.xyz * local.y + r2.xyz * local.z;
            chunkNormal = normalize((U.model * float4(rest, 0.0)).xyz);
        }
    }

    // Beer-Lambert: `base` is what one reference path lets through; the
    // chunks absorb `density` times as much.
    float depth = U.styleA.x * (path + (U.styleD.z - 1.0) * inChunks);
    float3 through = pow(base, float3(depth));
    float absorbed = 1.0 - dot(through, float3(third));

    // Light scattered inside: the jello's colour, where it absorbs.
    float wrap = saturate((dot(n, l) + U.styleB.w) / (1.0 + U.styleB.w));
    float lit = ambient + (1.0 - ambient) * wrap;
    float3 glow = base * U.styleA.w * lit * absorbed;

    // The nearest chunk's faces, lit by what reaches them through the jello
    // in front; solid where the path through it is long, fading to nothing
    // at its edges.
    // Chunks are cloudy as well as dense: they scatter what's behind them
    // away, so they hide the desktop more than their red alone would.
    if (chunkLength > 0.0) {
        float3 reach = pow(base, float3(U.styleA.x * nearest));
        float solid = 1.0 - exp(-U.styleF.z * chunkLength);
        float face = saturate((dot(chunkNormal, l) + jelly[0].w) / (1.0 + jelly[0].w));
        float3 chunk = base * chunkTone * (ambient + (1.0 - ambient) * face) * U.styleD.w * reach;
        float glint = jelly[1].w * pow(saturate(dot(chunkNormal, h)), jelly[2].w) * dot(reach, float3(third));
        glow = mix(glow, chunk + glint, solid);
        through *= 1.0 - solid;
    }

    // The caustic: light focused through the ball onto its far side, a soft
    // glow inside the rim opposite the light, shimmering slowly.
    float2 away = -normalize(l.xy);
    float2 side = length(n.xy) > 1e-4 ? normalize(n.xy) : float2(0.0);
    float rim = 1.0 - facing;
    float caustic = U.styleE.x * pow(saturate(dot(side, away)), U.styleE.y)
                  * smoothstep(jelly[4].z, jelly[4].w, rim) * (1.0 - smoothstep(jelly[5].x, jelly[5].y, rim));
    float shimmer = 1.0 + U.styleF.x * (2.0 * styleNoise(normalize(o + float3(1e-5)) * jelly[3].z
                                        + float3(0.0, 0.0, U.style.x * U.styleF.y)) - 1.0);
    glow += mix(base, float3(1.0), U.styleE.z) * caustic * shimmer;

    // Into one alpha, premultiplied.
    float3 passed = through * (1.0 - fresnel);
    float dims = mix(0.5 * (passed.g + passed.b), dot(passed, float3(third)), U.styleA.y);
    float3 colour = saturate(surface + (1.0 - fresnel) * glow + max(passed - dims, 0.0) * U.styleA.z);
    float alpha = max(1.0 - dims, max(colour.r, max(colour.g, colour.b)));
    return float4(colour, alpha);
}

// Bright, thin lines where two drifting noise fields cross zero: the network
// of light a wavy surface above focuses onto things below. A field in the
// water, stretched up and down along the light's fall, sampled where the
// surface is (`world`, in view heights), so the light lands on the body as
// it turns through it.
static float caustics(float3 world, constant Uniforms &U) {
    float t = U.style.x * U.styleB.z;
    float3 q = world * U.styleB.y + float3(1.5, 1.5, 0.0);
    float a = styleNoise(q + float3(0.31 * t, 0.4 * t, 0.17 * t));
    float b = styleNoise(q * 1.6 + float3(-0.23 * t, 0.3 * t + 2.0, 0.29 * t) + 5.3);
    float ridge = 1.0 - abs(a + b - 1.0) * 2.0;
    return pow(saturate(ridge), U.styleB.w);
}

// Sea urchin: a one-ink risograph print on the urchin itself. The underwater
// light (soft wrap, a dim underside, caustics from above, haze lifting the
// far edges and a faint highlight) stays put and sets how much ink each spot
// gets; the ink goes down as halftone dots on a screen printed on the body,
// roughened by grain, on paper (the ink lifted towards white) with a tooth
// of its own. Dots and paper turn with the orb under the light. A solid key
// line rings the silhouette, and the ink sits a touch off register, leaving
// bare paper down one side of it.
static float3 shadeUrchin(float3 n, float3 base, float2 pixel, float3 object, float3 world,
                          constant Uniforms &U, constant float4 *bubbles) {
    float3 l = normalize(U.lightDir.xyz);
    float3 h = normalize(l + float3(0.0, 0.0, 1.0));
    float facing = saturate(n.z);
    float ambient = U.material.z;
    float wrap = saturate((dot(n, l) + U.styleC.x) / (1.0 + U.styleC.x));
    float light = (ambient + (1.0 - ambient) * wrap) * U.styleE.y;
    light *= 1.0 - U.styleC.z * saturate(-n.y);
    float perView = objectPerView(U);
    float2 uv = pixel / max(U.style.y, 1.0);  // view units: 1 across the height (for the bubbles)
    light += U.styleB.x * caustics(world / perView, U) * saturate(0.4 + 0.6 * n.y);
    light += U.styleC.w * pow(saturate(dot(n, h)), 12.0);
    light = mix(light, 1.0, U.styleC.y * (1.0 - facing) * (1.0 - facing));

    // Halftone: ink where the coverage tops a dot-screen threshold, which
    // grows round dots from each cell's centre, through a checker at half
    // coverage, to round holes. The screen is a grid of cells on the sphere
    // (`sphereCell`), in the rest frame: it turns with the orb and stretches
    // up a tower. The threshold meets itself across the grid's seams.
    float coverage = pow(saturate(1.0 - light), U.styleD.z);
    float3 dir = normalize(object);
    float cells = cellsPerFace(max(U.styleA.y, U.styleE.x / max(U.style.y, 1.0)) * perView);
    float2 g = sphereCell(dir, cells).g;
    float threshold = 0.5 - 0.25 * (cos(6.2831853 * g.x) + cos(6.2831853 * g.y));
    threshold += U.styleA.w * (styleNoise(dir * (4.0 * cells / (0.5 * M_PI_F))) - 0.5);
    float edge = coverage - threshold;
    // Eased over about a pixel and a half across, from the steepest slope:
    // the dots shrink where the print turns away, so their edges stay crisp.
    float w = max(0.7 * length(float2(dfdx(edge), dfdy(edge))), 1e-4);
    float ink = smoothstep(-w, w, edge);
    // Towards the silhouette the cells crowd under a few pixels; there the
    // dots give way to their flat mean tone instead of shimmering.
    ink = mix(ink, coverage, smoothstep(0.4, 0.75, cellsPerPixel(dir, cells)));

    // Off register: a sliver of bare paper on the side the ink slid away from.
    float2 slide = length(U.styleD.xy) > 0.0 ? normalize(U.styleD.xy) : float2(0.0);
    float2 side = length(n.xy) > 1e-4 ? normalize(n.xy) : float2(0.0);
    float bare = smoothstep(0.25, 0.08, facing) * smoothstep(0.3, 0.7, dot(side, float2(-slide.x, slide.y)));
    float key = smoothstep(U.styleD.w, U.styleD.w * 0.6, facing);
    ink = max(ink, key) * (1.0 - bare);

    // The paper's tooth is on the body too; its fine octave settles to its
    // mean where it would fall under a pixel.
    float3 q = dir / perView;
    float fine = styleNoise(q * 260.0 + 7.0);
    fine = mix(fine, 0.5, smoothstep(0.3, 0.7, length(fwidth(q * 260.0))));
    float tooth = styleNoise(q * 90.0 + 3.0) * 0.6 + fine * 0.4;
    float3 paper = mix(base, float3(1.0), saturate(U.styleA.x + U.styleF.x * (2.0 * tooth - 1.0)));
    float3 colour = mix(paper, base, ink);

    // Bubbles: paper discs in an ink ring, with a bare highlight. Drawn on
    // the body only, so each pops as it rises past the silhouette.
    uint count = uint(U.styleE.z);
    for (uint i = 0; i < count; i++) {
        float4 b = bubbles[i];
        float d = length(uv - b.xy) / b.z;
        if (d > 1.2) { continue; }
        float aa = max(fwidth(d), 1e-4);
        float disc = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, d);
        float ring = smoothstep(1.0 - U.styleE.w - aa, 1.0 - U.styleE.w + aa, d);
        float shine = 1.0 - smoothstep(0.22 - aa, 0.22 + aa, length(uv - b.xy + b.z * float2(0.35, 0.35)) / b.z);
        float3 bubble = mix(paper, base, ring * (1.0 - shine));
        colour = mix(colour, bubble, disc);
    }
    return colour;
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
// Premultiplied: every model but Jelly is opaque.
static float4 shade(VertexOut in, float3 base, constant Uniforms &U, constant float4 *bubbles,
                    constant float4 *jelly) {
    switch (int(U.shading.x)) {
        case 1: return float4(celShade(normalize(in.normal), base, U), 1.0);
        case 2: return shadeJelly(in, U, jelly);
        case 3: return float4(shadeUrchin(normalize(in.normal), base, in.position.xy, in.object, in.world, U, bubbles), 1.0);
        default: return float4(smoothShade(normalize(in.normal), base, U), 1.0);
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

// Spikes are the body's own fluid, shaded as it is; but Sea urchin prints
// them as solid ink strokes: each is too fine for a halftone dot of its own,
// which would flicker between ink and paper as it twitched.
static float4 spikeShade(VertexOut in, constant Uniforms &U, constant float4 *bubbles, constant float4 *jelly) {
    if (int(U.shading.x) == 3) { return float4(U.color.rgb, 1.0); }
    return shade(in, U.color.rgb, U, bubbles, jelly);
}

#if ORB_FETCH
// Solids write their colour and, to attachment 1, their depth.
struct SolidOut {
    float4 colour [[color(0)]];
    float depth [[color(1)]];
};

fragment SolidOut orb_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]],
                               constant float4 *bubbles [[buffer(2)]], constant float4 *jelly [[buffer(3)]]) {
    // Premultiplied alpha: opaque, but for Jelly.
    return { shade(in, U.color.rgb, U, bubbles, jelly), in.position.z };
}

fragment SolidOut pin_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return { float4(pinShade(in, U), 1.0), in.position.z };
}

fragment SolidOut spike_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]],
                                 constant float4 *bubbles [[buffer(2)]], constant float4 *jelly [[buffer(3)]]) {
    return { spikeShade(in, U, bubbles, jelly), in.position.z };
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
fragment float4 orb_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]],
                             constant float4 *bubbles [[buffer(2)]], constant float4 *jelly [[buffer(3)]]) {
    return shade(in, U.color.rgb, U, bubbles, jelly);
}

fragment float4 pin_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]]) {
    return float4(pinShade(in, U), 1.0);
}

fragment float4 spike_fragment(VertexOut in [[stage_in]], constant Uniforms &U [[buffer(1)]],
                               constant float4 *bubbles [[buffer(2)]], constant float4 *jelly [[buffer(3)]]) {
    return spikeShade(in, U, bubbles, jelly);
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
    float4 world = U.model * float4(p + extrude * n, 1.0);
    out.position = U.projection * world;
    out.normal = (U.model * float4(n, 0.0)).xyz;
    out.object = p;
    out.world = world.xyz;
    return out;
}

vertex VertexOut pin_vertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            const device PinVertex *vertices [[buffer(0)]],
                            constant Uniforms &U [[buffer(1)]],
                            constant float4 *pins [[buffer(5)]]) {
    return pinVertex(vid, iid, vertices, U, pins, 0.0);
}

// Bristling spikes: each stands on the displaced surface, along its normal,
// so it rides the waves and its flared base meets the fluid
// tangentially. The profile, by the share of the way out from the tip (0) to
// the rim (1): (1 - s)^power for a point, (1 - s²)² for a dome; the rim sits
// a hair below the surface so no seam shows.
struct SpikeVertex {
    packed_float3 param;  // cos and sin round the spike, share out from the tip
};

static VertexOut spikeVertex(uint vid, uint iid, const device SpikeVertex *vertices, constant Uniforms &U,
                             const device float4 *spikes, const device SurfaceVertex *surface,
                             constant float4 &shape, float extrude) {
    float4 spike = spikes[2 * iid];
    float4 more = spikes[2 * iid + 1];
    SurfaceVertex foot = surface[uint(more.x)];
    // At the nearest mesh point's height and slope, carried over to where
    // the spike is (a hair off it as it swarms).
    // The foot itself, not straight out along the spike's direction, so a
    // spike on a tower's flank rides it as the tower leans and rattles.
    float r = length(foot.position.xyz);
    float3 dir = normalize(spike.xyz);
    float3 base = foot.position.xyz + (dir - foot.position.xyz / max(r, 1e-4)) * r;
    float3 up = normalize(foot.normal.xyz + dir - foot.position.xyz / max(r, 1e-4));
    float3 helper = abs(up.y) < 0.99 ? float3(0, 1, 0) : float3(1, 0, 0);
    float3 t1 = normalize(cross(up, helper));
    float3 t2 = cross(up, t1);
    float3 param = float3(vertices[vid].param);
    float s = param.z;
    float power = max(shape.x, 1.0);
    float pointed = pow(1.0 - s, power);
    float pointedSlope = -power * pow(max(1.0 - s, 1e-4), power - 1.0);
    float dome = (1.0 - s * s) * (1.0 - s * s);
    float domeSlope = -4.0 * s * (1.0 - s * s);
    float h = mix(pointed, dome, shape.y);
    float slope = mix(pointedSlope, domeSlope, shape.y);
    float height = spike.w, radius = more.y;
    float rise = height * slope / max(radius, 1e-5);  // dy / d(distance out)
    float3 across = t1 * param.x + t2 * param.y;
    float3 p = base + up * (height * h - 0.002) + across * (s * radius);
    float3 n = normalize(up - across * rise);

    // The ink hull swells sideways (and a little over the tip), never along
    // the normals: offset that far, the flare's tight bend would fold over
    // and ink the spike's face. The rim stays buried.
    float3 hull = extrude * (across + up * (0.6 * (1.0 - s)));

    VertexOut out;
    float4 world = U.model * float4(p + hull, 1.0);
    out.position = U.projection * world;
    out.normal = (U.model * float4(n, 0.0)).xyz;
    out.object = p;
    out.world = world.xyz;
    return out;
}

vertex VertexOut spike_vertex(uint vid [[vertex_id]],
                              uint iid [[instance_id]],
                              const device SpikeVertex *vertices [[buffer(0)]],
                              constant Uniforms &U [[buffer(1)]],
                              const device float4 *spikes [[buffer(4)]],
                              const device SurfaceVertex *surface [[buffer(6)]],
                              constant float4 &shape [[buffer(7)]]) {
    return spikeVertex(vid, iid, vertices, U, spikes, surface, shape, 0.0);
}

// Ink round each spike (Cel): its hull, pushed out along its normals.
vertex VertexOut spike_outline_vertex(uint vid [[vertex_id]],
                                      uint iid [[instance_id]],
                                      const device SpikeVertex *vertices [[buffer(0)]],
                                      constant Uniforms &U [[buffer(1)]],
                                      const device float4 *spikes [[buffer(4)]],
                                      const device SurfaceVertex *surface [[buffer(6)]],
                                      constant float4 &shape [[buffer(7)]]) {
    return spikeVertex(vid, iid, vertices, U, spikes, surface, shape, shape.z);
}

vertex VertexOut pin_outline_vertex(uint vid [[vertex_id]],
                                    uint iid [[instance_id]],
                                    const device PinVertex *vertices [[buffer(0)]],
                                    constant Uniforms &U [[buffer(1)]],
                                    constant float4 *pins [[buffer(5)]]) {
    return pinVertex(vid, iid, vertices, U, pins, U.outline.y);
}
"""#
