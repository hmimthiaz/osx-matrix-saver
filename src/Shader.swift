import simd

// Must match the Uniforms struct in the shader below. One unit of distance is one column width.
struct Uniforms {
    var camera: simd_float4x4
    var trail: SIMD3<Float>
    var depth: Float         // how far the camera can see
    var halfWidth: Float     // columns stand this far to each side of the view
    var halfHeight: Float    // and reach this far up and down
    var sideways: Float      // how far the camera has drifted to the right
    var facing: SIMD2<Float> // sine and cosine of the camera's yaw
    var travel: Float        // progress through the current lap, 0 to 1
    var time: Float
    var fallen: Float        // how long the rain has been falling, at normal speed
    var fade: Float
    var takeover: SIMD4<Float>   // Smith's reach: centre (x and z from the camera), radius, strength
    var structure: SIMD3<Float>  // where the structure begins, from the camera; its height also moves the rain
    var gap: SIMD2<Float>        // open rain is left out between these distances ahead
    var clearWidth: Float        // and this far to each side of the path
    var lap: UInt32          // how many times the camera has flown the full depth
    var columns: UInt32      // the most there can be; the shader leaves some out
    var repeats: UInt32      // how often one drop can come up in the height of the view
    var seed: UInt32
    var glyphs: UInt32
}

// Must match the Surprise struct in the shader below.
struct SurpriseUniforms {
    var centre: SIMD3<Float>
    var axis: SIMD3<Float>
    var push: SIMD3<Float>
    var age: Float
    var fuse: Float
    var spin: Float
    var force: Float
    var squeeze: Float
    var ball: UInt32
    var side: UInt32
    var count: UInt32
    var seed: UInt32
}

// One character drawn flat on the screen. Must match the ScreenCharacter struct in the shader.
// Positions and sizes run from -1 to 1 across the screen.
struct ScreenCharacter {
    var centre: SIMD2<Float>
    var size: SIMD2<Float>
    var glyph: UInt32
    var light: Float
    var white: Float      // 0 for the rain colour, 1 for almost white
    var mirrored: Float
    var angle: Float = 0
}

let glyphWidth = 128
let glyphHeight = 160
let glyphAspect = Double(glyphHeight) / Double(glyphWidth)   // the height of a row, in column widths

let shaderSettings = """
#define RAIN_CELL_ASPECT float(\(glyphAspect))
#define CENTRE_COUNT \(Structure.centreCount)

"""

// The columns are placed and drawn entirely on the GPU, so CPU use stays tiny.
let shader = #"""
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 camera;
    float3 trail;
    float depth;
    float halfWidth;
    float halfHeight;
    float sideways;
    float2 facing;
    float travel;
    float time;
    float fallen;
    float fade;
    float4 takeover;   // Smith's reach: centre (x and z from the camera), radius, strength
    float3 structure;
    float2 gap;
    float clearWidth;
    uint lap;
    uint columns;
    uint repeats;
    uint seed;
    uint glyphs;
};

// A few columns are agents: gold, whatever colour the rain is.
constant float kAgentShare = 0.033;
constant float3 kAgentColour = float3(1.0, 0.80, 0.22);

struct ColumnVertex {
    float4 position [[position]];
    float2 cell;                // across the column (0 to 1), and down it in rows
    float light [[flat]];
    float3 colour [[flat]];
    uint id [[flat]];
    uint drop [[flat]];         // which of the two drops this stretch belongs to
    int2 front [[flat]];        // for each of the two drops: its leading row,
    int2 cycle [[flat]];        // rows between repeats,
    float2 trail [[flat]];      // and trail length
    float2 across [[flat]];     // its place as the bullet sees it
};

static uint hashInt(uint a, uint b, uint c) {
    uint h = a * 0x9E3779B1u ^ b * 0x85EBCA77u ^ c * 0xC2B2AE3Du;
    h ^= h >> 15; h *= 0x2C1B3C6Du;
    h ^= h >> 12; h *= 0x297A2D39u;
    h ^= h >> 15;
    return h;
}

static float hash01(uint a, uint b, uint c) {
    return float(hashInt(a, b, c) >> 8) / 16777216.0;
}

// The share of columns present at a place along the flight, from 0.3 to 1. It depends on the
// place and not the time, so a column never appears or vanishes in view.
// Squaring the wave keeps the rain light most of the way and makes downpours rare.
static float rainDensity(float place, uint seed) {
    float broad = sin(6.2832 * (place / 3.7 + hash01(seed, 4u, 0u)));
    float narrow = sin(6.2832 * (place / 0.9 + hash01(seed, 5u, 0u)));
    float wave = 0.5 + 0.31 * broad + 0.19 * narrow;
    return 0.3 + 0.7 * wave * wave;
}

// Whether a place, relative to the camera, is inside a structure. `centres` holds the path
// through it. This also depends on the place and not the time.
static bool isCleared(float2 place, constant Uniforms &u, constant float *centres) {
    if (place.y <= u.gap.x || place.y >= u.gap.y) return false;
    float step = (place.y - u.gap.x) / (u.gap.y - u.gap.x) * float(CENTRE_COUNT - 1);
    uint i = min(uint(step), uint(CENTRE_COUNT - 2));
    float centre = u.structure.x + mix(centres[i], centres[i + 1], step - float(i));
    return abs(place.x - centre) < u.clearWidth;
}

struct Column {
    bool exists;
    uint id;
    float2 place;   // across and ahead, from the camera
};

// Once the camera passes a column, it returns in the distance with a new id, so it has a new
// position and new characters.
static Column findColumn(uint index, constant Uniforms &u) {
    float along = (float(index) + hash01(index, u.seed, 1u)) / float(u.columns) - u.travel;
    uint lap = u.lap;
    if (along < 0.0) {
        along += 1.0;
        lap += 1u;
    }
    uint id = hashInt(index, lap, u.seed);
    float place = float(int(lap)) + (float(index) + 0.5) / float(u.columns);
    bool exists = hash01(id, u.seed, 6u) < rainDensity(place, u.seed);

    // Golden ratio steps spread the columns evenly; the hash hides the pattern. The steps use
    // whole numbers that wrap at 2^32, as large fractions round badly and make columns shake.
    float across = fract(float(index * 0x9E3779B9u) / 4294967296.0 + 0.05 * hash01(id, u.seed, 2u) + hash01(lap, u.seed, 3u));
    float ahead = along * u.depth;
    float centre = ahead * u.facing.x / u.facing.y;   // the middle of the view at this depth

    // The columns repeat sideways, and always wrap round outside the view.
    across = fract(across - (u.sideways + centre) / (2.0 * u.halfWidth));
    return { exists, id, float2((across * 2.0 - 1.0) * u.halfWidth + centre, ahead) };
}

// The two drops that run down a column: for each its leading row, rows between repeats, and
// trail length.
struct Drops {
    int2 front;
    int2 cycle;
    float2 trail;
};

static Drops findDrops(uint id, float fallen, uint seed) {
    Drops drops;
    for (uint i = 0; i < 2; i++) {
        uint k = seed + i * 101u;
        float speed = mix(5.0, 17.0, hash01(id, k, 1u));
        drops.trail[i] = mix(10.0, 34.0, hash01(id, k, 2u));
        drops.cycle[i] = int(mix(60.0, 120.0, hash01(id, k, 3u)));
        drops.front[i] = int(fallen * speed + hash01(id, k, 4u) * float(drops.cycle[i]));
    }
    return drops;
}

// How bright one drop makes a row. Exactly 1 means that the row leads the drop.
static float dropGlow(int row, int front, int cycle, float trail) {
    int behind = (front - row) % cycle;
    float d = float(behind < 0 ? behind + cycle : behind);
    if (d < 0.5) return 1.0;   // not left to pow, which rounds
    return d < trail ? pow(1.0 - d / trail, 1.4) : 0.0;
}

// How bright a row is (x), and whether it leads a drop (y).
static float2 rowGlow(int row, Drops drops) {
    float first = dropGlow(row, drops.front[0], drops.cycle[0], drops.trail[0]);
    float second = dropGlow(row, drops.front[1], drops.cycle[1], drops.trail[1]);
    float glow = max(first, second);
    return float2(glow, glow == 1.0 ? 1.0 : 0.0);
}

// A bullet crossing the view. Must match ShotUniforms in Swift, which explains the parts.
struct Shot {
    float2 origin;
    float2 facing;
    float start;
    float speed;
    float height;
    float tilt;
    float away;
    float size;
    float gap;
    float force;
    float release;
    float age;
    float fallen;
    float fallRate;
    uint isGold;
    uint seed;
};

constant uint kShotRows = 44u;

// A place as seen from where the bullet's line was fixed: the slope across, and how far ahead.
static float2 shotView(float2 place, constant Shot &shot) {
    float2 from = place - shot.origin;
    float ahead = dot(from, shot.facing);
    return float2((from.x * shot.facing.y - from.y * shot.facing.x) / max(ahead, 0.01), ahead);
}

struct Hit {
    float age;     // the shot's age when it reached this character, or -1 if it never does
    float above;   // how far above the bullet's line it is, as a slope
};

static Hit findHit(float2 view, float y, uint id, int row, constant Shot &shot) {
    Hit hit = { -1.0, 0.0 };
    if (view.y < 1.0) return hit;
    // The nearest point of the line, which is not straight below when the bullet flies at an angle.
    float up = y / view.y - shot.height - shot.tilt * view.x;
    float stretch = 1.0 + shot.tilt * shot.tilt;
    float nearest = view.x + up * shot.tilt / stretch;
    hit.above = up / sqrt(stretch);
    // A ragged edge, and never more rows than there is debris for.
    float gap = shot.gap * (0.45 + 0.55 * hash01(id, uint(row) / 2u, shot.seed));
    gap = min(gap, 0.45 * float(kShotRows) * RAIN_CELL_ASPECT / (view.y * sqrt(stretch)));
    // The characters furthest from the line go last, so the gap opens in a cone.
    if (abs(hit.above) < gap) hit.age = (nearest - shot.start) / shot.speed + 1.6 * abs(hit.above);
    return hit;
}

// The way the bullet flies, across and up.
static float2 shotDirection(constant Shot &shot) {
    return normalize(float2(1.0, shot.tilt)) * sign(shot.speed);
}

// Afterwards new rain falls into the gap from its top edge.
static bool isRefilled(Hit hit, uint id, constant Shot &shot) {
    return shot.gap - hit.above < 0.13 * (shot.age - shot.release - 0.6 - 0.8 * hash01(id, shot.seed, 3u));
}

// Debris drifts while time is slow, then speeds up with everything else.
// Must match Shot in Swift.
static float debrisClock(float age, constant Shot &shot) {
    float late = max(age - shot.release, 0.0);
    return 0.32 * age + 0.68 * (late < 1.0 ? 0.5 * late * late : late - 0.5);
}

// The part of an upright line at this place that is in view, from its bottom to its top. Empty
// when the line is off to the side. `reach` is how far the line spreads sideways.
static float2 visibleHeights(float2 place, float reach, constant Uniforms &u) {
    float4 middle = u.camera * float4(place.x, 0.0, place.y, 1.0);
    float4 up = u.camera[1];
    float bottom = (-middle.w - middle.y) / (up.y + up.w), top = (middle.w - middle.y) / (up.y - up.w);
    float4 low = middle + up * bottom, high = middle + up * top;
    float margin = reach * length(float3(u.camera[0].x, u.camera[1].x, u.camera[2].x));
    bool isLeft = low.x < -low.w - margin && high.x < -high.w - margin;
    bool isRight = low.x > low.w + margin && high.x > high.w + margin;
    if (isLeft || isRight || max(low.w, high.w) <= 0.0) return float2(0.0);
    return float2(bottom, top);
}

// Each instance is one lit stretch of a column: a drop with its trail. The dark parts between
// them are never drawn, as they would cost as much as anything else.
vertex ColumnVertex rainVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                               constant Uniforms &u [[buffer(0)]], constant float *centres [[buffer(1)]],
                               constant Shot &shot [[buffer(2)]]) {
    ColumnVertex out = {};
    out.position = float4(2.0, 2.0, 2.0, 1.0);   // off screen unless the stretch is needed
    out.cycle = int2(1);
    uint stretches = 2u * u.repeats;
    uint stretch = index % stretches;
    Column column = findColumn(index / stretches, u);
    if (!column.exists || isCleared(column.place, u, centres)) return out;
    uint id = column.id;
    float along = column.place.y / u.depth;

    // Fade in from the distance, and fade out before a column fills the screen.
    bool agent = hash01(id, u.seed, 8u) < kAgentShare;
    out.light = min((agent ? 2.2 : 1.5) * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.03, 0.10, along);
    if (out.light <= 0.0) return out;

    float2 heights = visibleHeights(column.place, 0.5, u);
    if (heights.x >= heights.y) return out;
    // The rows in view, and one more at each end for the corners of a leaning column.
    float first = 2047.0 - (heights.y - u.structure.y) / RAIN_CELL_ASPECT;
    float last = 2049.0 - (heights.x - u.structure.y) / RAIN_CELL_ASPECT;

    // Find the lowest repeat of this drop that is in view, then count upwards.
    Drops drops = findDrops(id, u.fallen, u.seed);
    out.drop = stretch % 2u;
    int cycle = drops.cycle[out.drop], rows = int(ceil(drops.trail[out.drop]));
    int front = drops.front[out.drop];
    int lowest = front - cycle * int(floor((float(front - rows + 1) - last) / float(cycle)) + 1.0);
    int leading = lowest - cycle * int(stretch / 2u);
    if (float(leading + 1) <= first) return out;

    float side = float(corner & 1u);
    float cell = corner >> 1u == 0u ? min(float(leading + 1), last) : max(float(leading - rows + 1), first);
    float3 world = float3(column.place.x, (2048.0 - cell) * RAIN_CELL_ASPECT + u.structure.y, column.place.y);
    out.across = shotView(column.place, shot);

    // Characters are flat, so every column turns to face the camera.
    world.xz += (side - 0.5) * float2(u.facing.y, -u.facing.x);
    out.position = u.camera * float4(world, 1.0);
    out.cell = float2(side, cell);
    out.colour = agent ? kAgentColour : u.trail;

    // Columns within Smith's reach turn gold, each at a slightly different moment.
    float away = distance(column.place, u.takeover.xy) * (0.75 + 0.5 * hash01(id, u.seed, 9u));
    float taken = 1.0 - smoothstep(0.8, 1.0, away / max(u.takeover.z, 0.001));
    out.colour = mix(out.colour, kAgentColour, taken * u.takeover.w);
    out.id = id;
    out.front = drops.front;
    out.cycle = drops.cycle;
    out.trail = drops.trail;
    return out;
}

// One character of a column. `glow` is how bright it is, and `head` how white.
static float4 columnCharacter(texture2d_array<float> atlas, constant Uniforms &u, uint id, int row, float2 uv,
                              float lod, float glow, float head, float3 tone, float light) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);

    // Each cell swaps its character at its own pace; a few change quickly.
    float pick = hash01(id, uint(row), u.seed + 7u);
    float rate = pick > 0.93 ? 9.0 : mix(0.2, 1.4, pick);
    uint tick = uint(u.time * rate + pick * 50.0);
    uint glyph = hashInt(id + uint(row), tick, u.seed) % u.glyphs;

    float sharp = atlas.sample(smp, uv, glyph, level(lod)).r;
    float soft = atlas.sample(smp, uv, glyph, level(clamp(lod + 2.5, 4.5, 5.0))).r;
    float2 edge = smoothstep(0.0, 0.25, uv) * smoothstep(0.0, 0.25, 1.0 - uv);
    soft *= edge.x * edge.y;   // stops the glow ending in a hard box

    float3 tint = mix(tone * (0.25 + 0.75 * glow), 0.85 + 0.15 * tone, head);
    float3 colour = tint * sharp * glow + tone * soft * glow * (0.30 + 0.60 * head);
    return float4(colour * light * u.fade, 1.0);
}

fragment float4 rainFragment(ColumnVertex in [[stage_in]],
                             constant Uniforms &u [[buffer(0)]], constant Shot &shot [[buffer(2)]],
                             texture2d_array<float> atlas [[texture(0)]]) {
    float lod = max(log2(fwidth(in.cell.y) * float(atlas.get_height())), 0.0);
    int row = int(in.cell.y);
    float2 uv = float2(1.0 - in.cell.x, fract(in.cell.y));   // mirrored characters

    // Where both drops light the same row, only the brighter one draws it.
    uint i = in.drop, other = 1u - i;
    float glow = dropGlow(row, in.front[i], in.cycle[i], in.trail[i]);
    float rival = dropGlow(row, in.front[other], in.cycle[other], in.trail[other]);
    if (glow <= 0.0 || rival > glow || (rival == glow && i == 1u)) return float4(0.0);

    if (shot.age >= 0.0) {
        float y = (2047.5 - float(row)) * RAIN_CELL_ASPECT + u.structure.y;
        Hit hit = findHit(in.across, y, in.id, row, shot);
        if (hit.age >= 0.0 && shot.age > hit.age && !isRefilled(hit, in.id, shot)) return float4(0.0);
    }

    return columnCharacter(atlas, u, in.id, row, uv, lod, glow, glow == 1.0 ? 1.0 : 0.0, in.colour, in.light);
}

// Must match StructureColumn in Swift.
struct StructureColumn {
    float2 place;
    float bottom;
    float top;
    uint id;
    uint style;   // 0 plain, 1 edge, 2 tunnel
};

struct StructureVertex {
    float4 position [[position]];
    float2 cell;                // across the column (0 to 1), and down it in rows
    float light [[flat]];
    uint id [[flat]];
    int rows [[flat]];
    int front [[flat]];         // the leading row of its drop
    int cycle [[flat]];         // rows between drops
    float least [[flat]];       // how bright it stays between drops
    uint style [[flat]];
};

// Each instance is one column of a wall. Unlike the rain, it stays in place.
vertex StructureVertex structureVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                                       constant Uniforms &u [[buffer(0)]],
                                       constant StructureColumn *columns [[buffer(1)]]) {
    constant StructureColumn &it = columns[index];
    float side = float(corner & 1u);
    bool isTop = corner >= 2u;
    float2 middle = u.structure.xz + it.place;
    float2 across = (side - 0.5) * float2(u.facing.y, -u.facing.x);   // facing the camera, like the rain
    float ahead = dot(middle, u.facing);

    StructureVertex out;
    out.position = u.camera * float4(middle.x + across.x, u.structure.y + (isTop ? it.top : it.bottom), middle.y + across.y, 1.0);
    out.rows = int(round((it.top - it.bottom) / RAIN_CELL_ASPECT));
    out.cell = float2(side, isTop ? 0.0 : float(out.rows));
    out.light = min(1.5 * pow(max(1.0 - length(middle) / u.depth, 0.0), 1.3), 1.0) * smoothstep(2.0, 7.0, ahead);
    out.id = it.id;
    out.cycle = int(mix(13.0, 20.0, hash01(it.id, u.seed, 1u)));
    out.front = int(u.fallen * mix(5.0, 14.0, hash01(it.id, u.seed, 2u)) + 50.0 * hash01(it.id, u.seed, 3u));
    out.least = it.style == 1u ? 0.65 : it.style == 2u ? 0.55 : 0.3;
    out.style = it.style;
    return out;
}

fragment float4 structureFragment(StructureVertex in [[stage_in]],
                                  constant Uniforms &u [[buffer(0)]],
                                  texture2d_array<float> atlas [[texture(0)]]) {
    float lod = max(log2(fwidth(in.cell.y) * float(atlas.get_height())), 0.0);
    int row = clamp(int(in.cell.y), 0, in.rows - 1);
    int behind = (in.front - row) % in.cycle;
    if (behind < 0) behind += in.cycle;

    float glow = max(exp(-0.2 * float(behind)), in.least);
    float head = behind == 0 ? 1.0 : 0.0;
    if (in.style != 2u && (row == 0 || row == in.rows - 1)) {   // bright ends draw the top and bottom of the wall
        glow = 1.0;
        head = max(head, 0.35);
    }
    float2 uv = float2(1.0 - in.cell.x, fract(in.cell.y));
    return columnCharacter(atlas, u, in.id, row, uv, lod, glow, head, u.trail, in.light);
}

// Must match FloorCorner in Swift.
struct FloorCorner {
    packed_float3 place;
    float across;
    float along;
};

struct FloorVertex {
    float4 position [[position]];
    float2 cell;   // columns from the middle, and rows from the start
    float2 place;  // from the camera
};

vertex FloorVertex floorVertex(uint index [[vertex_id]], constant Uniforms &u [[buffer(0)]],
                               constant FloorCorner *corners [[buffer(1)]]) {
    constant FloorCorner &it = corners[index];
    float3 place = u.structure + float3(it.place);
    FloorVertex out;
    out.position = u.camera * float4(place, 1.0);
    out.cell = float2(it.across, it.along);
    out.place = place.xz;
    return out;
}

// Dim characters lying flat, so the walls still draw the eye.
fragment float4 floorFragment(FloorVertex in [[stage_in]],
                              constant Uniforms &u [[buffer(0)]],
                              texture2d_array<float> atlas [[texture(0)]]) {
    // Flat characters are squashed in the distance, so they fade out before they can shimmer.
    float light = pow(max(1.0 - length(in.place) / (0.75 * u.depth), 0.0), 1.3) * smoothstep(2.0, 7.0, dot(in.place, u.facing));
    float lod = max(log2(max(fwidth(in.cell.y) * float(atlas.get_height()),
                             fwidth(in.cell.x) * float(atlas.get_width()))), 0.0);
    if (light <= 0.0) return float4(0.0);

    uint id = hashInt(uint(int(floor(in.cell.x)) + 1024), u.seed, 21u);
    int row = int(in.cell.y);
    float chance = hash01(id, uint(row), 22u);
    float glow = chance < 0.6 ? 0.3 + 0.4 * chance : 0.0;

    // Now and then a soft pulse runs ahead of the camera, a little ragged at the front.
    float front = u.fallen * 16.0 + 5.0 * hash01(id, u.seed, 23u);
    float behind = fmod(front - float(row) + 7000.0, 70.0);
    glow = max(glow, 0.9 * exp(-0.22 * behind));

    float2 uv = float2(fract(in.cell.x), 1.0 - fract(in.cell.y));
    return columnCharacter(atlas, u, id, row, uv, lod, glow, 0.0, u.trail, 0.8 * light);
}

// Surfaces that are never seen, but hide the characters behind them.
vertex float4 hidingVertex(uint index [[vertex_id]], constant Uniforms &u [[buffer(0)]],
                           constant packed_float3 *corners [[buffer(1)]]) {
    return u.camera * float4(u.structure + float3(corners[index]), 1.0);
}

// Must match SurpriseUniforms in Swift.
struct Surprise {
    float3 centre;   // relative to the camera
    float3 axis;     // it turns around this
    float3 push;     // how far a bullet carries the characters
    float age;       // seconds since it appeared
    float fuse;      // the age at which it explodes
    float spin;      // how fast it turns, in radians a second
    float force;     // how far the characters fly
    float squeeze;   // how much it shrinks just before it explodes
    uint ball;       // 1 for a golden ball, 0 for a box
    uint side;       // characters along each edge of a box
    uint count;      // characters in total
    uint seed;
};

struct SurpriseVertex {
    float4 position [[position]];
    float2 uv;
    float3 colour [[flat]];
    uint glyph [[flat]];
};

static float3 rotated(float3 p, float3 axis, float angle) {
    return p * cos(angle) + cross(axis, p) * sin(angle) + axis * dot(axis, p) * (1.0 - cos(angle));
}

// Each instance is one character on the surface of a box or a ball.
vertex SurpriseVertex surpriseVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                           constant Uniforms &u [[buffer(0)]], constant Surprise &it [[buffer(1)]]) {
    SurpriseVertex out;
    out.position = float4(2.0, 2.0, 2.0, 1.0);   // off screen unless the character is needed
    out.uv = float2(0.0);
    out.colour = float3(0.0);
    out.glyph = 0;

    // Find the character's place, whether it is on an edge, and which way its faces point.
    float turn = it.age * it.spin;
    float tighten = 1.0 - it.squeeze * smoothstep(it.fuse - 0.5, it.fuse, it.age);
    float3 p;
    float facing = 0.0;   // 1 when a face points straight at the camera
    bool edge = false;
    if (it.ball == 1u) {
        // Golden angle steps spread the characters evenly over the ball.
        float y = 1.0 - 2.0 * (float(index) + 0.5) / float(it.count);
        float around = float(index) * 2.399963;
        float3 normal = float3(sqrt(1.0 - y * y) * float2(cos(around), sin(around)), y).xzy;
        float radius = RAIN_CELL_ASPECT * sqrt(float(it.count) / 12.566);
        normal = rotated(normal, it.axis, turn);
        p = normal * radius * tighten;
        facing = dot(normal, -normalize(it.centre + p));
    } else {
        uint last = it.side - 1u;
        uint3 place = uint3(index % it.side, (index / it.side) % it.side, index / (it.side * it.side));
        p = (float3(place) - float(last) * 0.5) * RAIN_CELL_ASPECT * tighten;
        p = rotated(p, it.axis, turn);
        float3 towards = -normalize(it.centre + p);
        uint faces = 0;
        for (uint i = 0; i < 3; i++) {
            if (place[i] != 0u && place[i] != last) continue;
            faces++;
            float3 normal = float3(0.0);
            normal[i] = place[i] == 0u ? -1.0 : 1.0;
            facing = max(facing, dot(rotated(normal, it.axis, turn), towards));
        }
        if (faces == 0u) return out;   // inside the box
        edge = faces > 1u;
    }

    float chance = hash01(index, it.seed, 1u);
    float gone = max(it.age - it.fuse, 0.0);

    // Characters burst outwards, slow down and start to fall.
    float3 jitter = float3(chance, hash01(index, it.seed, 2u), hash01(index, it.seed, 3u)) - 0.5;
    float3 outwards = normalize(p + jitter * float(it.side));
    p += outwards * it.force * mix(8.0, 34.0, hash01(index, it.seed, 4u)) * (1.0 - exp(-1.6 * gone));
    p += it.push * mix(0.4, 1.4, hash01(index, it.seed, 5u)) * (1.0 - exp(-1.6 * gone));
    p.y -= 1.5 * gone * gone;

    float3 centre = it.centre + p;
    float along = centre.z / u.depth;
    if (along <= 0.0 || along >= 1.0) return out;

    float appear = smoothstep(chance, chance + 0.3, it.age);
    float fade = 1.0 - smoothstep(0.4, 1.6 + chance, gone);
    float flash = gone > 0.0 ? exp(-4.0 * gone) : 0.0;
    // Only the near side shows. Boxes have bright edges, and balls a bright rim.
    float inner = it.ball == 1u ? 0.2 + 0.8 * pow(1.0 - saturate(facing), 1.5) : 0.12 + 0.45 * facing;
    float shade = smoothstep(0.0, 0.12, facing) * (edge ? 1.0 : inner);
    float light = mix(shade, 0.9, min(gone * 5.0, 1.0)) + flash;
    light *= appear * fade * min(1.5 * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.02, 0.06, along) * u.fade;

    // Characters are flat, so they face the camera. They tumble once they fly.
    float2 side = float2(float(corner & 1u), float(corner >> 1u));
    float spin = gone * jitter.y * 6.0;
    float2 q = (side - 0.5) * float2(1.0, RAIN_CELL_ASPECT);
    q = float2(q.x * cos(spin) - q.y * sin(spin), q.x * sin(spin) + q.y * cos(spin));
    centre += float3(u.facing.y, 0.0, -u.facing.x) * q.x + float3(0.0, 1.0, 0.0) * q.y;

    out.position = u.camera * float4(centre, 1.0);
    out.uv = float2(1.0 - side.x, 1.0 - side.y);   // mirrored characters
    float3 colour = it.ball == 1u ? kAgentColour : u.trail;
    out.colour = mix(colour, 0.85 + 0.15 * colour, max(flash, edge ? 0.5 : 0.0)) * light;
    out.glyph = hashInt(index, uint(it.age * mix(0.5, 6.0, chance) + chance * 9.0), it.seed) % u.glyphs;
    return out;
}

fragment float4 surpriseFragment(SurpriseVertex in [[stage_in]],
                            texture2d_array<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float ink = atlas.sample(smp, in.uv, in.glyph).r;
    return float4(in.colour * ink, 1.0);
}

// Each instance is one character that the bullet knocks out of the rain.
vertex SurpriseVertex debrisVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                                   constant Uniforms &u [[buffer(0)]], constant Shot &shot [[buffer(2)]]) {
    SurpriseVertex out = {};
    out.position = float4(2.0, 2.0, 2.0, 1.0);   // off screen unless the character is needed
    Column column = findColumn(index / kShotRows, u);
    if (!column.exists) return out;
    float2 view = shotView(column.place, shot);
    if (view.y < 1.0) return out;

    float line = (shot.height + shot.tilt * view.x) * view.y;
    int row = int(2048.0 - (line - u.structure.y) / RAIN_CELL_ASPECT) + int(index % kShotRows) - int(kShotRows / 2u);
    float y = (2047.5 - float(row)) * RAIN_CELL_ASPECT + u.structure.y;
    Hit hit = findHit(view, y, column.id, row, shot);
    if (hit.age < 0.0 || shot.age <= hit.age) return out;
    float2 glow = rowGlow(row, findDrops(column.id, shot.fallen + shot.fallRate * hit.age, u.seed));
    if (glow.x <= 0.0) return out;

    float gone = debrisClock(shot.age, shot) - debrisClock(hit.age, shot);
    float chance = hash01(column.id, uint(row), shot.seed + 1u);
    float fade = 1.0 - smoothstep(0.9, 1.8 + chance, gone);
    if (fade <= 0.0) return out;

    // Thrown along with the bullet and away from its line, hardest close to it.
    float3 jitter = float3(chance, hash01(column.id, uint(row), shot.seed + 2u), hash01(column.id, uint(row), shot.seed + 3u)) - 0.5;
    float close = 1.0 - abs(hit.above) / shot.gap;
    float3 thrown = float3(0.10 + 0.45 * close * (0.6 + jitter.x),
                           sign(hit.above) * (0.06 + 0.16 * close) + 0.22 * jitter.y, 0.35 * jitter.z);
    float2 direction = shotDirection(shot), upwards = normalize(float2(-shot.tilt, 1.0));
    thrown.xy = thrown.x * direction + thrown.y * upwards;
    thrown *= shot.force * view.y * (1.0 - exp(-1.7 * gone));
    thrown.y -= 0.09 * view.y * gone * gone;
    float3 centre = float3(column.place.x, y, column.place.y);
    centre.xz += thrown.x * float2(shot.facing.y, -shot.facing.x) + thrown.z * shot.facing;
    centre.y += thrown.y;
    float along = centre.z / u.depth;
    if (along <= 0.0 || along >= 1.0) return out;

    float2 side = float2(float(corner & 1u), float(corner >> 1u));
    float spin = gone * jitter.y * 14.0 * shot.force;
    float2 q = (side - 0.5) * float2(1.0, RAIN_CELL_ASPECT);
    q = float2(q.x * cos(spin) - q.y * sin(spin), q.x * sin(spin) + q.y * cos(spin));
    centre += float3(u.facing.y, 0.0, -u.facing.x) * q.x + float3(0.0, 1.0, 0.0) * q.y;
    out.position = u.camera * float4(centre, 1.0);
    out.uv = float2(1.0 - side.x, 1.0 - side.y);

    float flash = shot.force * exp(-11.0 * gone);
    float light = (max(1.5 * glow.x, 0.5) + flash) * fade * u.fade;
    light *= min(1.5 * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.03, 0.10, along);
    float3 colour = hash01(column.id, u.seed, 8u) < kAgentShare ? kAgentColour : u.trail;
    out.colour = mix(colour, 0.85 + 0.15 * colour, min(max(flash, glow.y), 1.0)) * light;
    out.glyph = hashInt(column.id + uint(row), uint(gone * 5.0 + chance * 9.0), u.seed) % u.glyphs;
    return out;
}

constant uint kBulletLength = 16u;   // characters along the bullet
constant uint kBulletRound = 14u;    // and round it

// Each instance is one character on the surface of the bullet.
vertex SurpriseVertex bulletVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                                   constant Uniforms &u [[buffer(0)]], constant Shot &shot [[buffer(2)]]) {
    SurpriseVertex out = {};
    out.position = float4(2.0, 2.0, 2.0, 1.0);
    float length = shot.size * shot.away;
    float size = length / float(kBulletLength);
    float place = (float(index % kBulletLength) + 0.5) / float(kBulletLength);   // 0 at the tail, 1 at the tip
    float taper = saturate((place - 0.5) / 0.5);
    float width = sqrt(1.0 - taper * taper);
    float radius = 0.16 * length * width;
    float angle = 6.2832 * (float(index / kBulletLength) + 0.5 * float(index % 2u)) / float(kBulletRound) + shot.age * 2.2;
    float facing = -cos(angle);   // 1 towards the camera
    if (facing <= 0.0) return out;

    float tip = shot.start + shot.speed * shot.age;
    float2 across = float2(tip, shot.height + shot.tilt * tip) * shot.away;
    across -= shotDirection(shot) * (1.0 - place) * length;
    across += normalize(float2(-shot.tilt, 1.0)) * sin(angle) * radius;
    float2 side = float2(float(corner & 1u), float(corner >> 1u));
    across += (side - 0.5) * float2(1.0, RAIN_CELL_ASPECT) * size * 1.15 * max(width, 0.45);
    float ahead = shot.away + cos(angle) * radius;
    float2 ground = shot.origin + across.x * float2(shot.facing.y, -shot.facing.x) + ahead * shot.facing;
    out.position = u.camera * float4(ground.x, across.y, ground.y, 1.0);
    out.uv = float2(1.0 - side.x, 1.0 - side.y);

    // Lit from above, with a white-hot tip and a bright band where the case would end.
    float lit = 0.35 + 0.65 * saturate(0.5 * facing + 0.7 * sin(angle));
    bool band = index % kBulletLength == 3u;
    float hot = max(smoothstep(0.75, 1.0, place), band ? 0.7 : 0.0);
    float3 colour = shot.isGold == 1u ? kAgentColour : u.trail;
    out.colour = mix(colour, 0.85 + 0.15 * colour, hot) * max(lit, hot) * 1.3;   // not dimmed with the rain behind the time
    out.glyph = hashInt(index, uint(shot.age * 3.0 + hash01(index, shot.seed, 5u) * 9.0), shot.seed) % u.glyphs;
    return out;
}

// Must match ScreenCharacter in Swift.
struct ScreenCharacter {
    float2 centre;
    float2 size;
    uint glyph;
    float light;
    float white;
    float mirrored;
    float angle;
};

struct ScreenVertex {
    float4 position [[position]];
    float2 uv;
    float3 colour [[flat]];
    uint glyph [[flat]];
};

vertex ScreenVertex screenVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                                 constant Uniforms &u [[buffer(0)]],
                                 constant ScreenCharacter *characters [[buffer(1)]]) {
    ScreenCharacter it = characters[index];
    float2 side = float2(float(corner & 1u), float(corner >> 1u));
    ScreenVertex out;
    float2 q = (side - 0.5) * float2(1.0, RAIN_CELL_ASPECT);
    q = float2(q.x * cos(it.angle) - q.y * sin(it.angle), q.x * sin(it.angle) + q.y * cos(it.angle));
    out.position = float4(it.centre + q / float2(1.0, RAIN_CELL_ASPECT) * it.size, 0.0, 1.0);
    out.uv = float2(it.mirrored > 0.5 ? 1.0 - side.x : side.x, 1.0 - side.y);
    out.colour = mix(u.trail, 0.85 + 0.15 * u.trail, it.white) * it.light;
    out.glyph = it.glyph;
    return out;
}

fragment float4 screenFragment(ScreenVertex in [[stage_in]],
                               texture2d_array<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float sharp = atlas.sample(smp, in.uv, in.glyph).r;
    float soft = atlas.sample(smp, in.uv, in.glyph, level(4.5)).r;
    float2 edge = smoothstep(0.0, 0.25, in.uv) * smoothstep(0.0, 0.25, 1.0 - in.uv);
    return float4(in.colour * (sharp + 0.35 * soft * edge.x * edge.y), 1.0);
}
"""#
