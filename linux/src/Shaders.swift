// The rain in OpenGL ES 3.0. It places columns the way src/Shader.swift does on the Mac.
// One unit of distance is one column width.
enum Shaders {
    private static let common = """
    #version 300 es
    precision highp float;
    precision highp int;
    precision mediump sampler2DArray;
    #define CELL_ASPECT float(\(glyphAspect))

    uint hashInt(uint a, uint b, uint c) {
        uint h = a * 0x9E3779B1u ^ b * 0x85EBCA77u ^ c * 0xC2B2AE3Du;
        h ^= h >> 15; h *= 0x2C1B3C6Du;
        h ^= h >> 12; h *= 0x297A2D39u;
        h ^= h >> 15;
        return h;
    }

    float hash01(uint a, uint b, uint c) {
        return float(hashInt(a, b, c) >> 8) / 16777216.0;
    }

    """

    static let rainVertex = common + """
    uniform mat4 camera;
    uniform vec3 trailColour, accent;
    uniform vec2 facing;       // sine and cosine of the camera's yaw
    uniform float depth;       // how far the camera can see
    uniform float halfWidth;   // columns stand this far to each side of the view
    uniform float sideways;    // how far the camera has drifted to the right
    uniform float rise;        // moves the rain as the camera climbs
    uniform float travel;      // progress through the current lap, 0 to 1
    uniform float fallen;      // how long the rain has been falling
    uniform uint lap, columns, repeats, seed;

    out vec2 cell;             // across the column (0 to 1), and down it in rows
    flat out float light;
    flat out vec3 colour;
    flat out uint id;
    flat out int drop;         // which of the two drops this stretch belongs to
    flat out ivec2 front;      // for each of the two drops: its leading row,
    flat out ivec2 cycle;      // rows between repeats,
    flat out vec2 trail;       // and trail length

    // The share of columns present at a place along the flight, from 0.3 to 1. It depends on the
    // place and not the time, so a column never appears or vanishes in view.
    float rainDensity(float place) {
        float broad = sin(6.2832 * (place / 3.7 + hash01(seed, 4u, 0u)));
        float narrow = sin(6.2832 * (place / 0.9 + hash01(seed, 5u, 0u)));
        float wave = 0.5 + 0.31 * broad + 0.19 * narrow;
        return 0.3 + 0.7 * wave * wave;
    }

    // The part of an upright line at this place that is in view, from its bottom to its top.
    vec2 visibleHeights(vec2 place, float reach) {
        vec4 middle = camera * vec4(place.x, 0.0, place.y, 1.0);
        vec4 up = camera[1];
        float bottom = (-middle.w - middle.y) / (up.y + up.w), top = (middle.w - middle.y) / (up.y - up.w);
        vec4 low = middle + up * bottom, high = middle + up * top;
        float margin = reach * length(vec3(camera[0].x, camera[1].x, camera[2].x));
        bool isLeft = low.x < -low.w - margin && high.x < -high.w - margin;
        bool isRight = low.x > low.w + margin && high.x > high.w + margin;
        if (isLeft || isRight || max(low.w, high.w) <= 0.0) return vec2(0.0);
        return vec2(bottom, top);
    }

    // Each instance is one lit stretch of a column: a drop with its trail. The dark parts are never drawn.
    void main() {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);   // off screen unless the stretch is needed
        cell = vec2(0.0); light = 0.0; colour = vec3(0.0); id = 0u; drop = 0;
        front = ivec2(0); cycle = ivec2(1); trail = vec2(1.0);
        uint stretches = 2u * repeats;
        uint stretch = uint(gl_InstanceID) % stretches, index = uint(gl_InstanceID) / stretches;

        // Once the camera passes a column, it returns in the distance with a new id.
        float along = (float(index) + hash01(index, seed, 1u)) / float(columns) - travel;
        uint round = lap;
        if (along < 0.0) { along += 1.0; round += 1u; }
        id = hashInt(index, round, seed);
        if (hash01(id, seed, 6u) >= rainDensity(float(int(round)) + (float(index) + 0.5) / float(columns))) return;

        // Golden ratio steps spread the columns evenly; the hash hides the pattern.
        float across = fract(float(index * 0x9E3779B9u) / 4294967296.0 + 0.05 * hash01(id, seed, 2u) + hash01(round, seed, 3u));
        float ahead = along * depth;
        float centre = ahead * facing.x / facing.y;   // the middle of the view at this depth
        across = fract(across - (sideways + centre) / (2.0 * halfWidth));
        vec2 place = vec2((across * 2.0 - 1.0) * halfWidth + centre, ahead);

        // Fade in from the distance, and fade out before a column fills the screen.
        bool isAccent = hash01(id, seed, 8u) < 0.05;
        light = min((isAccent ? 2.6 : 2.1) * pow(1.0 - along, 1.1), 1.0) * smoothstep(0.03, 0.10, along);
        if (light <= 0.0) return;
        vec2 heights = visibleHeights(place, 0.5);
        if (heights.x >= heights.y) return;
        // The rows in view, and one more at each end for the corners of a leaning column.
        float first = 2047.0 - (heights.y - rise) / CELL_ASPECT;
        float last = 2049.0 - (heights.x - rise) / CELL_ASPECT;

        for (int i = 0; i < 2; i++) {
            uint k = seed + uint(i) * 101u;
            float speed = mix(5.0, 17.0, hash01(id, k, 1u));
            trail[i] = mix(10.0, 34.0, hash01(id, k, 2u));
            cycle[i] = int(mix(60.0, 120.0, hash01(id, k, 3u)));
            front[i] = int(fallen * speed + hash01(id, k, 4u) * float(cycle[i]));
        }

        // Find the lowest repeat of this drop that is in view, then count upwards.
        drop = int(stretch % 2u);
        int gap = cycle[drop], rows = int(ceil(trail[drop]));
        int lowest = front[drop] - gap * int(floor((float(front[drop] - rows + 1) - last) / float(gap)) + 1.0);
        int leading = lowest - gap * int(stretch / 2u);
        if (float(leading + 1) <= first) return;

        float side = float(gl_VertexID & 1);
        float row = gl_VertexID < 2 ? min(float(leading + 1), last) : max(float(leading - rows + 1), first);
        vec3 world = vec3(place.x, (2048.0 - row) * CELL_ASPECT + rise, place.y);
        world.xz += (side - 0.5) * vec2(facing.y, -facing.x);   // turn to face the camera
        gl_Position = camera * vec4(world, 1.0);
        cell = vec2(side, row);
        colour = isAccent ? accent : trailColour;
    }
    """

    static let rainFragment = common + """
    uniform sampler2DArray atlas;
    uniform float time, fade;
    uniform uint seed, glyphs;

    in vec2 cell;
    flat in float light;
    flat in vec3 colour;
    flat in uint id;
    flat in int drop;
    flat in ivec2 front, cycle;
    flat in vec2 trail;
    out vec4 result;

    // How bright one drop makes a row. Exactly 1 means that the row leads the drop.
    float dropGlow(int row, int i) {
        int behind = (front[i] - row) % cycle[i];
        float d = float(behind < 0 ? behind + cycle[i] : behind);
        if (d < 0.5) return 1.0;
        return d < trail[i] ? pow(1.0 - d / trail[i], 1.4) : 0.0;
    }

    void main() {
        float rowsPerPixel = fwidth(cell.y);
        float lod = max(log2(rowsPerPixel * float(textureSize(atlas, 0).y)), 0.0);
        int row = int(cell.y);
        vec2 uv = vec2(cell.x, fract(cell.y));

        // Where both drops light the same row, only the brighter one draws it.
        float glow = dropGlow(row, drop), rival = dropGlow(row, 1 - drop);
        if (glow <= 0.0 || rival > glow || (rival == glow && drop == 1)) discard;
        float head = glow == 1.0 ? 1.0 : 0.0;

        // Each cell swaps its character at its own pace; a few change quickly.
        float pick = hash01(id, uint(row), seed + 7u);
        float rate = pick > 0.93 ? 9.0 : mix(0.2, 1.4, pick);
        uint glyph = hashInt(id + uint(row), uint(time * rate + pick * 50.0), seed) % glyphs;

        float sharp = textureLod(atlas, vec3(uv, float(glyph)), lod).r;
        float soft = textureLod(atlas, vec3(uv, float(glyph)), clamp(lod + 2.5, 4.5, 5.0)).r;
        vec2 edge = smoothstep(0.0, 0.25, uv) * smoothstep(0.0, 0.25, 1.0 - uv);
        soft *= edge.x * edge.y;   // stops the glow ending in a hard box

        vec3 tint = mix(colour * (0.25 + 0.75 * glow), 0.85 + 0.15 * colour, head);
        result = vec4((tint * sharp * glow + colour * soft * glow * (0.30 + 0.60 * head)) * light * fade, 1.0);
        result.rgb *= mix(0.65, 1.0, smoothstep(3.0, 8.0, 1.0 / rowsPerPixel));   // tiny characters would shimmer
    }
    """
}
