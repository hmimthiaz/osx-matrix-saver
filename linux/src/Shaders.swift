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

    // The remainder from 0 up. OpenGL ES leaves % undefined for negative numbers.
    int wrapped(int value, int size) {
        return value >= 0 ? value % size : size - 1 - (-value - 1) % size;
    }

    // A few columns are agents: gold, whatever colour the rain is.
    const vec3 agentColour = vec3(1.0, 0.80, 0.22);

    """

    // The bullet's path, and the drops it knocks characters out of.
    private static let shot = """
    // Laid out like ShotUniforms, which explains the parts.
    struct Shot {
        vec2 origin, facing;
        float start, speed, height, tilt, away, size, gap, force, release, age, fallen, fallRate;
        bool isGold;
        uint seed;
    };
    uniform Shot shot;
    const int shotRows = \(Shot.rowsPerColumn);

    // How bright one drop makes a row. Exactly 1 means that the row leads the drop.
    float dropGlow(int row, int front, int cycle, float trail) {
        float d = float(wrapped(front - row, cycle));
        if (d < 0.5) return 1.0;
        return d < trail ? pow(1.0 - d / trail, 1.4) : 0.0;
    }

    // A place as seen from where the bullet's line was fixed: the slope across, and how far ahead.
    vec2 shotView(vec2 place) {
        vec2 from = place - shot.origin;
        float ahead = dot(from, shot.facing);
        return vec2((from.x * shot.facing.y - from.y * shot.facing.x) / max(ahead, 0.01), ahead);
    }

    struct Hit {
        float age;     // the shot's age when it reached this character, or -1 if it never does
        float above;   // how far above the bullet's line it is, as a slope
    };

    Hit findHit(vec2 view, float y, uint id, int row) {
        Hit hit = Hit(-1.0, 0.0);
        if (view.y < 1.0) return hit;
        // The nearest point of the line, which is not straight below when the bullet flies at an angle.
        float up = y / view.y - shot.height - shot.tilt * view.x;
        float stretch = 1.0 + shot.tilt * shot.tilt;
        float nearest = view.x + up * shot.tilt / stretch;
        hit.above = up / sqrt(stretch);
        // A ragged edge, and never more rows than there is debris for.
        float gap = shot.gap * (0.45 + 0.55 * hash01(id, uint(row) / 2u, shot.seed));
        gap = min(gap, 0.45 * float(shotRows) * CELL_ASPECT / (view.y * sqrt(stretch)));
        // The characters furthest from the line go last, so the gap opens in a cone.
        if (abs(hit.above) < gap) hit.age = (nearest - shot.start) / shot.speed + 1.6 * abs(hit.above);
        return hit;
    }

    // The way the bullet flies, across and up.
    vec2 shotDirection() { return normalize(vec2(1.0, shot.tilt)) * sign(shot.speed); }

    // Debris drifts while time is slow, then speeds up with everything else. Must match Shot in Swift.
    float debrisClock(float age) {
        float late = max(age - shot.release, 0.0);
        return 0.32 * age + 0.68 * (late < 1.0 ? 0.5 * late * late : late - 0.5);
    }

    """

    // Draws one character, for the fragment shaders.
    private static let character = """
    uniform sampler2DArray atlas;
    uniform float time, fade;
    uniform uint seed, glyphs;
    out vec4 result;

    // `glow` is how bright it is and `head` how white.
    void drawCharacter(uint id, int row, vec2 uv, float lod, float glow, float head, vec3 colour, float light) {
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
    }

    """

    // Each instance is one ScreenCharacter.
    static let screenVertex = common + """
    uniform vec3 trailColour;
    layout(location = 0) in vec2 centre;
    layout(location = 1) in vec2 size;
    layout(location = 2) in uint glyph;
    layout(location = 3) in vec4 lightWhiteMirroredAngle;
    out vec2 uv;
    flat out vec3 colour;
    flat out uint id;

    void main() {
        float light = lightWhiteMirroredAngle.x, white = lightWhiteMirroredAngle.y, angle = lightWhiteMirroredAngle.w;
        vec2 side = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
        vec2 q = (side - 0.5) * vec2(1.0, CELL_ASPECT);
        q = vec2(q.x * cos(angle) - q.y * sin(angle), q.x * sin(angle) + q.y * cos(angle));
        gl_Position = vec4(centre + q / vec2(1.0, CELL_ASPECT) * size, 0.0, 1.0);
        uv = vec2(lightWhiteMirroredAngle.z > 0.5 ? 1.0 - side.x : side.x, 1.0 - side.y);
        colour = mix(trailColour, 0.85 + 0.15 * trailColour, white) * light;
        id = glyph;
    }
    """

    static let screenFragment = common + """
    uniform sampler2DArray atlas;
    in vec2 uv;
    flat in vec3 colour;
    flat in uint id;
    out vec4 result;

    void main() {
        float sharp = texture(atlas, vec3(uv, float(id))).r;
        float soft = textureLod(atlas, vec3(uv, float(id)), 4.5).r;
        vec2 edge = smoothstep(0.0, 0.25, uv) * smoothstep(0.0, 0.25, 1.0 - uv);
        result = vec4(colour * (sharp + 0.35 * soft * edge.x * edge.y), 1.0);
    }
    """

    // Each instance is one character on the surface of a box or a ball.
    static let surpriseVertex = common + """
    uniform mat4 camera;
    uniform vec3 trailColour;
    uniform vec2 facing;
    uniform float depth, fade;
    uniform uint glyphs;
    uniform vec3 centre;      // relative to the camera
    uniform vec3 axis;        // it turns around this
    uniform vec3 push;        // how far a bullet carries the characters
    uniform float age;        // seconds since it appeared
    uniform float fuse;       // the age at which it explodes
    uniform float spin;       // how fast it turns, in radians a second
    uniform float force;      // how far the characters fly
    uniform float squeeze;    // how much it shrinks just before it explodes
    uniform bool isBall;      // a golden ball, or a box
    uniform uint sideCount;   // characters along each edge of a box
    uniform uint count;       // characters in total
    uniform uint surpriseSeed;
    out vec2 uv;
    flat out vec3 colour;
    flat out uint id;

    vec3 rotated(vec3 p, vec3 axis, float angle) {
        return p * cos(angle) + cross(axis, p) * sin(angle) + axis * dot(axis, p) * (1.0 - cos(angle));
    }

    void main() {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);   // off screen unless the character is needed
        uv = vec2(0.0);
        colour = vec3(0.0);
        id = 0u;
        uint index = uint(gl_InstanceID);

        // Find the character's place, whether it is on an edge, and which way its faces point.
        float turn = age * spin;
        float tighten = 1.0 - squeeze * smoothstep(fuse - 0.5, fuse, age);
        vec3 p;
        float towardsCamera = 0.0;   // 1 when a face points straight at the camera
        bool edge = false;
        if (isBall) {
            // Golden angle steps spread the characters evenly over the ball.
            float y = 1.0 - 2.0 * (float(index) + 0.5) / float(count);
            float around = float(index) * 2.399963;
            vec3 normal = vec3(sqrt(1.0 - y * y) * vec2(cos(around), sin(around)), y).xzy;
            float radius = CELL_ASPECT * sqrt(float(count) / 12.566);
            normal = rotated(normal, axis, turn);
            p = normal * radius * tighten;
            towardsCamera = dot(normal, -normalize(centre + p));
        } else {
            uint last = sideCount - 1u;
            uvec3 place = uvec3(index % sideCount, (index / sideCount) % sideCount, index / (sideCount * sideCount));
            p = (vec3(place) - float(last) * 0.5) * CELL_ASPECT * tighten;
            p = rotated(p, axis, turn);
            vec3 towards = -normalize(centre + p);
            uint faces = 0u;
            for (int i = 0; i < 3; i++) {
                if (place[i] != 0u && place[i] != last) continue;
                faces++;
                vec3 normal = vec3(0.0);
                normal[i] = place[i] == 0u ? -1.0 : 1.0;
                towardsCamera = max(towardsCamera, dot(rotated(normal, axis, turn), towards));
            }
            if (faces == 0u) return;   // inside the box
            edge = faces > 1u;
        }

        float chance = hash01(index, surpriseSeed, 1u);
        float gone = max(age - fuse, 0.0);

        // Characters burst outwards, slow down and start to fall.
        vec3 jitter = vec3(chance, hash01(index, surpriseSeed, 2u), hash01(index, surpriseSeed, 3u)) - 0.5;
        vec3 outwards = normalize(p + jitter * float(sideCount));
        p += outwards * force * mix(8.0, 34.0, hash01(index, surpriseSeed, 4u)) * (1.0 - exp(-1.6 * gone));
        p += push * mix(0.4, 1.4, hash01(index, surpriseSeed, 5u)) * (1.0 - exp(-1.6 * gone));
        p.y -= 1.5 * gone * gone;

        vec3 middle = centre + p;
        float along = middle.z / depth;
        if (along <= 0.0 || along >= 1.0) return;

        float appear = smoothstep(chance, chance + 0.3, age);
        float remaining = 1.0 - smoothstep(0.4, 1.6 + chance, gone);
        float flash = gone > 0.0 ? exp(-4.0 * gone) : 0.0;
        // Only the near side shows. Boxes have bright edges, and balls a bright rim.
        float inner = isBall ? 0.2 + 0.8 * pow(1.0 - clamp(towardsCamera, 0.0, 1.0), 1.5) : 0.12 + 0.45 * towardsCamera;
        float shade = smoothstep(0.0, 0.12, towardsCamera) * (edge ? 1.0 : inner);
        float light = mix(shade, 0.9, min(gone * 5.0, 1.0)) + flash;
        light *= appear * remaining * min(1.5 * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.02, 0.06, along) * fade;

        // Characters are flat, so they face the camera. They tumble once they fly.
        vec2 side = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
        float tumble = gone * jitter.y * 6.0;
        vec2 q = (side - 0.5) * vec2(1.0, CELL_ASPECT);
        q = vec2(q.x * cos(tumble) - q.y * sin(tumble), q.x * sin(tumble) + q.y * cos(tumble));
        middle += vec3(facing.y, 0.0, -facing.x) * q.x + vec3(0.0, 1.0, 0.0) * q.y;

        gl_Position = camera * vec4(middle, 1.0);
        uv = vec2(1.0 - side.x, 1.0 - side.y);   // mirrored characters
        vec3 base = isBall ? agentColour : trailColour;
        colour = mix(base, 0.85 + 0.15 * base, max(flash, edge ? 0.5 : 0.0)) * light;
        id = hashInt(index, uint(age * mix(0.5, 6.0, chance) + chance * 9.0), surpriseSeed) % glyphs;
    }
    """

    // Characters that the bullet knocks out of the rain. Each column has shotRows instances, one for each
    // row that could be hit.
    static let debrisVertex = common + shot + """
    uniform mat4 camera;
    uniform vec3 trailColour, origin;
    uniform vec2 facing;
    uniform float depth, fade;
    uniform uint seed, glyphs;
    layout(location = 0) in vec2 place;
    layout(location = 1) in uint column;
    out vec2 uv;
    flat out vec3 colour;
    flat out uint id;

    // How bright a row was when the bullet came: the brighter of the column's two drops.
    float rowGlow(int row, float fallen) {
        float glow = 0.0;
        for (uint i = 0u; i < 2u; i++) {
            uint k = seed + i * 101u;
            float speed = mix(5.0, 17.0, hash01(column, k, 1u));
            float trail = mix(10.0, 34.0, hash01(column, k, 2u));
            int cycle = int(mix(60.0, 120.0, hash01(column, k, 3u)));
            int front = int(fallen * speed + hash01(column, k, 4u) * float(cycle));
            glow = max(glow, dropGlow(row, front, cycle, trail));
        }
        return glow;
    }

    void main() {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);   // off screen unless the character is needed
        uv = vec2(0.0);
        colour = vec3(0.0);
        id = 0u;
        vec2 view = shotView(place);
        if (view.y < 1.0) return;

        float line = (shot.height + shot.tilt * view.x) * view.y;
        int row = int(2048.0 - (line - origin.y) / CELL_ASPECT) + gl_InstanceID % shotRows - shotRows / 2;
        float y = (2047.5 - float(row)) * CELL_ASPECT + origin.y;
        Hit hit = findHit(view, y, column, row);
        if (hit.age < 0.0 || shot.age <= hit.age) return;
        float glow = rowGlow(row, shot.fallen + shot.fallRate * hit.age);
        if (glow <= 0.0) return;

        float gone = debrisClock(shot.age) - debrisClock(hit.age);
        float chance = hash01(column, uint(row), shot.seed + 1u);
        float remaining = 1.0 - smoothstep(0.9, 1.8 + chance, gone);
        if (remaining <= 0.0) return;

        // Thrown along with the bullet and away from its line, hardest close to it.
        vec3 jitter = vec3(chance, hash01(column, uint(row), shot.seed + 2u), hash01(column, uint(row), shot.seed + 3u)) - 0.5;
        float close = 1.0 - abs(hit.above) / shot.gap;
        vec3 thrown = vec3(0.10 + 0.45 * close * (0.6 + jitter.x),
                           sign(hit.above) * (0.06 + 0.16 * close) + 0.22 * jitter.y, 0.35 * jitter.z);
        vec2 direction = shotDirection(), upwards = normalize(vec2(-shot.tilt, 1.0));
        thrown.xy = thrown.x * direction + thrown.y * upwards;
        thrown *= shot.force * view.y * (1.0 - exp(-1.7 * gone));
        thrown.y -= 0.09 * view.y * gone * gone;
        vec3 centre = vec3(place.x, y, place.y);
        centre.xz += thrown.x * vec2(shot.facing.y, -shot.facing.x) + thrown.z * shot.facing;
        centre.y += thrown.y;
        float along = centre.z / depth;
        if (along <= 0.0 || along >= 1.0) return;

        vec2 side = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
        float spin = gone * jitter.y * 14.0 * shot.force;
        vec2 q = (side - 0.5) * vec2(1.0, CELL_ASPECT);
        q = vec2(q.x * cos(spin) - q.y * sin(spin), q.x * sin(spin) + q.y * cos(spin));
        centre += vec3(facing.y, 0.0, -facing.x) * q.x + vec3(0.0, 1.0, 0.0) * q.y;
        gl_Position = camera * vec4(centre, 1.0);
        uv = vec2(1.0 - side.x, 1.0 - side.y);

        float flash = shot.force * exp(-11.0 * gone);
        float light = (max(1.5 * glow, 0.5) + flash) * remaining * fade;
        light *= min(1.5 * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.03, 0.10, along);
        vec3 base = hash01(column, seed, 8u) < 0.033 ? agentColour : trailColour;
        colour = mix(base, 0.85 + 0.15 * base, min(max(flash, glow == 1.0 ? 1.0 : 0.0), 1.0)) * light;
        id = hashInt(column + uint(row), uint(gone * 5.0 + chance * 9.0), seed) % glyphs;
    }
    """

    // Each instance is one character on the surface of the bullet.
    static let bulletVertex = common + shot + """
    uniform mat4 camera;
    uniform vec3 trailColour;
    uniform uint glyphs;
    out vec2 uv;
    flat out vec3 colour;
    flat out uint id;
    const uint alongCount = 16u;   // characters along the bullet
    const uint roundCount = 14u;   // and round it

    void main() {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        uv = vec2(0.0);
        colour = vec3(0.0);
        id = 0u;
        uint index = uint(gl_InstanceID);
        float whole = shot.size * shot.away;
        float size = whole / float(alongCount);
        float place = (float(index % alongCount) + 0.5) / float(alongCount);   // 0 at the tail, 1 at the tip
        float taper = clamp((place - 0.5) / 0.5, 0.0, 1.0);
        float width = sqrt(1.0 - taper * taper);
        float radius = 0.16 * whole * width;
        float angle = 6.2832 * (float(index / alongCount) + 0.5 * float(index % 2u)) / float(roundCount) + shot.age * 2.2;
        float towardsCamera = -cos(angle);   // 1 towards the camera
        if (towardsCamera <= 0.0) return;

        float tip = shot.start + shot.speed * shot.age;
        vec2 across = vec2(tip, shot.height + shot.tilt * tip) * shot.away;
        across -= shotDirection() * (1.0 - place) * whole;
        across += normalize(vec2(-shot.tilt, 1.0)) * sin(angle) * radius;
        vec2 side = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
        across += (side - 0.5) * vec2(1.0, CELL_ASPECT) * size * 1.15 * max(width, 0.45);
        float ahead = shot.away + cos(angle) * radius;
        vec2 ground = shot.origin + across.x * vec2(shot.facing.y, -shot.facing.x) + ahead * shot.facing;
        gl_Position = camera * vec4(ground.x, across.y, ground.y, 1.0);
        uv = vec2(1.0 - side.x, 1.0 - side.y);

        // Lit from above, with a white-hot tip and a bright band where the case would end.
        float lit = 0.35 + 0.65 * clamp(0.5 * towardsCamera + 0.7 * sin(angle), 0.0, 1.0);
        bool band = index % alongCount == 3u;
        float hot = max(smoothstep(0.75, 1.0, place), band ? 0.7 : 0.0);
        vec3 base = shot.isGold ? agentColour : trailColour;
        colour = mix(base, 0.85 + 0.15 * base, hot) * max(lit, hot) * 1.3;   // not dimmed with the rain behind the time
        id = hashInt(index, uint(shot.age * 3.0 + hash01(index, shot.seed, 5u) * 9.0), shot.seed) % glyphs;
    }
    """

    static let surpriseFragment = common + """
    uniform sampler2DArray atlas;
    in vec2 uv;
    flat in vec3 colour;
    flat in uint id;
    out vec4 result;

    void main() { result = vec4(colour * texture(atlas, vec3(uv, float(id))).r, 1.0); }
    """

    // Each instance is one lit stretch of a column, laid out like RainStretch.
    static let rainVertex = common + shot + """
    uniform mat4 camera;
    uniform vec3 trailColour;
    uniform vec3 origin;       // its height moves the rain as the camera climbs
    uniform vec2 facing;       // sine and cosine of the camera's yaw

    layout(location = 0) in vec4 placeAndRows;
    layout(location = 1) in vec2 trailLengths;
    layout(location = 2) in ivec4 frontAndCycle;
    layout(location = 3) in vec2 lightAndGold;
    layout(location = 4) in uvec2 idAndDrop;

    out vec2 cell;             // across the column (0 to 1), and down it in rows
    flat out float light;
    flat out vec3 colour;
    flat out uint id;
    flat out int drop;         // which of the two drops this stretch belongs to
    flat out ivec2 front;      // for each of the two drops: its leading row,
    flat out ivec2 cycle;      // rows between repeats,
    flat out vec2 trail;       // and trail length
    flat out vec2 across;      // its place as the bullet sees it

    void main() {
        float side = float(gl_VertexID & 1);
        float row = gl_VertexID < 2 ? placeAndRows.z : placeAndRows.w;
        vec3 world = vec3(placeAndRows.x, (2048.0 - row) * CELL_ASPECT + origin.y, placeAndRows.y);
        world.xz += (side - 0.5) * vec2(facing.y, -facing.x);   // turn to face the camera
        gl_Position = camera * vec4(world, 1.0);
        cell = vec2(side, row);
        light = lightAndGold.x;
        colour = mix(trailColour, agentColour, lightAndGold.y);
        id = idAndDrop.x;
        drop = int(idAndDrop.y);
        front = frontAndCycle.xy;
        cycle = frontAndCycle.zw;
        trail = trailLengths;
        across = shotView(placeAndRows.xy);
    }
    """

    static let rainFragment = common + shot + character + """
    uniform vec3 origin;
    in vec2 cell;
    flat in float light;
    flat in vec3 colour;
    flat in uint id;
    flat in int drop;
    flat in ivec2 front, cycle;
    flat in vec2 trail, across;

    // Afterwards new rain falls into the gap from its top edge.
    bool isRefilled(Hit hit) {
        return shot.gap - hit.above < 0.13 * (shot.age - shot.release - 0.6 - 0.8 * hash01(id, shot.seed, 3u));
    }

    void main() {
        float lod = max(log2(fwidth(cell.y) * float(textureSize(atlas, 0).y)), 0.0);
        int row = int(cell.y);
        vec2 uv = vec2(1.0 - cell.x, fract(cell.y));   // mirrored characters

        // Where both drops light the same row, only the brighter one draws it.
        int other = 1 - drop;
        float glow = dropGlow(row, front[drop], cycle[drop], trail[drop]);
        float rival = dropGlow(row, front[other], cycle[other], trail[other]);
        if (glow <= 0.0 || rival > glow || (rival == glow && drop == 1)) { result = vec4(0.0); return; }

        if (shot.age >= 0.0) {
            Hit hit = findHit(across, (2047.5 - float(row)) * CELL_ASPECT + origin.y, id, row);
            if (hit.age >= 0.0 && shot.age > hit.age && !isRefilled(hit)) { result = vec4(0.0); return; }
        }
        drawCharacter(id, row, uv, lod, glow, glow == 1.0 ? 1.0 : 0.0, colour, light);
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
        float lod = max(log2(fwidth(cell.y) * float(textureSize(atlas, 0).y)), 0.0);
        int row = clamp(int(cell.y), 0, rows - 1);
        int behind = wrapped(front - row, cycle);

        float glow = max(exp(-0.2 * float(behind)), least);
        float head = behind == 0 ? 1.0 : 0.0;
        if (hasEnds == 1 && (row == 0 || row == rows - 1)) {   // draws the top and bottom of the wall
            glow = 1.0;
            head = max(head, 0.35);
        }
        drawCharacter(id, row, vec2(1.0 - cell.x, fract(cell.y)), lod, glow, head, colour, light);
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
        drawCharacter(id, row, uv, lod, glow, 0.0, trailColour, 0.8 * light);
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
