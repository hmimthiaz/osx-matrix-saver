#import <ScreenSaver/ScreenSaver.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <simd/simd.h>

// Must match the Uniforms struct in the shader below.
typedef struct {
    vector_float2 cell;   // character cell size in pixels
    float rows;           // rows on screen
    float time;
    float fade;
    float lod;            // mip level for sharp glyphs
    uint32_t seed;
    uint32_t glyphs;
} Uniforms;

static const int kGlyphW = 64;
static const int kGlyphH = 96;

// The whole effect is computed per pixel on the GPU, so CPU use stays tiny.
static NSString *const kShader = @R"MSL(
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 cell;
    float rows;
    float time;
    float fade;
    float lod;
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

vertex float4 rainVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return float4(p * 2.0 - 1.0, 0.0, 1.0);
}

fragment float4 rainFragment(float4 pos [[position]],
                             constant Uniforms &u [[buffer(0)]],
                             texture2d_array<float> atlas [[texture(0)]]) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);

    float2 grid = pos.xy / u.cell;
    uint col = uint(grid.x);
    uint row = uint(grid.y);
    float2 uv = fract(grid);
    uv.x = 1.0 - uv.x;   // mirrored characters

    float glow = 0.0;
    float head = 0.0;
    for (uint i = 0; i < 2; i++) {
        uint k = u.seed + i * 101u;
        float speed = mix(5.0, 17.0, hash01(col, k, 1u)) * RAIN_SPEED;
        float len = mix(10.0, 34.0, hash01(col, k, 2u));
        float cycle = u.rows + len + hash01(col, k, 3u) * u.rows;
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

    float sharp = atlas.sample(smp, uv, glyph, level(u.lod)).r;
    float soft = atlas.sample(smp, uv, glyph, level(u.lod + 2.5)).r;

    float3 trail = float3(RAIN_COLOUR);
    float3 tint = mix(trail * (0.25 + 0.75 * glow), float3(0.85, 1.0, 0.90), head);
    float3 colour = tint * sharp * glow + trail * soft * glow * (0.30 + 0.60 * head);
    return float4(colour * u.fade, 1.0);
}
)MSL";

@interface MatrixSaverView : ScreenSaverView
@end

@implementation MatrixSaverView {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _atlas;
    CAMetalLayer *_metalLayer;
    CFTimeInterval _start;
    uint32_t _seed;
    uint32_t _glyphCount;
}

- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)isPreview {
    self = [super initWithFrame:frame isPreview:isPreview];
    if (self) {
        self.animationTimeInterval = 1.0 / 30.0;
        _seed = arc4random_uniform(100000);
        _start = CACurrentMediaTime();
        [self setUpMetal];
        self.wantsLayer = YES;
        _metalLayer.device = _device;   // the layer may have been made before Metal was ready

        // Since macOS 14 the host process can keep running after unlock.
        // Quit it when the screensaver ends so it does not use power.
        if (@available(macOS 14.0, *)) {
            [[NSDistributedNotificationCenter defaultCenter]
                addObserver:self
                   selector:@selector(saverWillStop:)
                       name:@"com.apple.screensaver.willstop"
                     object:nil];
        }
    }
    return self;
}

- (void)dealloc {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

- (void)saverWillStop:(NSNotification *)note {
    exit(0);
}

- (CALayer *)makeBackingLayer {
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = _device;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.framebufferOnly = YES;
    layer.opaque = YES;
    layer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
    _metalLayer = layer;
    return layer;
}

- (void)setUpMetal {
    _device = MTLCreateSystemDefaultDevice();
    if (!_device) {
        NSLog(@"MatrixSaver: no Metal device");
        return;
    }
    _queue = [_device newCommandQueue];

    NSError *error = nil;
    NSString *source = [NSString stringWithFormat:@"#define RAIN_SPEED float(%s)\n#define RAIN_COLOUR %s\n%@",
                                                  RAIN_SPEED_STR, RAIN_COLOUR_STR, kShader];
    id<MTLLibrary> library = [_device newLibraryWithSource:source options:nil error:&error];
    if (!library) {
        NSLog(@"MatrixSaver: shader failed: %@", error);
        return;
    }

    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [library newFunctionWithName:@"rainVertex"];
    desc.fragmentFunction = [library newFunctionWithName:@"rainFragment"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:desc error:&error];
    if (!_pipeline) {
        NSLog(@"MatrixSaver: pipeline failed: %@", error);
        return;
    }
    [self buildAtlas];
}

// Draws every character once into a texture array, one slice each.
- (void)buildAtlas {
    NSMutableArray<NSString *> *glyphs = [NSMutableArray array];
    for (unichar c = 0xFF66; c <= 0xFF9D; c++) {   // half-width katakana
        [glyphs addObject:[NSString stringWithCharacters:&c length:1]];
    }
    NSString *extra = @"0123456789:.=*+-<>|";
    for (NSUInteger i = 0; i < extra.length; i++) {
        [glyphs addObject:[extra substringWithRange:NSMakeRange(i, 1)]];
    }
    _glyphCount = (uint32_t)glyphs.count;

    MTLTextureDescriptor *td =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
                                                           width:kGlyphW
                                                          height:kGlyphH
                                                       mipmapped:YES];
    td.textureType = MTLTextureType2DArray;
    td.arrayLength = _glyphCount;
    td.usage = MTLTextureUsageShaderRead;
    _atlas = [_device newTextureWithDescriptor:td];

    NSFont *font = [NSFont fontWithName:@"HiraginoSans-W5" size:70]
                ?: [NSFont monospacedSystemFontOfSize:70 weight:NSFontWeightMedium];
    NSDictionary *attrs = @{ NSFontAttributeName: font,
                             NSForegroundColorAttributeName: NSColor.whiteColor };

    NSMutableData *pixels = [NSMutableData dataWithLength:kGlyphW * kGlyphH];
    CGColorSpaceRef grey = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(pixels.mutableBytes, kGlyphW, kGlyphH, 8,
                                             kGlyphW, grey, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(grey);
    if (!ctx) {
        _atlas = nil;
        return;
    }

    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    for (uint32_t i = 0; i < _glyphCount; i++) {
        CGContextSetGrayFillColor(ctx, 0, 1);
        CGContextFillRect(ctx, CGRectMake(0, 0, kGlyphW, kGlyphH));
        NSSize size = [glyphs[i] sizeWithAttributes:attrs];
        [glyphs[i] drawAtPoint:NSMakePoint((kGlyphW - size.width) / 2, (kGlyphH - size.height) / 2)
                withAttributes:attrs];
        CGContextFlush(ctx);
        [_atlas replaceRegion:MTLRegionMake2D(0, 0, kGlyphW, kGlyphH)
                  mipmapLevel:0
                        slice:i
                    withBytes:pixels.bytes
                  bytesPerRow:kGlyphW
                bytesPerImage:kGlyphW * kGlyphH];
    }
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);

    id<MTLCommandBuffer> buffer = [_queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
    [blit generateMipmapsForTexture:_atlas];
    [blit endEncoding];
    [buffer commit];
}

- (void)drawRect:(NSRect)rect {
    // Everything is drawn by Metal.
}

- (void)animateOneFrame {
    if (!_pipeline || !_atlas || !_metalLayer) return;

    CGFloat scale = self.window.backingScaleFactor;
    if (scale <= 0) scale = NSScreen.mainScreen.backingScaleFactor;
    if (scale <= 0) scale = 2.0;
    CGSize size = CGSizeMake(floor(self.bounds.size.width * scale),
                             floor(self.bounds.size.height * scale));
    if (size.width < 1 || size.height < 1) return;
    if (!CGSizeEqualToSize(_metalLayer.drawableSize, size)) {
        _metalLayer.contentsScale = scale;
        _metalLayer.drawableSize = size;
    }

    @autoreleasepool {
        id<CAMetalDrawable> drawable = [_metalLayer nextDrawable];
        if (!drawable) return;

        // Smaller characters in the little System Settings preview.
        CGFloat width = self.bounds.size.width < 600 ? 6.0 : RAIN_CELL_WIDTH;
        float cellW = (float)round(width * scale);
        float cellH = (float)round(width * 1.5 * scale);
        float time = (float)(CACurrentMediaTime() - _start);

        Uniforms u;
        u.cell = (vector_float2){ cellW, cellH };
        u.rows = ceilf((float)size.height / cellH);
        u.time = time;
        u.fade = fminf(time / 1.5f, 1.0f);
        u.lod = fmaxf(log2f((float)kGlyphH / cellH), 0.0f);
        u.seed = _seed;
        u.glyphs = _glyphCount;

        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = drawable.texture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;

        id<MTLCommandBuffer> buffer = [_queue commandBuffer];
        id<MTLRenderCommandEncoder> enc = [buffer renderCommandEncoderWithDescriptor:pass];
        [enc setRenderPipelineState:_pipeline];
        [enc setFragmentBytes:&u length:sizeof(u) atIndex:0];
        [enc setFragmentTexture:_atlas atIndex:0];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [enc endEncoding];
        [buffer presentDrawable:drawable];
        [buffer commit];
    }
}

- (BOOL)hasConfigureSheet { return NO; }
- (NSWindow *)configureSheet { return nil; }

@end
