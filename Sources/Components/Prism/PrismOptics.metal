#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// CertSigner optics: the certificate slab, its crystal lens and the signing dial in one shader.
// The approved reference is the WebGL shader of Line v10.3 (variants 2 and 5); the two must stay
// pixel-comparable (PrismOpticsTests renders the same states). Units are points, origin at the
// object's centre, y up.

namespace prism {

constant float kPi = 3.14159265;

struct Scene {
    float2 light;    // key light position in the unit disc, (0,0) = overhead
    int material;    // 0 obsidian, 1 pearl titanium, 2 clouded crystal
    float dark;      // 0 light room, 1 dark room
    float fraction;  // lit share of the 52 weekly marks
    float3 accent;   // colour of the leading mark, linear
    float pixel;     // size of one pixel in points
};

// MSL leaves smoothstep undefined for reversed edges; this one is defined both ways.
static float ramp(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3.0 - 2.0 * t); }
static float2 ramp(float2 a, float2 b, float2 x) { float2 t = saturate((x - a) / (b - a)); return t * t * (3.0 - 2.0 * t); }

static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}
static float fbm(float2 p) {
    float a = 0.5, s = 0.0; const float2x2 turn = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6));
    for (int i = 0; i < 4; i++) { s += a * noise(p); p = turn * p; a *= 0.5; }
    return s;
}

// Continuous-corner rounded box.
static float slab(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r, m = max(q, 0.0);
    return pow(pow(m.x, 2.6) + pow(m.y, 2.6), 1.0 / 2.6) + min(max(q.x, q.y), 0.0) - r;
}
static float2 slabNormal(float2 p, float2 b, float r) {
    float2 e = float2(0.4, 0);
    return normalize(float2(slab(p + e.xy, b, r) - slab(p - e.xy, b, r), slab(p + e.yx, b, r) - slab(p - e.yx, b, r)) + 1e-5);
}

// The studio every surface reflects: one large softbox, one narrow strip, a soft sky and a floor.
static float3 studio(float3 r, float rough, thread const Scene& s) {
    float2 e = r.xy / (1.0 + max(r.z, -0.8));
    float2 k = float2x2(float2(0.94, 0.34), float2(-0.34, 0.94)) * (e - (s.light * 0.46 + float2(0.02, 0.06)));
    float2 hs = float2(0.30, 0.17), box = ramp(hs + 0.02 + rough, hs - 0.02 - rough * 0.6, abs(k));
    float key = box.x * box.y;
    float strip = ramp(0.05 + rough * 0.6, 0.0, abs(e.x + 0.62 - s.light.x * 0.2)) * ramp(0.9, 0.2, abs(e.y));
    float sky = ramp(-0.5, 0.9, e.y);
    float3 room = mix(mix(float3(0.50, 0.47, 0.45), float3(0.92, 0.94, 1.0), sky),
                      mix(float3(0.018, 0.022, 0.035), float3(0.12, 0.15, 0.25), sky), s.dark);
    float3 lamp = mix(float3(1.0, 0.985, 0.96), float3(0.93, 0.96, 1.0), s.dark);
    return room * 0.62 + lamp * key * 2.7 + float3(0.75, 0.85, 1.0) * strip * mix(0.9, 0.75, s.dark);
}

// What is printed on the dial, in texels: 256 to the crystal's radius, y down, as the drawing has it.
constant float kTexels = 256.0;
static float segment(float2 p, float2 a, float2 b) {
    float2 v = b - a, w = p - a;
    return length(w - v * saturate(dot(w, v) / max(dot(v, v), 1e-6)));
}
// Lays a printed colour over what is there. `m` is colour and coverage, not premultiplied.
static void ink(thread float4& m, float3 color, float a) {
    float out = a + m.a * (1.0 - a);
    if (out > 1e-4) m = float4((color * a + m.rgb * m.a * (1.0 - a)) / out, out);
}
// Printed colours are named as they are seen: undo the tone map of the finished picture.
static float3 seen(float3 c) { return -log(1.0 - min(pow(max(c, 0.0), float3(2.2)), float3(0.985))) / 1.55; }

/// The instrument's scale: 60 marks in the four parts of a signing, or one arc per part when it is small.
struct Gauge {
    float share;     // measured share of the whole run
    float activity;  // real lines from the signer so far; only counts while it can't be measured
    float join;      // 0 four parts … 1 one ring
    float sweep;     // 0…1 the light that goes round once when the app is saved
    float jewel;     // 0…1 the sign that it is over
    int phase;       // 0 waiting, 1 running, 2 done, 3 stopped
    bool estimated, quiet, small;
    float3 accent, good, stop, line; // as they are seen
};

static float2 around(float share) { float a = share * 2.0 * kPi; return float2(sin(a), -cos(a)); }
/// Distance to the stretch from `x` to `y` of a ring; round at both ends.
static float ring(float2 uv, float at, float x, float y, float r) { return length(uv - around(clamp(at, x, y)) * r); }

static float4 gauge(float2 uv, float texel, thread const Gauge& g) {
    float4 m = float4(0);
    float r = length(uv), at = fract(atan2(uv.x, -uv.y) / (2.0 * kPi) + 1.0), w = 0.75 * texel;
    float3 faint = g.line; const float faintness = 0.20;
    const float4 from = float4(0.0, 0.30, 0.40, 0.85), to = float4(0.30, 0.40, 0.85, 1.0), counts = float4(18, 6, 27, 9);
    int part = at < 0.30 ? 0 : at < 0.40 ? 1 : at < 0.85 ? 2 : 3;
    float gap = 0.0105 * (1.0 - g.join), a = from[part] + gap * 0.5, b = to[part] - gap * 0.5;
    const float outer = 0.855 * kTexels, inner = 0.705 * kTexels, unlit = 0.765 * kTexels;
    if (g.small) {
        float rr = (outer + inner) * 0.5;
        ink(m, faint, faintness * ramp(w, -w, ring(uv, at, a, b, rr) - 11.0));
        float end = min(b, g.share);
        if (end > a) ink(m, g.phase == 3 && g.share < to[part] && g.share > from[part] ? g.stop : g.line, ramp(w, -w, ring(uv, at, a, end, rr) - 13.0));
        if (g.phase == 1 && g.estimated) {
            float f = 0.40 + gap * 0.5 + (0.45 - gap) * (fmod(g.activity, 27.0) + 0.5) / 27.0;
            ink(m, g.quiet ? g.line * 0.7 : g.accent, ramp(w, -w, length(uv - around(f) * rr) - 20.0));
        }
    } else if (r > inner - 24.0 && r < outer + 24.0) {
        float n = counts[part], j = clamp(floor((at - a) / (b - a) * n), 0.0, n - 1.0);
        float stands = a + (j + 0.5) / n * (b - a), share = from[part] + (j + 0.5) / n * (to[part] - from[part]);
        float2 d = around(stands);
        // Every mark is a sixtieth of the run. The first one that isn't lit is where the work is; the light
        // passes from one to the next as the share does, so it never jumps. `ahead`: marks from this one to the share.
        float ahead = (g.share - share) * 60.0;
        bool lit = ahead > 0.0, leads = !lit && ahead >= -1.0 - 1e-3;
        float3 color = faint; float alpha = faintness, from0 = unlit, width = 3.4, glow = 0.0;
        if (lit) {
            float fresh = g.phase == 1 && !g.estimated ? ramp(0.5, 0.15, ahead) : 0.0;
            color = mix(g.line, g.accent, fresh); alpha = 1.0; from0 = inner; width = mix(4.6, 5.2, fresh); glow = 10.0 * fresh;
        }
        if (g.phase == 1 && g.estimated && part == 2) {
            color = faint; alpha = faintness; from0 = unlit; width = 3.4; glow = 0.0;
            if (abs(j - fmod(g.activity, 27.0)) < 0.5) {
                from0 = inner; width = 5.2;
                if (g.quiet) { color = g.line; alpha = 0.55; } else { color = g.accent; alpha = 1.0; glow = 10.0; }
            }
        } else if (g.phase == 1 && leads && !g.estimated) {
            float k = ramp(-1.0, -0.65, ahead);
            color = mix(faint, g.accent, k); alpha = mix(faintness, 1.0, k); from0 = mix(unlit, inner, k); width = mix(3.4, 5.2, k); glow = 10.0 * k;
        }
        if (g.phase == 3 && leads) { color = g.stop; alpha = 1.0; from0 = inner; width = 5.4; glow = 8.0; }
        if (g.phase == 2 && g.sweep < 1.0) {
            // Once round: its tail has left the last mark when it ends.
            float behind = g.sweep * 1.15 - stands;
            if (behind >= 0.0 && behind < 0.14) { float k = 1.0 - behind / 0.14; color = mix(g.line, g.good, k); alpha = 1.0; from0 = inner; width = 4.6 + k * 1.2; glow = 12.0 * k; }
        }
        float away = segment(uv, d * from0, d * outer);
        if (glow > 0.01) ink(m, color, 0.75 * min(glow / 6.0, 1.0) * exp(-pow(max(away - width * 0.5, 0.0) / (glow * 0.55), 2.0)));
        ink(m, color, alpha * ramp(w, -w, away - width * 0.5));
    }
    if (g.jewel > 0.0 && g.phase >= 2) {
        float size = 0.082 * kTexels * (0.86 + 0.14 * g.jewel); float2 c = uv - float2(0, 0.565 * kTexels);
        float3 color = g.phase == 2 ? g.good : g.stop, sign = float3(0.043, 0.047, 0.051); float away = length(c) - size;
        ink(m, color, g.jewel * 0.6 * exp(-pow(max(away, 0.0) / 8.0, 2.0)));
        ink(m, color, g.jewel * ramp(w, -w, away));
        float stroke = g.phase == 2
            ? min(segment(c, float2(-0.42, 0.02) * size, float2(-0.10, 0.34) * size), segment(c, float2(-0.10, 0.34) * size, float2(0.45, -0.30) * size)) - size * 0.1
            : min(segment(c, float2(0, -0.42) * size, float2(0, 0.08) * size) - size * 0.1, length(c - float2(0, 0.38) * size) - size * 0.11);
        ink(m, sign, g.jewel * ramp(w, -w, stroke));
    }
    return m;
}

/// The figures under a certificate's crystal, and their absence in the instrument.
struct Printed {
    texture2d<half> image;
    float at(float2 uv) const { constexpr sampler smooth(filter::linear, address::clamp_to_zero); return float(image.sample(smooth, uv).a); }
};
struct Blank { float at(float2) const { return 0.0; } };

// Under the crystal: a brushed dial. On a certificate it carries one mark a week of validity and the days
// that are left; in the instrument, the marks of the run.
template <typename Figures>
static float3 dial(float2 q, float R, thread const Scene& s, thread const Gauge* g, thread const Figures& figures) {
    float r = length(q), t = atan2(q.x, q.y); float2 d = q / max(r, 0.001);
    float2 L = normalize(s.light + float2(0.001, 0.002)), across = float2(-L.y, L.x);
    float bow = pow(abs(dot(d, L)), 5.0) * 0.9 + pow(abs(dot(d, across)), 18.0) * 0.22;
    float grain = 0.86 + 0.28 * noise(float2(t * 210.0, r * 0.03));
    float3 base; float lit;
    if (s.material == 1) { base = mix(float3(0.42, 0.42, 0.43), float3(0.040, 0.041, 0.048), s.dark); lit = mix(1.15, 0.20, s.dark); }
    else if (s.material == 2) { base = mix(float3(0.60, 0.64, 0.68), float3(0.10, 0.115, 0.14), s.dark); lit = mix(0.28, 0.12, s.dark); }
    else { base = float3(0.012, 0.0135, 0.019); lit = 0.17; }
    float3 tint = s.material == 0 ? mix(float3(0.62, 0.74, 1.0), float3(1.0, 0.80, 0.66), 0.5 + 0.5 * dot(d, across)) : float3(1.0);
    float3 c = (base + tint * bow * grain * lit * ramp(0.0, 0.35, r / R)) * mix(0.55, 1.0, ramp(0.0, 0.62, r / R));
    if (g) {
        // A smoked dial, the same in every room, so the lit marks read; the floor under the icon is darker still.
        c *= 0.62 * (1.0 - 0.38 * ramp(R * 0.64, R * 0.58, r));
        float4 m = gauge(float2(q.x, -q.y) / R * kTexels, kTexels / R * s.pixel, *g);
        return mix(c, seen(m.rgb), m.a);
    }
    float3 ink = s.material == 0 ? float3(0.93, 0.92, 0.88) : mix(float3(0.03, 0.032, 0.04), float3(0.93, 0.93, 0.95), s.dark);
    c *= 1.0 - 0.58 * ramp(R * 0.735, R * 0.655, r);
    float2 uv = float2(q.x, -q.y) / (R * 2.0) + 0.5;
    if (all(uv > 0.0) && all(uv < 1.0)) c = mix(c, ink, figures.at(uv));
    const float n = 52.0; float a = fract(t / (2.0 * kPi) + 1.0) * n, i = floor(a), arc = (a - i - 0.5) * 2.0 * kPi / n * r;
    float on = step(i + 0.5, s.fraction * n), w = R * 0.0145, r0 = on > 0.5 ? R * 0.79 : R * 0.84, r1 = R * 0.885;
    float tick = ramp(w + 0.35, w - 0.35, abs(arc)) * ramp(r0 - 0.4, r0 + 0.4, r) * ramp(r1 + 0.4, r1 - 0.4, r);
    float lead = step(abs(i - (floor(s.fraction * n + 0.001) - 1.0)), 0.5) * step(0.001, s.fraction);
    c = mix(c, mix(mix(mix(c, ink, s.material == 0 ? 0.16 : 0.2), ink, on), s.accent * 1.5, lead), tick);
    return c + s.accent * lead * exp(-pow(abs(arc) / (R * 0.05), 2.0)) * exp(-pow((r - R * 0.845) / (R * 0.04), 2.0)) * 0.35;
}

static float3 domeNormal(float2 dir, float x) { return normalize(float3(dir * (pow(x, 3.2) * 1.15 + x * 0.10), 1.0)); }

/// With a gauge it is the instrument (a crystal alone), otherwise a certificate. `over` is the second pass of
/// the instrument: only what the glass reflects, which belongs over the icon that lies under it.
template <typename Figures>
static float4 render(float2 p, float2 size, float radius, float R, float2 lensCenter, int shape, bool plain, bool over, float dither,
                     thread const Scene& s, thread const Gauge* g, thread const Figures& figures) {
    float scale = 1.0 / s.pixel;
    float3 V = normalize(float3(-p * 0.0019, 1.0));
    float2 b = size * 0.5; float dS = slab(p, b, radius), t = -dS;
    float2 q = p - lensCenter; float rl = length(q); float2 dir = q / max(rl, 0.001);
    float bz = R * (g ? 0.10 : 0.095), alpha = 1.0; bool lens = shape != 2; float3 c = float3(0);

    // Every part is worked out only where it shows: most of a card has no lens over it, and the dial
    // is by far the dearest part. The edges overlap by their own antialiasing, so no pixel differs.
    float covered = lens ? saturate(0.5 - (rl - (R + bz)) * scale) : 0.0;
    if (shape == 1 ? covered <= 0.0 : dS * scale >= 0.5) return float4(0);

    // Slab face. Under the lens only the crystal still needs it, for how clear it is there.
    if (shape != 1 && (covered < 1.0 || s.material == 2)) {
        alpha = saturate(0.5 - dS * scale);
        float2 gE = slabNormal(p, b, radius);
        float cham = 1.0 - ramp(2.6, 3.9, t), lip = ramp(3.6, 4.4, t) * (1.0 - ramp(4.6, 6.6, t));
        float2 nxy = p / b * float2(0.085, 0.075) + gE * (cham * 0.78 + lip * 0.16);
        float brush = 0.0;
        if (s.material == 1) {
            brush = noise(float2(p.x * 0.035, p.y * 3.1)) * 0.6 + noise(float2(p.x * 0.09 + 9.0, p.y * 7.0)) * 0.4 - 0.5;
            nxy.y += brush * 0.10 * (1.0 - cham);
        }
        float3 N = normalize(float3(nxy, 1.0)), r = reflect(-V, N);
        float F = pow(1.0 - max(dot(N, V), 0.0), 5.0);
        if (s.material == 0) {
            // Smoked volcanic glass: flow bands deep inside, visible only where the light reaches them.
            float2 dp = p - s.light * 16.0 + V.xy * 40.0, far = p - s.light * float2(b.x * 0.9, b.y * 1.1);
            float band = dot(dp, float2(0.0105, 0.0185)) + fbm(dp * 0.011 + 3.0) * 2.4 + fbm(dp * 0.03) * 0.5;
            float reach = exp(-dot(far, far) / (b.x * b.x * 0.62));
            float lay = pow(0.5 + 0.5 * sin(band * 7.0), 2.0) * 0.8 + 0.2;
            float3 sheen = mix(float3(0.95, 0.62, 0.34), float3(0.30, 0.52, 1.0), ramp(0.15, 0.85, fbm(dp * 0.008 + 1.7) + dot(dp, float2(-0.0016, -0.0022))));
            float calm = mix(0.16, 1.0, ramp(-70.0, 50.0, p.x)); // reflections stay off the engraved text, whatever the light does
            c = float3(0.0022, 0.0026, 0.0042) + sheen * lay * reach * 0.024 * calm * (1.0 - cham);
            float3 e = studio(r, 0.05, s);
            c += max(e - 0.32 * (1.0 - s.dark), 0.0) * 0.026 * calm * (1.0 - cham) + e * (0.8 * F) * mix(calm, 1.0, cham)
                + (max(e - 0.18, 0.0) * 0.34 + mix(float3(0.05), float3(0.075, 0.085, 0.12), s.dark)) * cham * ramp(-0.9, 1.0, gE.y * 0.8 + gE.x * 0.35);
        } else if (s.material == 1) {
            float3 e = studio(r, 0.16, s) * 0.55 + studio(normalize(r + float3(0.0, 0.10, 0.0)), 0.26, s) * 0.45;
            float3 metal = mix(float3(0.72, 0.71, 0.695), float3(0.20, 0.20, 0.215), s.dark);
            float3 pearl = mix(float3(1.0), mix(float3(1.035, 1.0, 0.955), float3(0.965, 0.99, 1.04), ramp(-0.35, 0.35, dot(r.xy, float2(0.6, 0.9)))), 0.22);
            c = metal * (e * 0.50 + mix(0.40, 0.30, s.dark)) * pearl * (1.0 + brush * 0.09);
            c += studio(r, 0.03, s) * cham * mix(0.20, 0.16, s.dark);
            c *= 1.0 + cham * 0.42 * (gE.y * 0.8 + gE.x * 0.35);
            c *= mix(1.0, mix(0.50, 1.0, ramp(-90.0, 60.0, p.x)), s.dark * (1.0 - cham));
            if (s.dark > 0.5) c *= mix(1.0, 0.46, 1.0 - cham * 0.7); // so white type reads
        } else {
            float cloud = fbm(p * 0.020 + 7.0) * 0.6 + fbm(p * 0.06) * 0.4;
            float3 milk = mix(mix(float3(0.60, 0.66, 0.70), float3(0.80, 0.83, 0.85), cloud),
                              mix(float3(0.040, 0.048, 0.062), float3(0.092, 0.104, 0.126), cloud), s.dark);
            c = milk + studio(r, 0.05, s) * (0.05 + cham * 0.20) * mix(1.0, 0.8, s.dark);
            c *= 1.0 + cham * 0.55 * (gE.y * 0.8 + gE.x * 0.35);
            alpha *= plain ? 1.0 : mix(0.62, 0.80, cloud) + 0.2 * cham;
        }
        // Contact shadow of the bezel, offset away from the light.
        if (lens) c *= 1.0 - 0.55 * exp(-max(length(q + s.light * 5.0) - (R + bz), 0.0) * 0.20) * (s.material == 0 ? 0.8 : 0.55);
    }

    if (covered > 0.0) {
        if (shape == 1) alpha = covered;
        float inGlass = saturate(0.5 - (rl - R) * scale);
        if (over && inGlass <= 0.0) return float4(0);
        float2 L = normalize(s.light + float2(0.001, 0.002));
        float3 cl = float3(0);
        // Bezel: turned metal with two chamfers.
        if (inGlass < 1.0) {
            float u = saturate((rl - R) / bz), tilt = ramp(0.62, 1.0, u) * 0.95 - ramp(0.40, 0.0, u) * 0.95;
            float turn = (noise(float2(rl * 9.0, 1.0)) - 0.5) * 0.10;
            float3 rb = reflect(-V, normalize(float3(dir * (tilt + turn) + p * 0.0004, 1.0)));
            float con = pow(abs(dot(dir, L)), 6.0) * 0.55 + pow(abs(dot(dir, float2(-L.y, L.x))), 14.0) * 0.20;
            float3 mb = s.material == 0 ? float3(0.30, 0.31, 0.335) : s.material == 1 ? mix(float3(0.80, 0.79, 0.775), float3(0.36, 0.36, 0.38), s.dark)
                                                                                      : mix(float3(0.62, 0.66, 0.70), float3(0.22, 0.24, 0.27), s.dark);
            cl = mb * (studio(rb, 0.05, s) * 0.62 + con * 1.1 + 0.03) * mix(0.55, 1.0, ramp(0.0, 0.10, u)) * mix(0.45, 1.0, ramp(1.0, 0.93, u));
        }
        // Crystal: a domed lens over the dial, refracting with slight dispersion.
        if (inGlass > 0.0) {
            float x = saturate(rl / R), depth = R * 0.20;
            float3 Ng = domeNormal(dir, x), col = float3(0);
            float3 refl = plain ? float3(0) : studio(reflect(-V, Ng), 0.008, s) * (0.045 + 0.75 * pow(1.0 - Ng.z, 2.4)) * (g ? mix(0.55, 0.72, s.dark) : 1.0);
            // The figures sit in a quiet pool: the reflection dims over them.
            refl *= 1.0 - ramp(1.25, 0.70, x / 0.62) * (g ? 0.82 : 0.60);
            if (over) {
                float a = saturate(max(refl.r, max(refl.g, refl.b)) * 1.1 + 0.45 * ramp(0.86, 1.0, x)) * inGlass * 0.9;
                return float4(pow(1.0 - exp(-refl * 1.55), float3(1.0 / 2.2)) * inGlass, a);
            }
            if (plain) { col = dial(q, R, s, g, figures); }
            else {
                for (int i = 0; i < 3; i++) {
                    float3 rf = refract(-V, Ng, 1.0 / (1.47 + float(i) * 0.028));
                    col[i] = dial(q + rf.xy / max(-rf.z, 0.2) * depth, R, s, g, figures)[i];
                }
            }
            col *= 1.0 - 0.75 * ramp(g ? 0.93 : 0.80, 1.0, x); // wall of the well
            float ca = ramp(R * 0.62, 0.0, length(q + L * R * 0.60)) * ramp(0.40, 0.95, x);
            col += mix(float3(1.0, 0.86, 0.68), float3(0.62, 0.82, 1.0), ramp(0.7, 0.97, x)) * ca * (s.material == 0 ? 0.16 : 0.20);
            if (s.material == 2) col = mix(col, mix(float3(0.66, 0.70, 0.73), float3(0.10, 0.115, 0.135), s.dark), 0.45);
            cl = mix(cl, g ? col : col + refl, inGlass);
        }
        c = shape == 1 ? cl : mix(c, cl, covered);
    }
    c = pow(1.0 - exp(-c * 1.55), float3(1.0 / 2.2)) + (dither - 0.5) / 180.0;
    return float4(saturate(c) * alpha, alpha);
}

} // namespace prism

static float2 centred(float2 position, float2 size, float unit) {
    position /= unit;
    return float2(position.x - size.x * 0.5, size.y * 0.5 - position.y);
}

/// `figures`: the days that are left, drawn for the lens's diameter; only its coverage is read.
[[ stitchable ]] half4 prismCertificate(float2 position, half4 color, float2 size, float scale, float unit, float2 light, float material, float dark,
                                        float fraction, float3 accent, float lens, float2 lensCenter, float radius, float plain,
                                        texture2d<half> figures) {
    prism::Scene s { light, int(material + 0.5), dark, fraction, accent, 1.0f / scale };
    prism::Printed printed { figures };
    return half4(prism::render(centred(position, size, unit), size, radius, lens, lensCenter, 0, plain > 0.5, false,
                               prism::hash(floor(position / unit * scale)), s, nullptr, printed));
}

/// How much of a light room's brightness the instrument takes: 1 none, 0 all of it.
constant float kInstrumentLightRoom = 0.80;

/// `run`: share, lines from the signer, joined, completion light. `sign`: phase, flags (1 estimated, 2 quiet, 4 small), jewel.
[[ stitchable ]] half4 prismInstrument(float2 position, half4 color, float2 size, float scale, float unit, float2 light, float dark,
                                       float lens, float4 run, float3 sign, float3 accent, float3 good, float3 stop, float3 line,
                                       float plain, float over) {
    // One object in two rooms: a light one shows in its rim and its glass, never in the dial or the marks.
    prism::Scene s { light, 0, mix(kInstrumentLightRoom, 1.0f, dark), 1.0f, float3(0), 1.0f / scale };
    int flags = int(sign.y + 0.5);
    prism::Gauge g { run.x, run.y, run.z, run.w, sign.z, int(sign.x + 0.5), (flags & 1) != 0, (flags & 2) != 0, (flags & 4) != 0, accent, good, stop, line };
    prism::Blank blank;
    return half4(prism::render(centred(position, size, unit), size, 28.0, lens, float2(0), 1, plain > 0.5, over > 0.5,
                               prism::hash(floor(position / unit * scale)), s, &g, blank));
}
