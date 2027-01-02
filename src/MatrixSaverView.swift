import Metal
import QuartzCore
import ScreenSaver
import simd
import SwiftUI

// The Objective-C name must match NSPrincipalClass in Info.plist.
@objc(MatrixSaverView)
final class MatrixSaverView: ScreenSaverView {
    var settings = Settings.load(from: Settings.store) {
        didSet {
            // Show some soon after the choice changes, so its effect can be seen.
            if settings.surprises != oldValue.surprises {
                nextSurprise = lastTime + 1
                nextShow = lastRealTime + 10
                nextShot = lastRealTime + 20
                quietUntil = 0
                nextStructure = lastTime + 1
            }
            if settings.surprises == .off {
                surprises = []
                show = nil
                bulletTime = nil
                takeover = nil
                structure = nil
                sight = nil
                targetAppeared = nil
            }
        }
    }
    private var lastTime = 0.0   // on the screensaver's own clock, which bullet time slows
    private var lastRealTime = 0.0   // seconds spent running, at normal speed
    private var lastMoment = CACurrentMediaTime()
    private var bulletTime: BulletTime?
    private var camera: CameraView?
    private var takeover: Takeover?
    private var sight: Shot.Sight?   // a bullet crossing the view
    private var quietUntil = 0.0   // only plain rain until then, so that things do not pile up
    private var targetAppeared: Double?   // when something appeared for the next bullet to hit
    private static let targetTime = 2.6   // how long before the bullet it appears
    private var nextShot = Double.random(in: 120...300)   // sooner than later ones, as many runs are short
    private var show: (begun: Double, act: Show)?
    private var nextShow = Double.random(in: 15...35)
    private var settingsWindow: NSWindow?
    private static let settingsChanged = Notification.Name("local.matrixsaver.saver.settingsChanged")

    private let device = MatrixSaverView.chooseDevice()
    private let seed = UInt32.random(in: 0..<100_000)
    private var path = CameraPath()
    private var progress = Progress()
    private var surprises: [Surprise] = []
    private var nextSurprise = Double.random(in: 8...25)
    private var structure: BuiltStructure?
    private static let slowestForStructures = 0.3
    private var nextStructure = Double.random(in: 5...15)   // soon, so nobody waits minutes for the first
    private var lastStructure: Structure.Kind?
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var surprisePipeline: MTLRenderPipelineState?
    private var screenPipeline: MTLRenderPipelineState?
    private var debrisPipeline: MTLRenderPipelineState?
    private var bulletPipeline: MTLRenderPipelineState?
    private var structurePipeline: MTLRenderPipelineState?
    private var floorPipeline: MTLRenderPipelineState?
    private var hidingPipeline: MTLRenderPipelineState?
    private var hidesOthers: MTLDepthStencilState?      // for surfaces that hide what is behind them
    private var canBeHidden: MTLDepthStencilState?   // for characters that can be hidden
    private var depthTexture: MTLTexture?
    private var atlas: MTLTexture?
    private var glyphCount: UInt32 = 0
    private var metalLayer: CAMetalLayer?
    private var displayLink: AnyObject?   // a CADisplayLink, which needs macOS 14
    private var lastLinkedFrame = 0.0
    private var lastDrawn = 0.0
    private var hasBeenSeen = false
    private var unseenFrames = 0   // drawn in a row without reaching the screen
    private var isSettingsPreview = false
    private static let viewSlope: Float = 0.577   // half the screen height per unit of distance: 60 degrees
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
        }
        Self.views.add(self)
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
            debrisPipeline = try makePipeline(device, library, vertex: "debrisVertex", fragment: "surpriseFragment")
            bulletPipeline = try makePipeline(device, library, vertex: "bulletVertex", fragment: "surpriseFragment")
            structurePipeline = try makePipeline(device, library, vertex: "structureVertex", fragment: "structureFragment")
            floorPipeline = try makePipeline(device, library, vertex: "floorVertex", fragment: "floorFragment")
            hidingPipeline = try makePipeline(device, library, vertex: "hidingVertex", fragment: nil)
        } catch {
            NSLog("MatrixSaver: shader setup failed: %@", "\(error)")
            return
        }
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        canBeHidden = device.makeDepthStencilState(descriptor: depth)
        depth.isDepthWriteEnabled = true
        hidesOthers = device.makeDepthStencilState(descriptor: depth)
        buildAtlas(device: device, queue: queue)
    }

    // Only needed while a frame is drawn, so on Apple chips it never takes up memory.
    private func depthTexture(for size: CGSize) -> MTLTexture? {
        let width = Int(size.width), height = Int(size.height)
        if let texture = depthTexture, texture.width == width, texture.height == height { return texture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = device?.supportsFamily(.apple1) == true ? .memoryless : .private
        depthTexture = device?.makeTexture(descriptor: descriptor)
        return depthTexture
    }

    private func makePipeline(_ device: MTLDevice, _ library: MTLLibrary,
                              vertex: String, fragment: String?) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
        descriptor.depthAttachmentPixelFormat = .depth32Float
        // Light adds up, so everything can be drawn in any order without sorting.
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = .bgra8Unorm
        target.isBlendingEnabled = true
        target.sourceRGBBlendFactor = .one
        target.destinationRGBBlendFactor = .one
        if fragment == nil { target.writeMask = [] }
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
        if settings.announcesUpdates, !isSmall { Updates.check() }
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
        var shotUniforms = makeShotUniforms(depth: uniforms.depth)

        guard let drawable = metalLayer.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depthTexture(for: size)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare

        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setVertexBytes(&shotUniforms, length: MemoryLayout<ShotUniforms>.stride, index: 2)
        encoder.setFragmentBytes(&shotUniforms, length: MemoryLayout<ShotUniforms>.stride, index: 2)
        encoder.setFragmentTexture(atlas, index: 0)
        if uniforms.fade > 0 {   // nothing in the rain can be seen behind a typed message
            if let built = structure, let hidingPipeline = hidingPipeline, let hidesOthers = hidesOthers {
                encoder.setRenderPipelineState(hidingPipeline)
                encoder.setDepthStencilState(hidesOthers)
                encoder.setVertexBuffer(built.hiding, offset: 0, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: built.structure.hiding.count)
            }
            if let canBeHidden = canBeHidden { encoder.setDepthStencilState(canBeHidden) }

            let centres = structure?.structure.centres ?? [Float](repeating: 0, count: Structure.centreCount)
            encoder.setVertexBytes(centres, length: centres.count * MemoryLayout<Float>.stride, index: 1)
            encoder.setRenderPipelineState(pipeline)
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                instanceCount: Int(uniforms.columns * uniforms.repeats) * 2)

            if let built = structure, let structurePipeline = structurePipeline {
                encoder.setRenderPipelineState(structurePipeline)
                encoder.setVertexBuffer(built.columns, offset: 0, index: 1)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                    instanceCount: built.structure.columns.count)
            }
            if let floor = structure?.floor, let floorPipeline = floorPipeline {
                encoder.setRenderPipelineState(floorPipeline)
                encoder.setVertexBuffer(floor, offset: 0, index: 1)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: floor.length / MemoryLayout<FloorCorner>.stride)
            }

            if sight != nil, let debrisPipeline = debrisPipeline, let bulletPipeline = bulletPipeline {
                encoder.setRenderPipelineState(debrisPipeline)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                    instanceCount: Int(uniforms.columns) * Shot.rowsPerColumn)
                encoder.setRenderPipelineState(bulletPipeline)
                encoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Shot.bulletCharacters)
            }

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
        let viewSlope = Self.viewSlope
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
            * (sight.map { $0.shot.clockRate(at: now - $0.begun) } ?? 1)
        lastRealTime = now
        lastTime = time

        updateShow(now: now)
        progress.advance(to: time, along: path, settings: settings, isSteady: isNearStructure,
                         flight: sight.map { $0.shot.flight(at: now - $0.begun) / $0.shot.clockRate(at: now - $0.begun) } ?? 1)
        updateStructure(time: time, depth: Double(depth))
        updateShot(time: time, now: now)
        updateSurprises(time: time, now: now, reach: SIMD2(Double(viewSlope * width / height), Double(viewSlope)))

        // At normal speed, crossing the full depth takes 25 seconds.
        let pose = path.pose(at: time, distance: progress.flown, flySpeed: settings.flySpeed)
        let camera = CameraView(pose: pose, flown: progress.flown, bulletTime: bulletTime, now: now)
        self.camera = camera
        sight?.follow(camera, fallen: progress.fallen, rainSpeed: settings.rainSpeed, now: now)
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
            structure: structure?.structure.origin(from: camera) ?? SIMD3(0, Float(-camera.height) * depth, 0),
            gap: structure?.structure.gap(from: camera) ?? .zero,
            clearWidth: Float(Structure.clearWidth),
            lap: UInt32(truncatingIfNeeded: Int(lap)),
            columns: UInt32(halfWidth * 5),
            repeats: repeats(camera, depth: depth, halfWidth: halfWidth, aspect: width / height),
            seed: seed,
            glyphs: glyphCount)
    }

    // How often one drop can come up in the height of the view. It repeats every 60 rows at least,
    // and is 34 long at most. When the camera turns, columns at one side are further from it.
    private func repeats(_ camera: CameraView, depth: Float, halfWidth: Float, aspect: Float) -> UInt32 {
        let yaw = abs(camera.yaw), pitch = abs(camera.pitch), half = atan(Self.viewSlope)
        let atEdge = cos(yaw) - Self.viewSlope * aspect * 1.1 * sin(yaw)
        let furthest = min(atEdge > 0.01 ? depth / atEdge : .infinity,
                           depth * cos(yaw) + (depth * tan(yaw) + halfWidth) * sin(yaw))
        let height = furthest * 1.05 * (tan(half + pitch) + tan(half - pitch))
        return UInt32(((height / Float(glyphAspect) + 36) / 60).rounded(.up))
    }

    // The usual drift in speed would rush the bends, so it stops a while before they begin.
    private var isNearStructure: Bool {
        structure.map { $0.structure.forward - progress.flown / CameraPath.secondsPerDepth < 0.5 } ?? false
    }

    // Now and then the rain ahead lines up into something to fly through.
    private func updateStructure(time: Double, depth: Double) {
        if let current = structure?.structure {
            // A new character or screen size changes the scale, so it would no longer fit the path.
            // And when the camera hardly moves, it would stay for good and keep everything else away.
            let isPassed = progress.flown / CameraPath.secondsPerDepth > current.forward + (current.length + 6) / current.depth
            if isPassed || current.depth != depth || settings.flySpeed < Self.slowestForStructures {
                structure = nil
                rest(for: 4...9)
                nextStructure = time + Double.random(in: settings.surprises.structureWait ?? 0...0)
            }
        }
        guard settings.surprises != .off, settings.flySpeed >= Self.slowestForStructures, !path.isOnDetour(at: progress.flown), time >= nextStructure, !isShotDue, !isQuiet, let device = device,
              structure == nil, surprises.isEmpty, bulletTime == nil, takeover == nil, sight == nil, show == nil,
              let kind = Structure.Kind.random(after: lastStructure) else { return }
        lastStructure = kind
        structure = BuiltStructure(.make(kind, flown: progress.flown, depth: depth, path: &path), device: device)
    }

    // Now and then the rain gives way to a typed message or the time.
    private func updateShow(now: Double) {
        if let current = show, now - current.begun > current.act.length {
            show = nil
            rest(for: 2...5)
        }
        guard let wait = settings.surprises.showWait, now >= nextShow, !isShotDue, !isQuiet, show == nil, surprises.isEmpty, bulletTime == nil, sight == nil, structure == nil else { return }
        let act: Show = Bool.random() ? nextMessage() : ClockFace()
        show = (now, act)
        nextShow = now + act.length + Double.random(in: wait)
    }

    private func nextMessage() -> Message {
        if settings.announcesUpdates, !isSmall, !isSettingsPreview, let version = Updates.takeAnnouncement() {
            return Message(["A new version is out, Neo...", "Matrix Saver \(version)"])
        }
        return .random(greetsByName: settings.greetsByName)
    }

    private func updateSurprises(time: Double, now: Double, reach: SIMD2<Double>) {
        if !surprises.isEmpty {
            surprises.removeAll { $0.isFinished(at: time, shotAge: shotAge) }
            if surprises.isEmpty { rest(for: 2...5) }
        }
        if let current = bulletTime, now - current.begun > BulletTime.length { bulletTime = nil }
        if let current = takeover, time - current.born > Takeover.length { takeover = nil }
        for i in surprises.indices where !surprises[i].hasExploded && time - surprises[i].born >= surprises[i].fuse {
            surprises[i].hasExploded = true
            explode(surprises[i], time: time, now: now)
        }

        guard let wait = settings.surprises.wait, time >= nextSurprise, !isShotDue, !isQuiet, surprises.isEmpty, structure == nil, sight == nil, show == nil else { return }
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

    private func makeShotUniforms(depth: Float) -> ShotUniforms {
        guard let sight = sight, let camera = camera else { return ShotUniforms() }
        return sight.uniforms(from: camera, viewSlope: Double(Self.viewSlope), depth: depth,
                              rainSpeed: settings.rainSpeed, now: lastRealTime)
    }

    private func updateShot(time: Double, now: Double) {
        if let current = sight, now - current.begun > current.shot.length {
            sight = nil
            clearTarget()   // in case the bullet never reached it
            rest(for: 2...5)
        }
        if let appeared = targetAppeared, now - appeared > 30 { clearTarget() }
        if isShotDue { fireShot() }

        if let sight = sight, let show = show, let clock = show.act as? ClockFace, clock.hit == nil, now - sight.begun >= Shot.aims {
            var aimed = sight.shot
            let middle = SIMD2(Double(sight.frame.midX), Double(sight.frame.midY))
            aimed.aim(at: middle + SIMD2(Double(sight.frame.width) * Double.random(in: -0.15...0.15),
                                         Double(sight.frame.height) * Double.random(in: -0.06...0.06)),
                      away: aimed.away, isGold: true)
            share(aimed)
            clock.hit = ClockFace.Hit(shot: aimed, fired: sight.begun - show.begun, frame: sight.frame)
        }

        // A bullet meant for a box or a ball on this screen.
        guard let shot = sight?.shot, let age = shotAge, let camera = camera, let frame = sight?.frame,
              let target = surprises.firstIndex(where: { !$0.hasExploded }) else { return }
        if let strikes = shot.strikes {
            guard age >= strikes else { return }
            surprises[target].strike(by: shot, at: time, facing: Double(camera.yaw))
            explode(surprises[target], time: time, now: now)
        } else if age >= Shot.aims {
            let it = surprises[target]
            let place = camera.place(of: SIMD3(it.sideways, it.height, it.forward))
            let points = Double(frame.height) / 2 / Double(Self.viewSlope)
            var aimed = shot
            guard place.z > 0.03 else { return clearTarget() }   // too close to hit
            aimed.aim(at: SIMD2(Double(frame.midX), Double(frame.midY)) + SIMD2(place.x, place.y) / place.z * points, away: place.z,
                      isGold: it.kind == .neo)   // so it stands out from what it hits
            share(aimed)
        }
    }

    // Gives every screen that a bullet crosses its new line.
    private func share(_ aimed: Shot) {
        for view in Self.views.allObjects where view.sight?.shot.seed == aimed.seed { view.sight?.shot = aimed }
        sight?.shot = aimed
    }

    private var shotAge: Double? { sight.map { lastRealTime - $0.begun } }

    // Nothing else starts once a bullet is due, so that every screen soon clears for it.
    private var isShotDue: Bool { settings.surprises != .off && lastRealTime >= nextShot }

    // Fires one bullet across every screen that stands beside this one. Waits if any of them is
    // busy, as a bullet that vanished between screens would look wrong. Now and then something for
    // it to hit appears on one of them first.
    private func fireShot() {
        var row = [self] + Self.views.allObjects.filter { $0 !== self && $0.isBeside(self) }
        guard let wait = settings.surprises.shotWait else { return }
        let aimedView = row.first { $0.targetAppeared != nil }
        if let target = aimedView {
            guard target.lastRealTime - target.targetAppeared! >= Self.targetTime else { return }
            target.targetAppeared = nil
        } else {
            guard row.allSatisfy(\.isOpenRain) else { return }
            if Int.random(in: 0..<3) == 0 {
                for view in row { view.nextShot = view.lastRealTime }   // so nothing else starts on any of them
                row.randomElement()!.addTarget()
                return
            }
        }
        func frames() -> [CGRect] { row.count > 1 ? row.compactMap { $0.window?.frame } : [bounds] }
        var shot = Shot(across: frames(), viewSlope: Double(Self.viewSlope))
        if shot == nil {   // the screens stand too unevenly to share one
            row = row.filter { $0 === (aimedView ?? self) }
            shot = Shot(across: frames(), viewSlope: Double(Self.viewSlope))
        }
        guard let shot = shot else { return }
        let pause = Double.random(in: wait)
        for (view, frame) in zip(row, row.count > 1 ? frames() : row.map(\.bounds)) {
            // Each view keeps its own time, last updated at its own latest frame.
            view.sight = Shot.Sight(shot, begun: view.lastRealTime + lastMoment - view.lastMoment, frame: frame)
            view.nextShot = view.lastRealTime + pause
        }
    }

    private func clearTarget() {
        targetAppeared = nil
        surprises.removeAll { !$0.hasExploded && $0.fuse == Surprise.waits }
        if let clock = show?.act as? ClockFace, clock.length == .infinity { show = nil }
    }

    private func addTarget() {
        targetAppeared = lastRealTime
        let reach = SIMD2(Double(Self.viewSlope) * Double(bounds.width / bounds.height), Double(Self.viewSlope))
        if Int.random(in: 0..<3) == 0 {
            show = (lastRealTime, ClockFace(waits: true))
            nextShow = lastRealTime + 20 + Double.random(in: settings.surprises.showWait ?? 0...0)
            return
        }
        surprises = [Surprise(.allCases.randomElement()!, across: Double.random(in: -0.5...0.5), fuse: Self.targetTime + 0.5, waits: true,
                              slowsTime: false, at: lastTime, flown: progress.flown, along: path,
                              flySpeed: settings.flySpeed, reach: reach)]
    }

    private var isOpenRain: Bool {
        surprises.isEmpty && bulletTime == nil && takeover == nil && show == nil && structure == nil && sight == nil
            && !isQuiet && settings.surprises != .off
    }

    private var isQuiet: Bool { lastRealTime < quietUntil }

    private func rest(for seconds: ClosedRange<Double>) {
        quietUntil = max(quietUntil, lastRealTime + Double.random(in: seconds))
    }

    private func isBeside(_ other: MatrixSaverView) -> Bool {
        guard !isSmall, !other.isSmall, !isSettingsPreview, !other.isSettingsPreview,
              let mine = window?.frame, let theirs = other.window?.frame,
              abs(lastDrawn - other.lastDrawn) < 0.25 else { return false }
        let shared = min(mine.maxY, theirs.maxY) - max(mine.minY, theirs.minY)
        return (mine.minX >= theirs.maxX || mine.maxX <= theirs.minX) && shared > min(mine.height, theirs.height) / 2
    }

    private func makeSurpriseUniforms(_ it: Surprise, camera: CameraView, depth: Float) -> SurpriseUniforms {
        SurpriseUniforms(
            centre: SIMD3(
                Float(it.sideways - camera.sideways),
                Float(it.height),
                Float(it.forward - camera.forward)) * depth,
            axis: it.axis,
            push: SIMD3<Float>(it.push) * depth,
            age: Float(it.age(at: lastTime, shotAge: shotAge)),
            fuse: Float(it.fuse),
            spin: Float(it.spin),
            force: Float(it.force),
            squeeze: it.isStruck ? 0 : 0.3,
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

// A structure, with its parts copied to where the graphics chip can read them.
private struct BuiltStructure {
    let structure: Structure
    let columns: MTLBuffer
    let hiding: MTLBuffer
    let floor: MTLBuffer?   // not every structure has one

    init?(_ structure: Structure, device: MTLDevice) {
        guard let columns = device.makeBuffer(
                bytes: structure.columns, length: structure.columns.count * MemoryLayout<StructureColumn>.stride),
              let hiding = device.makeBuffer(
                bytes: structure.hiding, length: structure.hiding.count * MemoryLayout<PackedFloat3>.stride) else { return nil }
        self.structure = structure
        self.columns = columns
        self.hiding = hiding
        floor = structure.floor.isEmpty ? nil : device.makeBuffer(
            bytes: structure.floor, length: structure.floor.count * MemoryLayout<FloorCorner>.stride)
    }
}
