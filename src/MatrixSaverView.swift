import Metal
import QuartzCore
import ScreenSaver
import simd
import SwiftUI

// Must match the Uniforms struct in the shader below. One unit of distance is one column width.
private struct Uniforms {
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
    var lap: UInt32          // how many times the camera has flown the full depth
    var columns: UInt32      // the most there can be; the shader leaves some out
    var seed: UInt32
    var glyphs: UInt32
}

// Must match the Surprise struct in the shader below.
private struct SurpriseUniforms {
    var centre: SIMD3<Float>
    var axis: SIMD3<Float>
    var age: Float
    var fuse: Float
    var spin: Float
    var force: Float
    var ball: UInt32
    var side: UInt32
    var count: UInt32
    var seed: UInt32
}

private let glyphWidth = 128
private let glyphHeight = 160

private let shaderSettings = """
#define RAIN_CELL_ASPECT float(\(Float(glyphHeight) / Float(glyphWidth)))

"""

// The columns are placed and drawn entirely on the GPU, so CPU use stays tiny.
private let shader = #"""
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
    uint lap;
    uint columns;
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
    int2 front [[flat]];        // for each of the two drops: its leading row,
    int2 cycle [[flat]];        // rows between repeats,
    float2 trail [[flat]];      // and trail length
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

// Each instance is one column. Once the camera passes it, it returns in the distance
// with a new id, so it has a new position and new characters.
vertex ColumnVertex rainVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                               constant Uniforms &u [[buffer(0)]]) {
    float along = (float(index) + hash01(index, u.seed, 1u)) / float(u.columns) - u.travel;
    uint lap = u.lap;
    if (along < 0.0) {
        along += 1.0;
        lap += 1u;
    }
    uint id = hashInt(index, lap, u.seed);

    ColumnVertex out;
    float place = float(int(lap)) + (float(index) + 0.5) / float(u.columns);
    if (hash01(id, u.seed, 6u) >= rainDensity(place, u.seed)) {
        out.position = float4(2.0, 2.0, 2.0, 1.0);   // off screen, so it is never drawn
        out.cell = float2(0.0);
        out.light = 0.0;
        out.colour = float3(0.0);
        out.front = int2(0);
        out.cycle = int2(1);
        out.trail = float2(0.0);
        out.id = id;
        return out;
    }

    // Golden ratio steps spread the columns evenly; the hash hides the pattern. The steps use
    // whole numbers that wrap at 2^32, as large fractions round badly and make columns shake.
    float across = fract(float(index * 0x9E3779B9u) / 4294967296.0 + 0.05 * hash01(id, u.seed, 2u) + hash01(lap, u.seed, 3u));
    float side = float(corner & 1u);
    float end = float(corner >> 1u) * 2.0 - 1.0;
    float ahead = along * u.depth;
    float centre = ahead * u.facing.x / u.facing.y;   // the middle of the view at this depth

    // The columns repeat sideways, and always wrap round outside the view.
    across = fract(across - (u.sideways + centre) / (2.0 * u.halfWidth));
    float3 world = float3((across * 2.0 - 1.0) * u.halfWidth + centre, end * u.halfHeight, ahead);

    // Characters are flat, so every column turns to face the camera.
    world.xz += (side - 0.5) * float2(u.facing.y, -u.facing.x);

    out.position = u.camera * float4(world, 1.0);
    out.cell = float2(side, 2048.0 - world.y / RAIN_CELL_ASPECT);
    // Fade in from the distance, and fade out before a column fills the screen.
    bool agent = hash01(id, u.seed, 8u) < kAgentShare;
    out.colour = agent ? kAgentColour : u.trail;

    // Columns within Smith's reach turn gold, each at a slightly different moment.
    float away = distance(world.xz, u.takeover.xy) * (0.75 + 0.5 * hash01(id, u.seed, 9u));
    float taken = 1.0 - smoothstep(0.8, 1.0, away / max(u.takeover.z, 0.001));
    out.colour = mix(out.colour, kAgentColour, taken * u.takeover.w);
    out.light = min((agent ? 2.2 : 1.5) * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.03, 0.10, along);
    out.id = id;

    for (uint i = 0; i < 2; i++) {
        uint k = u.seed + i * 101u;
        float speed = mix(5.0, 17.0, hash01(id, k, 1u));
        out.trail[i] = mix(10.0, 34.0, hash01(id, k, 2u));
        out.cycle[i] = int(mix(60.0, 120.0, hash01(id, k, 3u)));
        out.front[i] = int(u.fallen * speed + hash01(id, k, 4u) * float(out.cycle[i]));
    }
    return out;
}

fragment float4 rainFragment(ColumnVertex in [[stage_in]],
                             constant Uniforms &u [[buffer(0)]],
                             texture2d_array<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);

    float lod = max(log2(fwidth(in.cell.y) * float(atlas.get_height())), 0.0);
    int row = int(in.cell.y);
    float2 uv = float2(1.0 - in.cell.x, fract(in.cell.y));   // mirrored characters

    float glow = 0.0;
    float head = 0.0;
    for (uint i = 0; i < 2; i++) {
        float len = in.trail[i];
        int cycle = in.cycle[i];
        int behind = (in.front[i] - row) % cycle;
        float d = float(behind < 0 ? behind + cycle : behind);
        if (d < len) {
            glow = max(glow, pow(1.0 - d / len, 1.4));
            if (d < 0.5) head = 1.0;
        }
    }
    if (glow <= 0.0) return float4(0.0);

    // Each cell swaps its character at its own pace; a few change quickly.
    float pick = hash01(in.id, uint(row), u.seed + 7u);
    float rate = pick > 0.93 ? 9.0 : mix(0.2, 1.4, pick);
    uint tick = uint(u.time * rate + pick * 50.0);
    uint glyph = hashInt(in.id + uint(row), tick, u.seed) % u.glyphs;

    float sharp = atlas.sample(smp, uv, glyph, level(lod)).r;
    float soft = atlas.sample(smp, uv, glyph, level(clamp(lod + 2.5, 4.5, 5.0))).r;
    float2 edge = smoothstep(0.0, 0.25, uv) * smoothstep(0.0, 0.25, 1.0 - uv);
    soft *= edge.x * edge.y;   // stops the glow ending in a hard box

    float3 tint = mix(in.colour * (0.25 + 0.75 * glow), 0.85 + 0.15 * in.colour, head);
    float3 colour = tint * sharp * glow + in.colour * soft * glow * (0.30 + 0.60 * head);
    return float4(colour * in.light * u.fade, 1.0);
}

// Must match SurpriseUniforms in Swift.
struct Surprise {
    float3 centre;   // relative to the camera
    float3 axis;     // it turns around this
    float age;       // seconds since it appeared
    float fuse;      // the age at which it explodes
    float spin;      // how fast it turns, in radians a second
    float force;     // how far the characters fly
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
    float tighten = 1.0 - 0.3 * smoothstep(it.fuse - 0.5, it.fuse, it.age);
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

// Must match ScreenCharacter in Swift.
struct ScreenCharacter {
    float2 centre;
    float2 size;
    uint glyph;
    float light;
    float white;
    float mirrored;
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
    out.position = float4(it.centre + (side - 0.5) * it.size, 0.0, 1.0);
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

// Where the camera is and which way it faces. Angles are in radians.
struct CameraPose {
    var sideways: Double   // drift to the right, in seconds of normal-speed flight
    var yaw: Float         // positive looks right
    var pitch: Float
    var bank: Float        // positive leans right
}

// A winding flight that is different on every run. Adding waves whose lengths never line up
// gives smooth movement that does not visibly repeat.
struct CameraPath {
    static let steepestYaw: Float = 0.21   // about 12 degrees

    private static let surges: [(size: Double, rate: Double)] = [(0.35, 0.27), (0.25, 0.61), (0.15, 0.137)]
    private static let turns: [(size: Double, rate: Double)] = [(0.11, 0.24), (0.066, 0.55)]
    private let phases = (0..<7).map { _ in Double.random(in: 0..<(2 * .pi)) }

    // Distance flown at normal speed, which drifts between 0.25 and 1.75 times the average.
    func distance(at time: Double) -> Double {
        zip(Self.surges, phases).reduce(time) { total, wave in
            let (surge, phase) = wave
            return total + surge.size / surge.rate * (sin(surge.rate * time + phase) - sin(phase))
        }
    }

    func pose(at time: Double, distance: Double, flySpeed: Double) -> CameraPose {
        // The path winds with distance, not time, so the camera only turns as it flies.
        var sideways = 0.0, slope = 0.0, curve = 0.0
        for (turn, phase) in zip(Self.turns, phases[3...]) {
            let angle = turn.rate * distance + phase
            sideways += turn.size / turn.rate * sin(angle)
            slope += turn.size * cos(angle)
            curve -= turn.size * turn.rate * sin(angle)
        }

        // Face along the path, lean into each turn, and glance around a little.
        return CameraPose(
            sideways: sideways,
            yaw: Float(atan(slope) + 0.025 * sin(0.19 * time + phases[5])),
            pitch: Float(0.06 * sin(0.083 * time + phases[6])),
            bank: Float(0.11 * tanh(curve * 20) * min(flySpeed, 1)))
    }
}

// Adds up movement frame by frame, so changing a speed only affects what comes next.
struct Progress {
    private(set) var flown = 0.0    // in seconds of normal-speed flight
    private(set) var fallen = 0.0   // in seconds of normal-speed rain
    private var time = 0.0

    mutating func advance(to now: Double, along path: CameraPath, settings: Settings) {
        guard now > time else { return }
        flown += (path.distance(at: now) - path.distance(at: time)) * settings.flySpeed
        fallen += (now - time) * settings.rainSpeed
        time = now
    }
}

// A shape made of characters that appears ahead of the camera, turns and explodes: a box in the
// rain colour for Neo, or a golden ball for Agent Smith. Positions are measured in view depths,
// so they hold at any screen or character size.
struct Surprise {
    enum Kind: CaseIterable { case neo, smith }

    static let debrisTime = 2.6

    let kind: Kind
    let born: Double
    let fuse: Double
    let slowsTime: Bool
    var hasExploded = false
    let side = Int.random(in: 4...9)
    let spin = Double.random(in: 0.3...1.4) * (Bool.random() ? 1 : -1)
    let force = Double.random(in: 0.6...1.6)
    let seed = UInt32.random(in: 0..<100_000)
    let axis = simd_normalize(SIMD3<Float>(.random(in: -0.6...0.6), 1, .random(in: -0.6...0.6)))
    let forward: Double
    let sideways: Double
    let height: Double

    var count: Int {
        kind == .smith ? side * side * 5 : side * side * side
    }

    // Placed where the camera will be looking when it explodes. `reach` is half the width and
    // half the height of the view, one unit of distance away. `across` runs from -1 to 1.
    init(_ kind: Kind, across: Double, fuse: Double, slowsTime: Bool, at time: Double, flown: Double, along path: CameraPath, flySpeed: Double, reach: SIMD2<Double>) {
        self.kind = kind
        self.fuse = fuse
        self.slowsTime = slowsTime
        born = time
        let later = time + fuse
        let flownLater = flown + (path.distance(at: later) - path.distance(at: time)) * flySpeed
        let pose = path.pose(at: later, distance: flownLater, flySpeed: flySpeed)
        let ahead = Double.random(in: 0.14...0.32)
        forward = flownLater / 25 + ahead
        sideways = pose.sideways / 25
            + ahead * (tan(Double(pose.yaw)) + reach.x * across)
        height = ahead * reach.y * Double.random(in: -0.5...0.5)
    }

    func isFinished(at time: Double) -> Bool {
        time - born > fuse + Self.debrisTime
    }
}

func smooth(_ value: Double, from start: Double, to end: Double) -> Double {
    let x = min(max((value - start) / (end - start), 0), 1)
    return x * x * x * (x * (x * 6 - 15) + 10)
}

// Time almost stops while the camera swings around an explosion, then everything speeds up again.
// This runs on real time, as it is what slows the screensaver's own clock.
struct BulletTime {
    static let length = 8.0
    static let widestSwing = 0.45   // about 26 degrees

    let begun: Double
    let forward: Double     // the explosion's place, in view depths
    let sideways: Double
    let direction: Double   // 1 swings the view to the right, -1 to the left

    func clockRate(at now: Double) -> Double {
        let age = now - begun
        return 1 - 0.94 * (smooth(age, from: 0.05, to: 0.4) - smooth(age, from: 3.4, to: 4.4))
    }

    func swing(at now: Double) -> Double {
        let age = now - begun
        return direction * Self.widestSwing * (smooth(age, from: 0.1, to: 3.8) - smooth(age, from: 4, to: Self.length))
    }
}

// After Smith explodes, the columns around him turn gold, then slowly recover.
struct Takeover {
    static let length = 9.0

    let born: Double
    let forward: Double
    let sideways: Double

    func reach(at time: Double) -> Double {
        0.6 * smooth(time - born, from: -0.5, to: 3.5)
    }

    func strength(at time: Double) -> Double {
        1 - smooth(time - born, from: 5, to: Self.length)
    }
}

// Where the camera really is: on its path, or swung around an explosion. In view depths.
struct CameraView {
    var forward: Double
    var sideways: Double
    var yaw: Float
    var pitch: Float
    var bank: Float

    init(pose: CameraPose, flown: Double, bulletTime: BulletTime?, now: Double) {
        forward = flown / 25
        sideways = pose.sideways / 25
        yaw = pose.yaw
        pitch = pose.pitch
        bank = pose.bank
        guard let bulletTime = bulletTime else { return }

        // Turn the camera around the explosion, so it stays at the same spot on screen.
        // When the path turns the same way, swing less, so the rain always fills the view.
        let direction = bulletTime.direction
        let room = max(BulletTime.widestSwing - max(Double(yaw) * direction, 0), 0)
        let swing = direction * min(abs(bulletTime.swing(at: now)), room)
        let ahead = bulletTime.forward - forward, aside = bulletTime.sideways - sideways
        forward = bulletTime.forward - (ahead * cos(swing) - aside * sin(swing))
        sideways = bulletTime.sideways - (aside * cos(swing) + ahead * sin(swing))
        yaw += Float(swing)
    }
}

// The Objective-C name must match NSPrincipalClass in Info.plist.
@objc(MatrixSaverView)
final class MatrixSaverView: ScreenSaverView {
    var settings = Settings.load(from: Settings.store) {
        didSet {
            // Show some soon after the choice changes, so its effect can be seen.
            if settings.surprises != oldValue.surprises {
                nextSurprise = lastTime + 1
                nextShow = lastRealTime + 10
            }
            if settings.surprises == .off {
                surprises = []
                show = nil
                bulletTime = nil
                takeover = nil
            }
        }
    }
    private var lastTime = 0.0   // on the screensaver's own clock, which bullet time slows
    private var lastRealTime = 0.0   // seconds spent running, at normal speed
    private var lastMoment = CACurrentMediaTime()
    private var bulletTime: BulletTime?
    private var camera: CameraView?
    private var takeover: Takeover?
    private var show: (begun: Double, act: Show)?
    private var nextShow = Double.random(in: 15...35)
    private var settingsWindow: NSWindow?
    private static let settingsChanged = Notification.Name("local.matrixsaver.saver.settingsChanged")

    private let device = MatrixSaverView.chooseDevice()
    private let seed = UInt32.random(in: 0..<100_000)
    private let path = CameraPath()
    private var progress = Progress()
    private var surprises: [Surprise] = []
    private var nextSurprise = Double.random(in: 8...25)
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var surprisePipeline: MTLRenderPipelineState?
    private var screenPipeline: MTLRenderPipelineState?
    private var atlas: MTLTexture?
    private var glyphCount: UInt32 = 0
    private var metalLayer: CAMetalLayer?
    private var displayLink: AnyObject?   // a CADisplayLink, which needs macOS 14
    private var lastLinkedFrame = 0.0
    private var lastDrawn = 0.0
    private var hasBeenSeen = false
    private var unseenFrames = 0   // drawn in a row without reaching the screen
    private var isSettingsPreview = false
    private static let views = NSHashTable<MatrixSaverView>.weakObjects()

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private func setUp() {
        animationTimeInterval = 1.0 / 30.0
        setUpMetal()
        wantsLayer = true

        // Previews can run in another process, so this has to reach beyond our own.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reloadSettings), name: Self.settingsChanged, object: nil)

        // Since macOS 14 the host process can keep running after unlock.
        // Quit it when the screensaver ends so it does not use power.
        if #available(macOS 14.0, *) {
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(saverWillStop),
                name: Notification.Name("com.apple.screensaver.willstop"),
                object: nil)
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(saverDidStart),
                name: Notification.Name("com.apple.screensaver.didstart"),
                object: nil)
            Self.views.add(self)
        }
    }

    @objc private func reloadSettings(_ note: Notification) {
        settings = .load(from: Settings.store)
    }

    // A view that was already running before the screensaver started is the preview in System
    // Settings. It is full size and can share a process with the screensaver itself.
    @objc private func saverDidStart(_ note: Notification) {
        if isAnimating { isSettingsPreview = true }
    }

    // Quitting would also take away the preview, or an open Options panel, so spare those.
    @objc private func saverWillStop(_ note: Notification) {
        guard !isSmall, !isSettingsPreview else { return }
        if Self.views.allObjects.contains(where: { $0.isSettingsPreview && $0.window != nil }) {
            stopAnimation()
        } else {
            exit(0)
        }
    }

    // The live preview in the Options panel. isPreview is not reliable on macOS 14 and later.
    private var isSmall: Bool { bounds.width < 600 }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.backgroundColor = .black
        metalLayer = layer
        return layer
    }

    private static func chooseDevice() -> MTLDevice? {
        #if arch(x86_64)
        // On Intel laptops with two graphics chips, the default is the one that uses more power.
        if let device = MTLCopyAllDevices().first(where: { $0.isLowPower && !$0.isHeadless }) { return device }
        #endif
        return MTLCreateSystemDefaultDevice()
    }

    private func setUpMetal() {
        guard let device = device, let queue = device.makeCommandQueue() else {
            NSLog("MatrixSaver: no Metal device")
            return
        }
        self.queue = queue

        do {
            let library = try device.makeLibrary(source: shaderSettings + shader, options: nil)
            pipeline = try makePipeline(device, library, vertex: "rainVertex", fragment: "rainFragment")
            screenPipeline = try makePipeline(device, library, vertex: "screenVertex", fragment: "screenFragment")
            surprisePipeline = try makePipeline(device, library, vertex: "surpriseVertex", fragment: "surpriseFragment")
        } catch {
            NSLog("MatrixSaver: shader setup failed: %@", "\(error)")
            return
        }
        buildAtlas(device: device, queue: queue)
    }

    private func makePipeline(_ device: MTLDevice, _ library: MTLLibrary,
                              vertex: String, fragment: String) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        // Light adds up, so everything can be drawn in any order without sorting.
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = .bgra8Unorm
        target.isBlendingEnabled = true
        target.sourceRGBBlendFactor = .one
        target.destinationRGBBlendFactor = .one
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    // Draws every character once into a texture array, one slice each.
    private func buildAtlas(device: MTLDevice, queue: MTLCommandQueue) {
        let glyphs = (Glyphs.rain + Glyphs.text).map { String($0) }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: glyphWidth, height: glyphHeight, mipmapped: true)
        descriptor.textureType = .type2DArray
        descriptor.arrayLength = glyphs.count
        descriptor.usage = .shaderRead

        guard let texture = device.makeTexture(descriptor: descriptor),
              let context = CGContext(
                data: nil, width: glyphWidth, height: glyphHeight, bitsPerComponent: 8,
                bytesPerRow: glyphWidth, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data,
              let buffer = queue.makeCommandBuffer(),
              let blit = buffer.makeBlitCommandEncoder() else {
            NSLog("MatrixSaver: could not create the character textures")
            return
        }

        let font = NSFont(name: "HiraginoSans-W5", size: 112)
            ?? .monospacedSystemFont(ofSize: 112, weight: .medium)
        let typewriter = NSFont.monospacedSystemFont(ofSize: 112, weight: .medium)
        let cell = CGRect(x: 0, y: 0, width: glyphWidth, height: glyphHeight)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (slice, glyph) in glyphs.enumerated() {
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(cell)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: slice < Glyphs.rain.count ? font : typewriter, .foregroundColor: NSColor.white]
            let size = glyph.size(withAttributes: attributes)
            let origin = NSPoint(x: (cell.width - size.width) / 2, y: (cell.height - size.height) / 2)
            glyph.draw(at: origin, withAttributes: attributes)
            context.flush()
            texture.replace(
                region: MTLRegionMake2D(0, 0, glyphWidth, glyphHeight),
                mipmapLevel: 0, slice: slice, withBytes: pixels,
                bytesPerRow: glyphWidth, bytesPerImage: glyphWidth * glyphHeight)
        }
        NSGraphicsContext.restoreGraphicsState()

        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        buffer.commit()

        glyphCount = UInt32(Glyphs.rain.count)
        atlas = texture
    }

    override func draw(_ rect: NSRect) {
        // Everything is drawn by Metal.
    }

    // Drawing in step with the display keeps movement even on any refresh rate. The normal
    // screensaver timer takes over on older systems, or if the display link goes quiet.
    override func startAnimation() {
        super.startAnimation()
        if #available(macOS 14.0, *), displayLink == nil {
            let link = displayLink(target: self, selector: #selector(displayRefreshed))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    override func stopAnimation() {
        super.stopAnimation()
        if #available(macOS 14.0, *) {
            (displayLink as? CADisplayLink)?.invalidate()
        }
        displayLink = nil
    }

    @available(macOS 14.0, *)
    @objc private func displayRefreshed(_ link: CADisplayLink) {
        lastLinkedFrame = CACurrentMediaTime()
        autoreleasepool { renderFrame(at: link.targetTimestamp) }
    }

    override func animateOneFrame() {
        let now = CACurrentMediaTime()
        guard now - lastLinkedFrame > 0.25 else { return }
        autoreleasepool { renderFrame(at: now) }
    }

    private func renderFrame(at moment: CFTimeInterval) {
        guard let queue = queue, let pipeline = pipeline, let surprisePipeline = surprisePipeline, let atlas = atlas,
              let metalLayer = metalLayer else { return }

        // When about a second of frames has not reached the screen, only draw now and then to
        // see whether they do again. Window visibility is no guide: macOS reports the running
        // screensaver as covered.
        if hasBeenSeen, unseenFrames >= 60, moment - lastDrawn < 0.5 { return }
        lastDrawn = moment

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let size = CGSize(width: floor(bounds.width * scale), height: floor(bounds.height * scale))
        guard size.width >= 1, size.height >= 1 else { return }
        if metalLayer.drawableSize != size {
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = size
        }

        var uniforms = makeUniforms(size: size, scale: scale, moment: moment)

        guard let drawable = metalLayer.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store

        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(atlas, index: 0)
        if uniforms.fade > 0 {   // nothing in the rain can be seen behind a typed message
            encoder.setRenderPipelineState(pipeline)
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                instanceCount: Int(uniforms.columns))

            encoder.setRenderPipelineState(surprisePipeline)
            for it in surprises {
                guard let camera = camera else { break }
                var surpriseUniforms = makeSurpriseUniforms(it, camera: camera, depth: uniforms.depth)
                encoder.setVertexBytes(&surpriseUniforms, length: MemoryLayout<SurpriseUniforms>.stride, index: 1)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                    instanceCount: it.count)
            }
        }

        if let show = show, let screenPipeline = screenPipeline, let device = device {
            let characters = show.act.characters(at: lastRealTime - show.begun, aspect: Double(size.width / size.height))
            if !characters.isEmpty, let data = device.makeBuffer(
                bytes: characters, length: characters.count * MemoryLayout<ScreenCharacter>.stride) {
                encoder.setRenderPipelineState(screenPipeline)
                encoder.setVertexBuffer(data, offset: 0, index: 1)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: characters.count)
            }
        }
        encoder.endEncoding()
        drawable.addPresentedHandler { [weak self] drawable in
            let wasSeen = drawable.presentedTime > 0
            DispatchQueue.main.async { self?.noteFrame(wasSeen: wasSeen) }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private func noteFrame(wasSeen: Bool) {
        if wasSeen { hasBeenSeen = true }
        unseenFrames = wasSeen ? 0 : unseenFrames + 1
    }

    private func makeUniforms(size: CGSize, scale: CGFloat, moment: Double) -> Uniforms {
        let width = Float(size.width), height = Float(size.height)

        // Smaller characters in the little System Settings preview.
        let cellWidth = Float(settings.cellWidth * (isSmall ? 0.43 : 1) * Double(scale))
        let viewSlope: Float = 0.577   // half the screen height per unit of distance: 60 degrees
        let focal = height / 2 / viewSlope
        let normalDistance = focal / cellWidth   // where characters appear at their set size
        let depth = normalDistance * 3
        // Wide enough for the widest swing. The limit keeps this sensible on ultrawide screens.
        let turned = Float(BulletTime.widestSwing)
        let widest = min(atan(viewSlope * width / height) + turned, 1.36)
        let halfWidth = depth * (tan(widest) - tan(turned) + 0.25)

        // After a pause, such as display sleep, carry on from where we were.
        let elapsed = min(max(moment - lastMoment, 0), 0.25)
        lastMoment = max(moment, lastMoment)
        let now = lastRealTime + elapsed
        let time = lastTime + elapsed * (bulletTime?.clockRate(at: now) ?? 1)
            * (show.map { $0.act.clockRate(at: now - $0.begun) } ?? 1)
        lastRealTime = now
        lastTime = time

        updateShow(now: now)
        progress.advance(to: time, along: path, settings: settings)
        updateSurprises(time: time, now: now, reach: SIMD2(Double(viewSlope * width / height), Double(viewSlope)))

        // At normal speed, crossing the full depth takes 25 seconds.
        let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
        let camera = CameraView(pose: pose, flown: progress.flown, bulletTime: bulletTime, now: now)
        self.camera = camera
        let lap = camera.forward.rounded(.down)

        return Uniforms(
            camera: cameraMatrix(camera, focal: focal, width: width, height: height,
                                 near: normalDistance * 0.05),
            trail: settings.trail,
            depth: depth,
            halfWidth: halfWidth,
            halfHeight: depth * 0.7 + halfWidth * 0.3,   // enough to cover the corners when leaning
            sideways: Float(camera.sideways) * depth,
            facing: [sin(camera.yaw), cos(camera.yaw)],
            travel: Float(camera.forward - lap),
            time: Float(time),
            fallen: Float(progress.fallen),
            fade: Float(min(time / 1.5, 1) * (show.map { $0.act.rainLevel(at: now - $0.begun) } ?? 1)),
            takeover: takeover.map {
                SIMD4(Float($0.sideways - camera.sideways) * depth, Float($0.forward - camera.forward) * depth,
                      Float($0.reach(at: time)) * depth, Float($0.strength(at: time)))
            } ?? .zero,
            lap: UInt32(truncatingIfNeeded: Int(lap)),
            columns: UInt32(halfWidth * 5),
            seed: seed,
            glyphs: glyphCount)
    }

    // Now and then the rain gives way to a typed message or the time.
    private func updateShow(now: Double) {
        if let current = show, now - current.begun > current.act.length { show = nil }
        guard let wait = settings.surprises.showWait, now >= nextShow, show == nil, bulletTime == nil else { return }
        let act: Show = Bool.random() ? Message.random(greetsByName: settings.greetsByName) : ClockFace()
        show = (now, act)
        nextShow = now + act.length + Double.random(in: wait)
    }

    private func updateSurprises(time: Double, now: Double, reach: SIMD2<Double>) {
        surprises.removeAll { $0.isFinished(at: time) }
        if let current = bulletTime, now - current.begun > BulletTime.length { bulletTime = nil }
        if let current = takeover, time - current.born > Takeover.length { takeover = nil }
        for i in surprises.indices where !surprises[i].hasExploded && time - surprises[i].born >= surprises[i].fuse {
            surprises[i].hasExploded = true
            explode(surprises[i], time: time, now: now)
        }

        guard let wait = settings.surprises.wait, time >= nextSurprise else { return }
        nextSurprise = time + Double.random(in: wait)

        let isDuel = Int.random(in: 0..<6) == 0
        let slowsTime = isDuel || Int.random(in: 0..<3) == 0
        let fuse = Double.random(in: 2.5...6)
        func add(_ kind: Surprise.Kind, across: Double) {
            surprises.append(Surprise(kind, across: across, fuse: fuse, slowsTime: slowsTime, at: time, flown: progress.flown, along: path,
                                      flySpeed: settings.flySpeed, reach: reach))
        }
        if isDuel {
            // A duel: both at once, on opposite sides.
            let side = Bool.random() ? 1.0 : -1.0
            add(.neo, across: side * Double.random(in: 0.25...0.6))
            add(.smith, across: -side * Double.random(in: 0.25...0.6))
        } else {
            add(Surprise.Kind.allCases.randomElement()!, across: Double.random(in: -0.65...0.65))
        }
    }

    private func explode(_ it: Surprise, time: Double, now: Double) {
        if it.kind == .smith {
            takeover = Takeover(born: time, forward: it.forward, sideways: it.sideways)
        }
        if it.slowsTime, bulletTime == nil {
            // Swing back across the path's own turn, so the view never turns too far.
            let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
            bulletTime = BulletTime(begun: now, forward: it.forward, sideways: it.sideways,
                                    direction: pose.yaw > 0 ? -1 : 1)
        }
    }

    private func makeSurpriseUniforms(_ it: Surprise, camera: CameraView, depth: Float) -> SurpriseUniforms {
        SurpriseUniforms(
            centre: SIMD3(
                Float(it.sideways - camera.sideways),
                Float(it.height),
                Float(it.forward - camera.forward)) * depth,
            axis: it.axis,
            age: Float(lastTime - it.born),
            fuse: Float(it.fuse),
            spin: Float(it.spin),
            force: Float(it.force),
            ball: it.kind == .smith ? 1 : 0,
            side: UInt32(it.side),
            count: UInt32(it.count),
            seed: it.seed)
    }

    private func cameraMatrix(_ pose: CameraView, focal: Float, width: Float, height: Float,
                              near: Float) -> simd_float4x4 {
        let projection = simd_float4x4(columns: (
            [2 * focal / width, 0, 0, 0],
            [0, 2 * focal / height, 0, 0],
            [0, 0, 1, 1],
            [0, 0, -near, 0]))
        let yaw = simd_quatf(angle: -pose.yaw, axis: [0, 1, 0])
        let pitch = simd_quatf(angle: pose.pitch, axis: [1, 0, 0])
        let bank = simd_quatf(angle: pose.bank, axis: [0, 0, 1])
        return projection * simd_float4x4(bank * pitch * yaw)
    }

    override var hasConfigureSheet: Bool { true }

    override var configureSheet: NSWindow? {
        if settingsWindow == nil {
            let panel = SettingsPanel(
                settings: .load(from: Settings.store),
                onSave: { [weak self] settings in
                    settings.save(to: Settings.store)
                    DistributedNotificationCenter.default().postNotificationName(
                        Self.settingsChanged, object: nil, userInfo: nil, deliverImmediately: true)
                    self?.closeSettings()
                },
                onCancel: { [weak self] in self?.closeSettings() })
            settingsWindow = NSWindow(contentViewController: NSHostingController(rootView: panel))
            settingsWindow?.isReleasedWhenClosed = false
        }
        return settingsWindow
    }

    private func closeSettings() {
        guard let window = settingsWindow else { return }
        settingsWindow = nil
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
    }
}
