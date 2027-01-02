#include <metal_stdlib>
using namespace metal;

// Everything on the bench is one shape: a slab with round corners and a soft edge. Equally long on all sides it is a ball,
// long and thin a rail, flat a page.

struct Look {
    float4x4 view;
    float4x4 light;
    float3 sun;
    float shade;
    float2 texel;
    float2 rest;
};

struct Slab {
    float4 middle;   // where it is; w: how round its corners are
    float4 half_;    // half of its size; w: how soft its edge is
    float4 turn;     // a quaternion
    float4 colour;   // linear, not multiplied by its opacity
};

struct Corner {
    float4 way;      // the way out, flat (x, z); how far out and how far up on the soft edge
    float4 side;     // which corner (x, z), top or bottom, and whether it is the middle of the face
};

struct Seen {
    float4 place [[position]];
    float3 out;
    float3 lit;
    float4 colour [[flat]];
};

static float3 turned(float4 q, float3 v) { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

static float3 place(Corner corner, Slab slab) {
    float round = slab.middle.w, soft = slab.half_.w;
    float2 flat = corner.side.w > 0.5 ? float2(0) : corner.side.xy * (slab.half_.xz - round) + corner.way.xy * (round - soft + soft * corner.way.z);
    return slab.middle.xyz + turned(slab.turn, float3(flat.x, corner.side.z * (slab.half_.y - soft) + soft * corner.way.w, flat.y));
}

vertex float4 shadowVertex(uint v [[vertex_id]], uint i [[instance_id]], const device Corner *corners [[buffer(0)]], const device Slab *slabs [[buffer(1)]], constant Look &look [[buffer(2)]]) {
    return look.light * float4(place(corners[v], slabs[i]), 1);
}

vertex Seen slabVertex(uint v [[vertex_id]], uint i [[instance_id]], const device Corner *corners [[buffer(0)]], const device Slab *slabs [[buffer(1)]], constant Look &look [[buffer(2)]]) {
    float3 at = place(corners[v], slabs[i]);
    Seen seen;
    seen.place = look.view * float4(at, 1);
    seen.out = turned(slabs[i].turn, float3(corners[v].way.x * corners[v].way.z, corners[v].way.w, corners[v].way.y * corners[v].way.z));
    float4 lit = look.light * float4(at + seen.out * 0.8, 1);
    seen.lit = float3(lit.x * 0.5 + 0.5, 0.5 - lit.y * 0.5, lit.z);
    seen.colour = slabs[i].colour;
    return seen;
}

/// How much of the light gets there, over a disc of places around it.
static float light(float3 lit, depth2d<float> map, float2 texel, float wide, float2 pixel) {
    constexpr sampler near(coord::normalized, address::clamp_to_edge, filter::linear, compare_func::less_equal);
    // Turned a little differently at each pixel, so that the edge is soft and not in steps.
    float angle = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715)))) * 6.2831853, sum = 0;
    for (int n = 0; n < 12; n++) {
        float far = sqrt((n + 0.5) / 12.0) * wide, way = angle + n * 2.3999632;
        sum += map.sample_compare(near, lit.xy + float2(cos(way), sin(way)) * far * texel, lit.z - 0.0015);
    }
    return sum / 12;
}

static float3 shown(float3 linear) { return select(1.055 * pow(max(linear, 0.0031308), 1 / 2.4) - 0.055, linear * 12.92, linear <= 0.0031308); }

fragment float4 slabFragment(Seen seen [[stage_in]], constant Look &look [[buffer(2)]], depth2d<float> map [[texture(0)]]) {
    float3 out = normalize(seen.out);
    // Chalk and not plastic: nothing shines. What lies flat has its own colour, and the sides are darker by where they look.
    float toSun = saturate(dot(out, look.sun) / look.sun.y), sky = 0.5 + 0.5 * out.y;
    float open = mix(0.62, 1.0, light(seen.lit, map, look.texel, 5, seen.place.xy));
    float bright = mix(0.55, 1.0, sky) * 0.5 + toSun * 0.5 * open;
    return float4(shown(seen.colour.rgb * min(bright, 1.0)), 1) * seen.colour.a;
}

struct Ground {
    float4 place [[position]];
    float3 lit;
    float2 at;
};

vertex Ground groundVertex(uint v [[vertex_id]], constant Look &look [[buffer(2)]]) {
    float2 corner = float2(v & 1, v >> 1) * 2 - 1;
    float3 at = float3(corner.x * 220, 0, corner.y * 160);
    float4 lit = look.light * float4(at, 1);
    return { look.view * float4(at, 1), float3(lit.x * 0.5 + 0.5, 0.5 - lit.y * 0.5, lit.z), corner };
}

/// The page itself is the ground: of it only the shadow is drawn.
fragment float4 groundFragment(Ground ground [[stage_in]], constant Look &look [[buffer(2)]], depth2d<float> map [[texture(0)]]) {
    float near = 1 - light(ground.lit, map, look.texel, 7, ground.place.xy), wide = 1 - light(ground.lit, map, look.texel, 26, ground.place.yx);
    return float4(0, 0, 0, (near * 0.45 + wide * 0.55) * look.shade);
}
