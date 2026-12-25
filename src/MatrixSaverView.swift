import Metal
import QuartzCore
import ScreenSaver

// Must match the Uniforms struct in the shader below.
private struct Uniforms {
    var cell: SIMD2<Float>   // normal character cell size in pixels
    var height: Float        // screen height in pixels
    var time: Float
    var fade: Float
    var seed: UInt32
    var glyphs: UInt32
}

private let glyphWidth = 64
private let glyphHeight = 80

private let shaderSettings = """
#define RAIN_SPEED float(\(Config.speed))
#define RAIN_SIZE_VARIATION float(\(Config.sizeVariation))
#define RAIN_COLOUR \(Config.trail.x), \(Config.trail.y), \(Config.trail.z)

"""

// The whole effect is computed per pixel on the GPU, so CPU use stays tiny.
private let shader = #"""
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 cell;
    float height;
    float time;
    float fade;
    uint seed;
    uint glyphs;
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

// The screen is split into blocks three normal columns wide. Each row here is one way to
// fill a block, in twelfths of its width, so mixed sizes always fit without overlapping.
constant uint kLayouts[7][4] = {
    {4, 4, 4, 0},   // normal size
    {6, 6, 0, 0},
    {3, 3, 6, 0},
    {6, 3, 3, 0},
    {8, 4, 0, 0},
    {4, 8, 0, 0},
    {3, 3, 3, 3},
};

vertex float4 rainVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return float4(p * 2.0 - 1.0, 0.0, 1.0);
}

fragment float4 rainFragment(float4 pos [[position]],
                             constant Uniforms &u [[buffer(0)]],
                             texture2d_array<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);

    float blockWidth = u.cell.x * 3.0;
    uint block = uint(pos.x / blockWidth);
    float x = fract(pos.x / blockWidth) * 12.0;
    bool varied = hash01(block, u.seed, 11u) < RAIN_SIZE_VARIATION;
    uint layout = varied ? 1u + hashInt(block, u.seed, 12u) % 6u : 0u;

    uint slot = 0;
    float left = 0.0;
    while (slot < 3 && x >= left + float(kLayouts[layout][slot])) {
        left += float(kLayouts[layout][slot]);
        slot++;
    }
    float units = float(kLayouts[layout][slot]);
    float cellHeight = u.cell.y * units / 4.0;
    float rows = ceil(u.height / cellHeight);
    float lod = max(log2(float(atlas.get_height()) / cellHeight), 0.0);

    uint col = block * 4u + slot;
    uint row = uint(pos.y / cellHeight);
    float2 uv = float2((x - left) / units, fract(pos.y / cellHeight));
    uv.x = 1.0 - uv.x;   // mirrored characters

    float glow = 0.0;
    float head = 0.0;
    for (uint i = 0; i < 2; i++) {
        uint k = u.seed + i * 101u;
        float speed = mix(5.0, 17.0, hash01(col, k, 1u)) * RAIN_SPEED;
        float len = mix(10.0, 34.0, hash01(col, k, 2u));
        float cycle = rows + len + hash01(col, k, 3u) * rows;
        float t = u.time * speed + hash01(col, k, 4u) * cycle;
        float d = floor(fmod(t, cycle)) - float(row);
        if (d >= 0.0 && d < len) {
            glow = max(glow, pow(1.0 - d / len, 1.4));
            if (d < 0.5) head = 1.0;
        }
    }

    // Each cell swaps its character at its own pace; a few change quickly.
    float pick = hash01(col, row, u.seed + 7u);
    float rate = pick > 0.93 ? 9.0 : mix(0.2, 1.4, pick);
    uint tick = uint(u.time * rate + pick * 50.0);
    uint glyph = hashInt(col * 4099u + row, tick, u.seed) % u.glyphs;

    float sharp = atlas.sample(smp, uv, glyph, level(lod)).r;
    float soft = atlas.sample(smp, uv, glyph, level(lod + 2.5)).r;

    float3 trail = float3(RAIN_COLOUR);
    float3 tint = mix(trail * (0.25 + 0.75 * glow), float3(0.85, 1.0, 0.90), head);
    float3 colour = tint * sharp * glow + trail * soft * glow * (0.30 + 0.60 * head);
    return float4(colour * u.fade, 1.0);
}
"""#

// The Objective-C name must match NSPrincipalClass in Info.plist.
@objc(MatrixSaverView)
final class MatrixSaverView: ScreenSaverView {
    private let device = MTLCreateSystemDefaultDevice()
    private let start = CACurrentMediaTime()
    private let seed = UInt32.random(in: 0..<100_000)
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
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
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

        let font = NSFont(name: "HiraginoSans-W5", size: 56)
            ?? .monospacedSystemFont(ofSize: 56, weight: .medium)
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

        // Smaller characters in the little System Settings preview.
        let width = bounds.width < 600 ? 6 : Config.cellWidth
        let cellWidth = Float((width * scale).rounded())
        let cellHeight = (cellWidth * Float(glyphHeight) / Float(glyphWidth)).rounded()
        let time = Float(CACurrentMediaTime() - start)
        var uniforms = Uniforms(
            cell: SIMD2(cellWidth, cellHeight),
            height: Float(size.height),
            time: time,
            fade: min(time / 1.5, 1),
            seed: seed,
            glyphs: glyphCount)

        guard let drawable = metalLayer.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store

        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(atlas, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
}
