// The rain and the corridors in OpenGL ES 3.0. Rain.swift works out where the rain is.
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

    // Draws one character, for the fragment shaders.
    private static let character = """
    uniform sampler2DArray atlas;
    uniform float time, fade;
    uniform uint seed, glyphs;
    out vec4 result;

    // `glow` is how bright it is, `head` how white, and `size` its height on screen in pixels.
    void drawCharacter(uint id, int row, vec2 uv, float lod, float glow, float head, vec3 colour, float light, float size) {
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
        result.rgb *= mix(0.65, 1.0, smoothstep(3.0, 8.0, size));   // tiny characters would shimmer
    }

    """

    // Each instance is one ScreenGlyph.
    static let screenVertex = common + """
    uniform float aspect;
    layout(location = 0) in vec2 centre;
    layout(location = 1) in vec2 size;
    layout(location = 2) in vec4 colourAndLight;
    layout(location = 3) in float angle;
    layout(location = 4) in uint glyph;
    out vec2 uv;
    flat out vec4 tint;
    flat out uint id;

    void main() {
        uv = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
        vec2 corner = (uv - 0.5) * vec2(1.0, -1.0) * size;
        float s = sin(angle), c = cos(angle);
        vec2 place = centre + vec2(corner.x * c - corner.y * s, corner.x * s + corner.y * c);
        gl_Position = vec4(place.x / aspect, place.y, 0.0, 1.0);
        tint = colourAndLight;
        id = glyph;
    }
    """

    static let screenFragment = common + character + """
    in vec2 uv;
    flat in vec4 tint;
    flat in uint id;

    void main() {
        float high = 1.0 / max(fwidth(uv.x) + fwidth(uv.y), 0.0001);
        drawCharacter(id, 0, uv, max(log2(160.0 / high), 0.0), 1.0, 0.0, tint.rgb, tint.a, high);
    }
    """

    // Each instance is one lit stretch of a column, laid out like RainStretch.
    static let rainVertex = common + """
    uniform mat4 camera;
    uniform vec3 trailColour, accent;
    uniform vec3 origin;       // its height moves the rain as the camera climbs
    uniform vec2 facing;       // sine and cosine of the camera's yaw

    layout(location = 0) in vec4 placeAndRows;
    layout(location = 1) in vec2 trailLengths;
    layout(location = 2) in ivec4 frontAndCycle;
    layout(location = 3) in vec2 lightAndAccent;
    layout(location = 4) in uvec2 idAndDrop;

    out vec2 cell;             // across the column (0 to 1), and down it in rows
    flat out float light;
    flat out vec3 colour;
    flat out uint id;
    flat out int drop;         // which of the two drops this stretch belongs to
    flat out ivec2 front;      // for each of the two drops: its leading row,
    flat out ivec2 cycle;      // rows between repeats,
    flat out vec2 trail;       // and trail length

    void main() {
        float side = float(gl_VertexID & 1);
        float row = gl_VertexID < 2 ? placeAndRows.z : placeAndRows.w;
        vec3 world = vec3(placeAndRows.x, (2048.0 - row) * CELL_ASPECT + origin.y, placeAndRows.y);
        world.xz += (side - 0.5) * vec2(facing.y, -facing.x);   // turn to face the camera
        gl_Position = camera * vec4(world, 1.0);
        cell = vec2(side, row);
        light = lightAndAccent.x;
        colour = mix(trailColour, accent, lightAndAccent.y);
        id = idAndDrop.x;
        drop = int(idAndDrop.y);
        front = frontAndCycle.xy;
        cycle = frontAndCycle.zw;
        trail = trailLengths;
    }
    """

    static let rainFragment = common + character + """
    in vec2 cell;
    flat in float light;
    flat in vec3 colour;
    flat in uint id;
    flat in int drop;
    flat in ivec2 front, cycle;
    flat in vec2 trail;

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
        if (glow <= 0.0 || rival > glow || (rival == glow && drop == 1)) { result = vec4(0.0); return; }
        drawCharacter(id, row, uv, lod, glow, glow == 1.0 ? 1.0 : 0.0, colour, light, 1.0 / rowsPerPixel);
    }
    """

    // Each instance is one column of a wall, laid out like StructureColumn. Unlike the rain, it stays in place.
    static let wallVertex = common + """
    uniform mat4 camera;
    uniform vec3 trailColour, origin;
    uniform vec2 facing;
    uniform float depth, fallen;
    uniform uint seed;

    layout(location = 0) in vec2 place;
    layout(location = 1) in vec2 ends;    // bottom and top
    layout(location = 2) in uvec2 kind;   // id, then style: 0 plain, 1 edge, 2 tunnel

    out vec2 cell;           // across the column (0 to 1), and down it in rows
    flat out float light;
    flat out vec3 colour;
    flat out uint id;
    flat out int rows;
    flat out int front;      // the leading row of its drop
    flat out int cycle;      // rows between drops
    flat out float least;    // how bright it stays between drops
    flat out int hasEnds;    // whether its ends are drawn bright

    void main() {
        float side = float(gl_VertexID & 1);
        bool isTop = gl_VertexID >= 2;
        vec2 middle = origin.xz + place;
        vec2 across = (side - 0.5) * vec2(facing.y, -facing.x);   // facing the camera, like the rain
        gl_Position = camera * vec4(middle.x + across.x, origin.y + (isTop ? ends.y : ends.x), middle.y + across.y, 1.0);

        id = kind.x;
        rows = int(round((ends.y - ends.x) / CELL_ASPECT));
        cell = vec2(side, isTop ? 0.0 : float(rows));
        light = min(1.5 * pow(max(1.0 - length(middle) / depth, 0.0), 1.3), 1.0) * smoothstep(2.0, 7.0, dot(middle, facing));
        cycle = int(mix(13.0, 20.0, hash01(id, seed, 1u)));
        front = int(fallen * mix(5.0, 14.0, hash01(id, seed, 2u)) + 50.0 * hash01(id, seed, 3u));
        least = kind.y == 1u ? 0.65 : kind.y == 2u ? 0.55 : 0.3;
        hasEnds = kind.y == 2u ? 0 : 1;
        colour = trailColour;
    }
    """

    static let wallFragment = common + character + """
    in vec2 cell;
    flat in float light;
    flat in vec3 colour;
    flat in uint id;
    flat in int rows, front, cycle, hasEnds;
    flat in float least;

    void main() {
        float rowsPerPixel = fwidth(cell.y);
        float lod = max(log2(rowsPerPixel * float(textureSize(atlas, 0).y)), 0.0);
        int row = clamp(int(cell.y), 0, rows - 1);
        int behind = (front - row) % cycle;
        if (behind < 0) behind += cycle;

        float glow = max(exp(-0.2 * float(behind)), least);
        float head = behind == 0 ? 1.0 : 0.0;
        if (hasEnds == 1 && (row == 0 || row == rows - 1)) {   // draws the top and bottom of the wall
            glow = 1.0;
            head = max(head, 0.35);
        }
        drawCharacter(id, row, vec2(cell.x, fract(cell.y)), lod, glow, head, colour, light, 1.0 / rowsPerPixel);
    }
    """

    // One corner of the floor, laid out like FloorCorner.
    static let floorVertex = common + """
    uniform mat4 camera;
    uniform vec3 origin;
    layout(location = 0) in vec3 corner;
    layout(location = 1) in vec2 position;   // columns from the middle, and rows from the start
    out vec2 cell;
    out vec2 place;                          // from the camera

    void main() {
        vec3 world = origin + corner;
        gl_Position = camera * vec4(world, 1.0);
        cell = position;
        place = world.xz;
    }
    """

    // Dim characters lying flat, so the walls still draw the eye.
    static let floorFragment = common + character + """
    uniform vec3 trailColour;
    uniform vec2 facing;
    uniform float depth, fallen;
    in vec2 cell;
    in vec2 place;

    void main() {
        vec2 change = fwidth(cell);
        float lod = max(log2(max(change.y * float(textureSize(atlas, 0).y), change.x * float(textureSize(atlas, 0).x))), 0.0);
        // Flat characters are squashed in the distance, so they fade out before they can shimmer.
        float light = pow(max(1.0 - length(place) / (0.75 * depth), 0.0), 1.3) * smoothstep(2.0, 7.0, dot(place, facing));
        if (light <= 0.0) { result = vec4(0.0); return; }

        uint id = hashInt(uint(int(floor(cell.x)) + 1024), seed, 21u);
        int row = int(cell.y);
        float chance = hash01(id, uint(row), 22u);
        float glow = chance < 0.6 ? 0.3 + 0.4 * chance : 0.0;

        // Now and then a soft pulse runs ahead of the camera, a little ragged at the front.
        float behind = mod(fallen * 16.0 + 5.0 * hash01(id, seed, 23u) - float(row), 70.0);
        glow = max(glow, 0.9 * exp(-0.22 * behind));
        if (glow <= 0.0) { result = vec4(0.0); return; }
        vec2 uv = vec2(fract(cell.x), 1.0 - fract(cell.y));
        drawCharacter(id, row, uv, lod, glow, 0.0, trailColour, 0.8 * light, 1.0 / change.y);
    }
    """

    // Surfaces that are never seen, but hide the characters behind them.
    static let hidingVertex = common + """
    uniform mat4 camera;
    uniform vec3 origin;
    layout(location = 0) in vec3 corner;
    void main() { gl_Position = camera * vec4(origin + corner, 1.0); }
    """

    static let hidingFragment = common + """
    out vec4 result;
    void main() { result = vec4(0.0); }
    """
}
