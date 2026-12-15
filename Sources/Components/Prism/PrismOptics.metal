#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// CertSigner optics: the certificate slab, its crystal lens and the signing dial in one shader.
// The approved reference is the round 8 WebGL shader; the two must stay pixel-comparable
// (PrismOpticsTests renders the same states). Units are points, origin at the object's centre, y up.

namespace prism {

constant float kPi = 3.14159265;

struct Scene {
    float2 light;    // key light position in the unit disc, (0,0) = overhead
    int material;    // 0 obsidian, 1 pearl titanium, 2 clouded crystal
    float dark;      // 0 light room, 1 dark room
    float fraction;  // lit share of the dial
    float3 accent;   // colour of the leading tick
    float engraving; // 1, or 0 under Increase Contrast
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

// Guilloche: two woven families of wavy rings. `width` is the change of radius across one pixel
// (analytic, because screen-space derivatives belong to fragment functions only).
static float rosette(float2 q, float pitch, float width) {
    float r = length(q), t = atan2(q.y, q.x), w = pitch * 0.95;
    float a = abs(fract((r + w * sin(t * 30.0)) / pitch) - 0.5), b = abs(fract((r - w * sin(t * 30.0)) / pitch) - 0.5);
    float f = max(width / pitch, 0.0001), line = 0.036;
    return max(1.0 - ramp(line, line + f * 1.6, a), 1.0 - ramp(line, line + f * 1.6, b));
}

// Under the crystal: a sunburst dial, the engraved rosette, 60 ticks with the remaining ones lit.
static float3 dial(float2 q, float R, float slope, thread const Scene& s) {
    float r = length(q), t = atan2(q.x, q.y); float2 d = q / max(r, 0.001);
    float2 L = normalize(s.light + float2(0.001, 0.002)), across = float2(-L.y, L.x);
    float bow = pow(abs(dot(d, L)), 5.0) * 0.9 + pow(abs(dot(d, across)), 18.0) * 0.22;
    float grain = 0.86 + 0.28 * noise(float2(t * 210.0, r * 0.03));
    float3 base; float lit;
    if (s.material == 1) { base = mix(float3(0.42, 0.42, 0.43), float3(0.040, 0.041, 0.048), s.dark); lit = mix(1.15, 0.20, s.dark); }
    else if (s.material == 2) { base = mix(float3(0.60, 0.64, 0.68), float3(0.10, 0.115, 0.14), s.dark); lit = mix(0.28, 0.12, s.dark); }
    else { base = float3(0.012, 0.0135, 0.019); lit = 0.17; }
    float3 tint = s.material == 0 ? mix(float3(0.62, 0.74, 1.0), float3(1.0, 0.80, 0.66), 0.5 + 0.5 * dot(d, across)) : float3(1.0);
    float3 c = base + tint * bow * grain * lit * ramp(0.0, 0.35, r / R);
    float g = rosette(q, R * 0.075, slope * (abs(d.x) + abs(d.y)) * s.pixel) * s.engraving;
    c *= 1.0 + (s.material == 0 ? 1.5 : (s.material == 1 ? -0.16 : 0.10)) * g * ramp(R * 0.72, R * 0.66, r) * ramp(R * 0.42, R * 0.60, r);
    c *= mix(0.55, 1.0, ramp(0.0, 0.62, r / R));
    // Chapter ring.
    float n = 60.0, a = fract(t / (2.0 * kPi) + 1.0) * n, i = floor(a), arc = (a - i - 0.5) * 2.0 * kPi / n * r;
    bool five = fmod(i, 5.0) < 0.5;
    float w = five ? R * 0.016 : R * 0.0105, r0 = five ? R * 0.745 : R * 0.79, r1 = R * 0.865;
    float tick = ramp(w + 0.35, w - 0.35, abs(arc)) * ramp(r0 - 0.4, r0 + 0.4, r) * ramp(r1 + 0.4, r1 - 0.4, r);
    float on = step(i + 0.5, s.fraction * n);
    float lead = step(abs(i - (floor(s.fraction * n + 0.001) - 1.0)), 0.5) * step(0.001, s.fraction);
    float3 ink = s.material == 0 ? float3(0.93, 0.92, 0.88) : mix(float3(0.03, 0.032, 0.04), float3(0.93, 0.93, 0.95), s.dark);
    float3 tc = mix(mix(mix(c, ink, s.material == 0 ? 0.16 : 0.2), ink, on), s.accent * 1.5, lead);
    c = mix(c, tc, tick);
    return c + s.accent * lead * exp(-pow(abs(arc) / (R * 0.05), 2.0)) * exp(-pow((r - R * 0.82) / (R * 0.09), 2.0)) * 0.35;
}

static float3 domeNormal(float2 dir, float x) { return normalize(float3(dir * (pow(x, 3.2) * 1.15 + x * 0.10), 1.0)); }

// Where a ray entering the dome at radius `rl` lands on the dial (seen straight on).
static float landing(float rl, float R, float depth) {
    float3 f = refract(float3(0, 0, -1), domeNormal(float2(1, 0), saturate(rl / R)), 1.0 / 1.498);
    return abs(rl + f.x / max(-f.z, 0.2) * depth);
}

static float4 render(float2 p, float2 size, float radius, float R, float2 lensCenter, int shape, bool plain, float dither,
                     thread const Scene& s) {
    float scale = 1.0 / s.pixel;
    float3 V = normalize(float3(-p * 0.0019, 1.0));
    float2 b = size * 0.5; float dS = slab(p, b, radius), t = -dS;
    float2 q = p - lensCenter; float rl = length(q); float2 dir = q / max(rl, 0.001);
    float bz = R * 0.115, alpha = 1.0; bool lens = shape != 2; float3 c = float3(0);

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
        float eng = 0.0;
        if (lens) {
            float fade = ramp(R + bz + 5.0, R + bz + 13.0, rl) * (1.0 - ramp(R + 26.0, R + 150.0, rl)) * (1.0 - cham) * ramp(4.0, 12.0, t);
            float g = rosette(q, 7.4, (abs(dir.x) + abs(dir.y)) * s.pixel) * s.engraving;
            eng = g * fade; nxy += dir * g * fade * 0.05;
        }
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
            float3 e = studio(r, 0.05, s), lum = float3(dot(e, float3(0.33)));
            c += max(e - 0.32 * (1.0 - s.dark), 0.0) * 0.026 * calm * (1.0 - cham) + e * (0.8 * F) * mix(calm, 1.0, cham)
                + (max(e - 0.18, 0.0) * 0.34 + mix(float3(0.05), float3(0.075, 0.085, 0.12), s.dark)) * cham * ramp(-0.9, 1.0, gE.y * 0.8 + gE.x * 0.35);
            c += eng * calm * (1.0 - cham) * (0.009 + 0.066 * ramp(0.0, 1.4, lum.x));
        } else if (s.material == 1) {
            float3 e = studio(r, 0.16, s) * 0.55 + studio(normalize(r + float3(0.0, 0.10, 0.0)), 0.26, s) * 0.45;
            float3 metal = mix(float3(0.72, 0.71, 0.695), float3(0.20, 0.20, 0.215), s.dark);
            float3 pearl = mix(float3(1.0), mix(float3(1.035, 1.0, 0.955), float3(0.965, 0.99, 1.04), ramp(-0.35, 0.35, dot(r.xy, float2(0.6, 0.9)))), 0.22);
            c = metal * (e * 0.50 + mix(0.40, 0.30, s.dark)) * pearl * (1.0 + brush * 0.09);
            c += studio(r, 0.03, s) * cham * mix(0.20, 0.16, s.dark);
            c *= (1.0 - 0.15 * eng) * (1.0 + cham * 0.42 * (gE.y * 0.8 + gE.x * 0.35));
            c *= mix(1.0, mix(0.50, 1.0, ramp(-90.0, 60.0, p.x)), s.dark * (1.0 - cham));
        } else {
            float cloud = fbm(p * 0.020 + 7.0) * 0.6 + fbm(p * 0.06) * 0.4;
            float3 milk = mix(mix(float3(0.60, 0.66, 0.70), float3(0.80, 0.83, 0.85), cloud),
                              mix(float3(0.040, 0.048, 0.062), float3(0.092, 0.104, 0.126), cloud), s.dark);
            c = milk + studio(r, 0.05, s) * (0.05 + cham * 0.20) * mix(1.0, 0.8, s.dark);
            c *= 1.0 + cham * 0.55 * (gE.y * 0.8 + gE.x * 0.35) - 0.10 * eng;
            alpha *= plain ? 1.0 : mix(0.62, 0.80, cloud) + 0.2 * cham;
        }
        // Contact shadow of the bezel, offset away from the light.
        if (lens) c *= 1.0 - 0.55 * exp(-max(length(q + s.light * 5.0) - (R + bz), 0.0) * 0.20) * (s.material == 0 ? 0.8 : 0.55);
    }

    if (covered > 0.0) {
        if (shape == 1) alpha = covered;
        float inGlass = saturate(0.5 - (rl - R) * scale);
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
            float3 Ng = domeNormal(dir, x), col;
            if (plain) { col = dial(q, R, 1.0, s); }
            else {
                float slope = abs(landing(rl + 0.5, R, depth) - landing(rl - 0.5, R, depth));
                for (int i = 0; i < 3; i++) {
                    float3 rf = refract(-V, Ng, 1.0 / (1.47 + float(i) * 0.028));
                    col[i] = dial(q + rf.xy / max(-rf.z, 0.2) * depth, R, slope, s)[i];
                }
            }
            col *= 1.0 - 0.75 * ramp(0.80, 1.0, x); // wall of the well
            float ca = ramp(R * 0.62, 0.0, length(q + L * R * 0.60)) * ramp(0.40, 0.95, x);
            col += mix(float3(1.0, 0.86, 0.68), float3(0.62, 0.82, 1.0), ramp(0.7, 0.97, x)) * ca * (s.material == 0 ? 0.16 : 0.20);
            float3 refl = plain ? float3(0) : studio(reflect(-V, Ng), 0.008, s) * (0.045 + 0.75 * pow(1.0 - Ng.z, 2.4));
            // The figures sit in a quiet pool: dial and reflection both dim behind them.
            if (shape == 0 && s.material != 2 && (s.material == 0 || s.dark > 0.5)) {
                float m = ramp(1.35, 0.80, length(q / float2(R * 0.64, R * 0.50)));
                col *= 1.0 - m * (s.material == 0 ? 0.60 : 0.62); refl *= 1.0 - m * 0.72;
            }
            if (s.material == 2) col = mix(col, mix(float3(0.66, 0.70, 0.73), float3(0.10, 0.115, 0.135), s.dark), 0.45);
            cl = mix(cl, col + refl, inGlass);
        }
        c = shape == 1 ? cl : mix(c, cl, covered);
    }
    c = pow(1.0 - exp(-c * 1.55), float3(1.0 / 2.2)) + (dither - 0.5) / 180.0;
    return float4(saturate(c) * alpha, alpha);
}

} // namespace prism

[[ stitchable ]] half4 prismOptics(float2 position, half4 color, float2 size, float scale, float unit, float2 light, float material, float dark,
                                   float fraction, float3 accent, float lens, float2 lensCenter, float shape,
                                   float radius, float engraving, float plain) {
    prism::Scene s { light, int(material + 0.5), dark, fraction, accent, engraving, 1.0f / scale };
    position /= unit;
    float2 p = float2(position.x - size.x * 0.5, size.y * 0.5 - position.y);
    return half4(prism::render(p, size, radius, lens, lensCenter, int(shape + 0.5), plain > 0.5,
                               prism::hash(floor(position * scale)), s));
}
