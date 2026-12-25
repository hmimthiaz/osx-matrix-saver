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
    var halfWidth: Float     // columns stand this far to each side
    var halfHeight: Float    // and reach this far up and down
    var travel: Float        // progress through the current lap, 0 to 1
    var time: Float
    var rainSpeed: Float
    var fade: Float
    var lap: UInt32          // how many times the camera has flown the full depth
    var columns: UInt32      // the most there can be; the shader leaves some out
    var seed: UInt32
    var glyphs: UInt32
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
    float travel;
    float time;
    float rainSpeed;
    float fade;
    uint lap;
    uint columns;
    uint seed;
    uint glyphs;
};

struct ColumnVertex {
    float4 position [[position]];
    float2 cell;                // across the column (0 to 1), and down it in rows
    float light [[flat]];
    uint id [[flat]];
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
    float place = float(lap) + (float(index) + 0.5) / float(u.columns);
    if (hash01(id, u.seed, 6u) >= rainDensity(place, u.seed)) {
        out.position = float4(2.0, 2.0, 2.0, 1.0);   // off screen, so it is never drawn
        out.cell = float2(0.0);
        out.light = 0.0;
        out.id = id;
        return out;
    }

    // Golden ratio steps spread the columns evenly; the hash hides the pattern.
    float across = fract(float(index) * 0.618034 + 0.05 * hash01(id, u.seed, 2u) + hash01(lap, u.seed, 3u));
    float side = float(corner & 1u);
    float end = float(corner >> 1u) * 2.0 - 1.0;
    float3 world = float3((across * 2.0 - 1.0) * u.halfWidth + side, end * u.halfHeight, along * u.depth);

    out.position = u.camera * float4(world, 1.0);
    out.cell = float2(side, 1024.0 - world.y / RAIN_CELL_ASPECT);
    // Fade in from the distance, and fade out before a column fills the screen.
    out.light = min(1.5 * pow(1.0 - along, 1.3), 1.0) * smoothstep(0.03, 0.10, along);
    out.id = id;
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
        uint k = u.seed + i * 101u;
        float speed = mix(5.0, 17.0, hash01(in.id, k, 1u)) * u.rainSpeed;
        float len = mix(10.0, 34.0, hash01(in.id, k, 2u));
        int cycle = int(mix(60.0, 120.0, hash01(in.id, k, 3u)));
        int front = int(u.time * speed + hash01(in.id, k, 4u) * float(cycle));
        int behind = (front - row) % cycle;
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

    float3 tint = mix(u.trail * (0.25 + 0.75 * glow), 0.85 + 0.15 * u.trail, head);
    float3 colour = tint * sharp * glow + u.trail * soft * glow * (0.30 + 0.60 * head);
    return float4(colour * in.light * u.fade, 1.0);
}
"""#

// A camera path that is different on every run. Adding waves whose lengths never line up
// gives smooth movement that does not visibly repeat.
struct CameraPath {
    private static let surges: [(size: Double, rate: Double)] = [(0.35, 0.27), (0.25, 0.61), (0.15, 0.137)]
    private let phases = (0..<6).map { _ in Double.random(in: 0..<(2 * .pi)) }

    // Distance flown, in seconds of normal-speed flight. The speed drifts between 0.25 and
    // 1.75 times normal. This is the exact sum of that speed, so it never jumps.
    func distance(at time: Double) -> Double {
        zip(Self.surges, phases).reduce(time) { total, wave in
            let (surge, phase) = wave
            return total + surge.size / surge.rate * (sin(surge.rate * time + phase) - sin(phase))
        }
    }

    func rotation(at time: Double) -> simd_quatf {
        let yaw = simd_quatf(angle: 0.10 * sway(time, rate: 0.11, phase: phases[3]), axis: [0, 1, 0])
        let pitch = simd_quatf(angle: 0.12 * sway(time, rate: 0.083, phase: phases[4]), axis: [1, 0, 0])
        let roll = simd_quatf(angle: 0.05 * sway(time, rate: 0.061, phase: phases[5]), axis: [0, 0, 1])
        return roll * pitch * yaw
    }

    // Always between -1 and 1.
    private func sway(_ time: Double, rate: Double, phase: Double) -> Float {
        Float(0.65 * sin(rate * time + phase) + 0.35 * sin(rate * 2.618 * time + phase * 3))
    }
}

// The Objective-C name must match NSPrincipalClass in Info.plist.
@objc(MatrixSaverView)
final class MatrixSaverView: ScreenSaverView {
    var settings = Settings.load(from: Settings.store)
    private var settingsWindow: NSWindow?
    private static let settingsChanged = Notification.Name("local.matrixsaver.saver.settingsChanged")

    private let device = MTLCreateSystemDefaultDevice()
    private let start = CACurrentMediaTime()
    private let seed = UInt32.random(in: 0..<100_000)
    private let path = CameraPath()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var atlas: MTLTexture?
    private var glyphCount: UInt32 = 0
    private var metalLayer: CAMetalLayer?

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
        }
    }

    @objc private func reloadSettings(_ note: Notification) {
        settings = .load(from: Settings.store)
    }

    @objc private func saverWillStop(_ note: Notification) {
        exit(0)
    }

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

    private func setUpMetal() {
        guard let device = device, let queue = device.makeCommandQueue() else {
            NSLog("MatrixSaver: no Metal device")
            return
        }
        self.queue = queue

        do {
            let library = try device.makeLibrary(source: shaderSettings + shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "rainVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "rainFragment")
            // Light adds up, so columns can be drawn in any order without sorting.
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.destinationRGBBlendFactor = .one
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("MatrixSaver: shader setup failed: %@", "\(error)")
            return
        }
        buildAtlas(device: device, queue: queue)
    }

    // Draws every character once into a texture array, one slice each.
    private func buildAtlas(device: MTLDevice, queue: MTLCommandQueue) {
        // Full-width katakana: the half-width forms are drawn narrow and look squashed.
        let katakana = "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン"
        let glyphs = (katakana + "0123456789:.=*+-<>|").map { String($0) }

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
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let cell = CGRect(x: 0, y: 0, width: glyphWidth, height: glyphHeight)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (slice, glyph) in glyphs.enumerated() {
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(cell)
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

        glyphCount = UInt32(glyphs.count)
        atlas = texture
    }

    override func draw(_ rect: NSRect) {
        // Everything is drawn by Metal.
    }

    override func animateOneFrame() {
        autoreleasepool { renderFrame() }
    }

    private func renderFrame() {
        guard let queue = queue, let pipeline = pipeline, let atlas = atlas,
              let metalLayer = metalLayer else { return }

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let size = CGSize(width: floor(bounds.width * scale), height: floor(bounds.height * scale))
        guard size.width >= 1, size.height >= 1 else { return }
        if metalLayer.drawableSize != size {
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = size
        }

        var uniforms = makeUniforms(size: size, scale: scale)

        guard let drawable = metalLayer.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store

        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(atlas, index: 0)
        encoder.drawPrimitives(
            type: .triangleStrip, vertexStart: 0, vertexCount: 4,
            instanceCount: Int(uniforms.columns))
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private func makeUniforms(size: CGSize, scale: CGFloat) -> Uniforms {
        let time = CACurrentMediaTime() - start
        let width = Float(size.width), height = Float(size.height)

        // Smaller characters in the little System Settings preview.
        let cellWidth = Float(settings.cellWidth * (bounds.width < 600 ? 0.43 : 1) * Double(scale))
        let viewSlope: Float = 0.577   // half the screen height per unit of distance: 60 degrees
        let focal = height / 2 / viewSlope
        let normalDistance = focal / cellWidth   // where characters appear at their set size
        let depth = normalDistance * 3
        let halfWidth = depth * (viewSlope * width / height * 1.15 + 0.15)

        // At normal speed, crossing the full depth takes 25 seconds.
        let laps = path.distance(at: time) * settings.flySpeed / 25
        let lap = laps.rounded(.down)

        return Uniforms(
            camera: cameraMatrix(time: time, focal: focal, width: width, height: height,
                                 near: normalDistance * 0.05),
            trail: settings.trail,
            depth: depth,
            halfWidth: halfWidth,
            halfHeight: depth * 0.9,
            travel: Float(laps - lap),
            time: Float(time),
            rainSpeed: Float(settings.rainSpeed),
            fade: Float(min(time / 1.5, 1)),
            lap: UInt32(truncatingIfNeeded: Int(lap)),
            columns: UInt32(halfWidth * 5),
            seed: seed,
            glyphs: glyphCount)
    }

    private func cameraMatrix(time: Double, focal: Float, width: Float, height: Float,
                              near: Float) -> simd_float4x4 {
        let projection = simd_float4x4(columns: (
            [2 * focal / width, 0, 0, 0],
            [0, 2 * focal / height, 0, 0],
            [0, 0, 1, 1],
            [0, 0, -near, 0]))
        return projection * simd_float4x4(path.rotation(at: time))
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
