#include <metal_stdlib>
using namespace metal;

// Glass lens of the capture loupe: a port of the glass pass of arya3d/liquid-glass-webgpu
// ("Re-Creating Apple's Liquid Glass in WebGPU") for a circle, over the 8x frozen frame.
//  - the content bends toward the centre over a band at the rim (lookup = position * sin(bend)),
//    so it is stretched outward there, and is untouched deeper inside;
//  - red, green and blue bend slightly differently, strongest at the edge (dispersion);
//  - a two-tone rim: a dark hairline outside a light one, weighted by the brightness of what is
//    behind the loupe, the light one brighter toward the key light;
//  - `material` 0 -> 1 materializes the glass the way Liquid Glass does: the bending and the rim
//    grow in, while the magnified pixels are there from the first frame.

struct GlassUniforms {
    float2 cursorPx;       // cursor in image pixels, origin at the top left
    float pxPerViewPoint;  // image pixels per view point
    float radiusPoints;    // lens radius in points
    float zoom;            // magnification of the centre disc
    float glass;           // 1: the glass lens; 0: flat magnification with a thin border
    float material;        // 0: no glass yet (appearing); 1: fully materialized
    float lightness;       // 0: dark content behind the loupe; 1: light content
};

struct GlassVertex {
    float4 position [[position]];
    float2 uv;
};

vertex GlassVertex glassVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    GlassVertex out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

// Unit conversion from the demo: its units are canvas heights and its pill fills the canvas, so
// the short half-axis (0.5 units) is our radius R and 1 unit is 2 R. The demo's lens_refraction
// of 0.3 units is 0.6 R; here the band is 0.65 R (3 pt wider on the 120 pt loupe) and a little
// stronger. Constants are otherwise the demo's GLASS_LOOK.
constant float lensRefraction = 0.325;  // band depth in units
constant float flatTopPower = 0.30;     // the demo uses 0.25; larger bends more
constant float aryaDispersion = 0.008;
constant float2 keyLight = float2(0.3, -0.5);

fragment float4 glassFragment(GlassVertex in [[stage_in]],
                              texture2d<float> image [[texture(0)]],
                              constant GlassUniforms &u [[buffer(0)]]) {
    float2 q = in.uv * 2.0 - 1.0;
    float r = length(q);
    float pixelR = fwidth(r);
    constexpr sampler nearSampler(coord::pixel, address::clamp_to_edge, filter::nearest);
    float2 dir = q / max(r, 1e-4);
    float pxPerLensPoint = u.pxPerViewPoint / u.zoom;
    // Signed distance in canvas-height units: negative inside, 0.5 (r - 1).
    float sd = 0.5 * (r - 1.0);

    float2 offsetDir = dir * (r * u.radiusPoints) * pxPerLensPoint; // glass position, in image px
    float alpha = clamp((1.0 - r) / max(pixelR, 1e-4), 0.0, 1.0);

    if (u.glass < 0.5) {
        // Plain: the whole disc at 8x, and a border two device pixels wide in a neutral grey.
        float3 flat = image.sample(nearSampler, u.cursorPx + offsetDir).rgb;
        float border = clamp(1.0 + 0.5 * (r - 1.0) / pixelR, 0.0, 1.0);
        float3 plain = mix(flat, float3(0.55), border * 0.85);
        return float4(plain * alpha, alpha);
    }

    // lens_bend: a flat top, then a quarter turn toward the edge.
    float depth = clamp(-sd / lensRefraction, 0.0, 1.0);
    float bend = pow(depth, flatTopPower) * 1.57;
    // The demo's face-on value: its surface normal is almost flat at this size.
    float spread = aryaDispersion * (1.0 - 0.909);

    float2 position = offsetDir;
    float2 bentLookup = position * sin(bend);
    float2 channelOffset = bentLookup * spread;
    float2 redLookup = (position - channelOffset) * sin(bend * 0.98);
    float2 blueLookup = (position + channelOffset) * sin(bend * 1.02);
    // Materializing: every lookup starts unbent and moves to its bent place.
    float m = u.material;
    float3 refracted = float3(image.sample(nearSampler, u.cursorPx + mix(position, redLookup, m)).r,
                              image.sample(nearSampler, u.cursorPx + mix(position, bentLookup, m)).g,
                              image.sample(nearSampler, u.cursorPx + mix(position, blueLookup, m)).b);

    // The rim: e is the distance from the edge in device pixels. The dark hairline sits on the
    // outermost opaque pixels, the light one just inside it, both inside the coverage ramp so
    // neither is cancelled by the edge antialiasing. Over light content the dark line carries the
    // edge, over dark content the light one; both always show, so no background loses the rim.
    float e = (1.0 - r) / max(pixelR, 1e-4);
    float darkLine = clamp(1.0 - abs(e - 1.0), 0.0, 1.0);
    float lightLine = clamp(1.0 - abs(e - 2.5), 0.0, 1.0);
    float toLight = abs(dot(dir, normalize(keyLight)));
    float directional = 0.35 + 0.65 * toLight * toLight;
    float darkAlpha = mix(0.2, 0.45, u.lightness);
    float lightAlpha = mix(0.9, 0.35, u.lightness) * directional;
    float3 glass = mix(refracted, float3(0.0), darkLine * darkAlpha * m);
    glass = mix(glass, float3(1.0), lightLine * lightAlpha * m);
    return float4(clamp(glass, 0.0, 1.0) * alpha, alpha);
}

