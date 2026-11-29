#include <metal_stdlib>
using namespace metal;

// Glass lens of the capture loupe: a port of the glass pass of arya3d/liquid-glass-webgpu
// ("Re-Creating Apple's Liquid Glass in WebGPU") for a circle, over the 8x frozen frame.
//  - the content bends toward the centre over a band at the rim (lookup = position * sin(bend)),
//    so it is stretched outward there, and is untouched deeper inside;
//  - red, green and blue bend slightly differently, strongest at the edge (dispersion);
//  - a hairline rim, an edge light with Fresnel, a specular on the ring and a rim term.

struct GlassUniforms {
    float2 cursorPx;       // cursor in image pixels, origin at the top left
    float pxPerViewPoint;  // image pixels per view point
    float radiusPoints;    // lens radius in points
    float zoom;            // magnification of the centre disc
    float glass;           // 1: the glass lens; 0: flat magnification with a thin border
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
constant float aryaF0 = 0.04;
constant float aryaDispersion = 0.008;
constant float aryaFresnel = 0.3;
constant float aryaEdgeHighlight = 2.0;
constant float aryaSpecPower = 32.0;
constant float aryaRimStrength = 0.15;
constant float specularOnRing = 0.5;
constant float rimPower = 3.0;
constant float3 keyLight = float3(0.3, -0.5, 1.0);
constant float faceOnSpreadCut = 0.909;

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

    float coverage = clamp(-sd * 64.0, 0.0, 1.0);                  // -sd / sharp * 32

    float2 offsetDir = dir * (r * u.radiusPoints) * pxPerLensPoint; // glass position, in image px
    float alpha = clamp((1.0 - r) / max(pixelR, 1e-4), 0.0, 1.0);

    if (u.glass < 0.5) {
        // Plain: the whole disc at 8x, and a border two device pixels wide in a neutral grey.
        float3 flat = image.sample(nearSampler, u.cursorPx + offsetDir).rgb;
        float border = clamp(1.0 + 0.5 * (r - 1.0) / pixelR, 0.0, 1.0);
        float3 plain = mix(flat, float3(0.55), border * 0.85);
        return float4(plain * alpha, alpha);
    }

    // Surface normal from the distance gradient with the demo's 0.001 probe.
    float3 normal = normalize(float3(0.002 * dir, 1.0));
    float facing = max(normal.z, 0.0);
    float grazing = 1.0 - facing;
    float fresnel = aryaF0 + (1.0 - aryaF0) * pow(grazing, 5.0);

    // lens_bend: a flat top, then a quarter turn toward the edge.
    float depth = clamp(-sd / lensRefraction, 0.0, 1.0);
    float bend = pow(depth, flatTopPower) * 1.57;
    float spread = aryaDispersion * (1.0 - facing * faceOnSpreadCut);

    float2 position = offsetDir;
    float2 bentLookup = position * sin(bend);
    float2 channelOffset = bentLookup * spread;
    float2 redLookup = (position - channelOffset) * sin(bend * 0.98);
    float2 blueLookup = (position + channelOffset) * sin(bend * 1.02);
    float3 refracted = float3(image.sample(nearSampler, u.cursorPx + redLookup).r,
                              image.sample(nearSampler, u.cursorPx + bentLookup).g,
                              image.sample(nearSampler, u.cursorPx + blueLookup).b);

    // edge_ring: the demo's ring is (mask grown by one canvas pixel) - mask, whose width and
    // strength scale with its canvas height (1/32 of it wide at 32 / height strong). On our
    // 240 px canvas that would be a 3.7 pt band, so the same ring is built from our own pixel:
    // a hairline one device pixel wide inside the edge, peaking at the edge.
    float onePixel = 0.5 * pixelR;                                  // our pixel, in units
    float ring = clamp(1.0 + sd / onePixel, 0.0, 1.0);
    float edgeLight = ring * (1.0 + fresnel * aryaEdgeHighlight);
    float3 halfway = normalize(normalize(keyLight) + float3(0.0, 0.0, 1.0));
    float shine = pow(max(dot(normal, halfway), 0.0), aryaSpecPower) * ring * specularOnRing;
    float rim = pow(1.0 - facing, rimPower) * coverage * aryaRimStrength;

    float3 lit = refracted + edgeLight + shine + rim;
    float3 glass = lit * (1.0 + fresnel * aryaFresnel);
    // The demo fades over 1/16 R into the page behind; here the edge is one pixel of coverage
    // so no shadow shows through as a dark ring.
    return float4(clamp(glass, 0.0, 1.0) * alpha, alpha);
}

