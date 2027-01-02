import Metal
import QuartzCore
import simd

/// Draws what lies on a bench. There is one for the whole app; a scene is a few hundred slabs of one shape, in one call.
final class BenchPainter: Sendable {
    static let shared = BenchPainter()
    static let format = MTLPixelFormat.bgra8Unorm
    /// As many pieces as a scene may have.
    static let most = 512
    private static let samples = 4, side = 1024

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let slabs, ground, shadow: MTLRenderPipelineState
    private let depth, seen, kept: MTLDepthStencilState
    /// Written once, before anyone has them.
    nonisolated(unsafe) private let corners, order: MTLBuffer
    private let count: Int

    /// What one scene keeps from picture to picture.
    final class Room: @unchecked Sendable {
        fileprivate var colour, depth, map: MTLTexture?
        fileprivate var buffers: [MTLBuffer] = []
        fileprivate var next = 0
    }

    private struct Look {
        var view, light: simd_float4x4
        var sun: SIMD3<Float>
        var shade: Float
        var texel: SIMD2<Float>
        var rest = SIMD2<Float>()
    }

    private struct Corner {
        var way, side: SIMD4<Float>
    }

    /// Nil where there is nothing to draw with, or the shaders are not there.
    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        func state(_ vertex: String, _ fragment: String?, samples: Int = BenchPainter.samples) -> MTLRenderPipelineState? {
            let wanted = MTLRenderPipelineDescriptor()
            wanted.vertexFunction = library.makeFunction(name: vertex)
            wanted.depthAttachmentPixelFormat = .depth32Float
            wanted.rasterSampleCount = samples
            if let fragment {
                wanted.fragmentFunction = library.makeFunction(name: fragment)
                let colour = wanted.colorAttachments[0]!
                colour.pixelFormat = BenchPainter.format
                colour.isBlendingEnabled = true
                (colour.sourceRGBBlendFactor, colour.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
                (colour.sourceAlphaBlendFactor, colour.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            }
            return try? device.makeRenderPipelineState(descriptor: wanted)
        }
        func depth(_ compare: MTLCompareFunction, writes: Bool) -> MTLDepthStencilState? {
            let wanted = MTLDepthStencilDescriptor()
            (wanted.depthCompareFunction, wanted.isDepthWriteEnabled) = (compare, writes)
            return device.makeDepthStencilState(descriptor: wanted)
        }
        let (corners, order) = Self.shape()
        guard let slabs = state("slabVertex", "slabFragment"), let ground = state("groundVertex", "groundFragment"), let shadow = state("shadowVertex", nil, samples: 1),
            let write = depth(.less, writes: true), let read = depth(.less, writes: false), let any = depth(.always, writes: false),
            let cornerBuffer = device.makeBuffer(bytes: corners, length: MemoryLayout<Corner>.stride * corners.count), let orderBuffer = device.makeBuffer(bytes: order, length: 2 * order.count)
        else { return nil }
        (self.device, self.queue, self.slabs, self.ground, self.shadow) = (device, queue, slabs, ground, shadow)
        (self.depth, seen, kept) = (write, read, any)
        (self.corners, self.order, count) = (cornerBuffer, orderBuffer, order.count)
    }

    /// The outline goes round the four corners, and rings of it from the middle of the top over the edge to the middle of the bottom.
    private static func shape() -> ([Corner], [UInt16]) {
        let arc = 6, bend = 4
        var around: [(SIMD2<Float>, SIMD2<Float>)] = []
        for corner in 0..<4 {
            let side = SIMD2<Float>([1, -1, -1, 1][corner], [1, 1, -1, -1][corner])
            for step in 0...arc {
                let angle = (Float(corner) + Float(step) / Float(arc)) * .pi / 2
                around.append((SIMD2(cos(angle), sin(angle)), side))
            }
        }
        var rings: [(out: Float, up: Float, top: Float, isMiddle: Float)] = [(0, 1, 1, 1)]
        for step in 0...bend { let angle = Float(step) / Float(bend) * .pi / 2; rings.append((sin(angle), cos(angle), 1, 0)) }
        for step in 0...bend { let angle = Float(step) / Float(bend) * .pi / 2; rings.append((cos(angle), -sin(angle), -1, 0)) }
        rings.append((0, -1, -1, 1))
        let corners = rings.flatMap { ring in around.map { Corner(way: SIMD4($0.0.x, $0.0.y, ring.out, ring.up), side: SIMD4($0.1.x, $0.1.y, ring.top, ring.isMiddle)) } }
        var order: [UInt16] = []
        for ring in 0..<rings.count - 1 {
            for step in around.indices {
                let next = (step + 1) % around.count, a = ring * around.count, b = a + around.count
                order += [a + step, a + next, b + step, a + next, b + next, b + step].map(UInt16.init)
            }
        }
        return (corners, order)
    }

    /// - Parameter field: How much of the bench is seen, in its own lengths.
    func draw(_ pieces: [Piece], opaque: Int, shade: Float, eye: Eye, field: SIMD2<Double>, into target: MTLTexture, of room: Room, then: (MTLCommandBuffer) -> Void) {
        guard let buffer = queue.makeCommandBuffer(), ready(room, for: target) else { return }
        let shown = min(pieces.count, Self.most), index = room.next
        room.next = (room.next + 1) % room.buffers.count
        pieces.withUnsafeBytes { bytes in
            if let from = bytes.baseAddress { room.buffers[index].contents().copyMemory(from: from, byteCount: MemoryLayout<Piece>.stride * shown) }
        }
        let sun = simd_normalize(SIMD3<Float>(-0.42, 1, 0.72))
        var look = Look(view: eye.matrix(field: field), light: Self.light(from: sun), sun: sun, shade: shade, texel: SIMD2(repeating: 1 / Float(Self.side)))

        func begin(_ pass: MTLRenderPassDescriptor, _ state: MTLRenderPipelineState) -> MTLRenderCommandEncoder? {
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            encoder.setRenderPipelineState(state)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setVertexBuffer(corners, offset: 0, index: 0)
            encoder.setVertexBuffer(room.buffers[index], offset: 0, index: 1)
            encoder.setVertexBytes(&look, length: MemoryLayout<Look>.stride, index: 2)
            return encoder
        }
        func slabs(_ encoder: MTLRenderCommandEncoder, _ range: Range<Int>) {
            guard !range.isEmpty else { return }
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint16, indexBuffer: order, indexBufferOffset: 0, instanceCount: range.count, baseVertex: 0, baseInstance: range.lowerBound)
        }

        let dark = MTLRenderPassDescriptor()
        dark.depthAttachment.texture = room.map
        (dark.depthAttachment.loadAction, dark.depthAttachment.storeAction, dark.depthAttachment.clearDepth) = (.clear, .store, 1)
        if let encoder = begin(dark, shadow) {
            encoder.setDepthStencilState(depth)
            slabs(encoder, 0..<min(opaque, shown))
            encoder.endEncoding()
        }

        let pass = MTLRenderPassDescriptor()
        let colour = pass.colorAttachments[0]!
        (colour.texture, colour.resolveTexture, colour.loadAction, colour.storeAction) = (room.colour, target, .clear, .multisampleResolve)
        colour.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = room.depth
        (pass.depthAttachment.loadAction, pass.depthAttachment.storeAction, pass.depthAttachment.clearDepth) = (.clear, .dontCare, 1)
        if let encoder = begin(pass, ground) {
            encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 2)
            encoder.setFragmentTexture(room.map, index: 0)
            encoder.setDepthStencilState(kept)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.setRenderPipelineState(self.slabs)
            // What lets something through does not show its own far side.
            encoder.setCullMode(.back)
            encoder.setDepthStencilState(depth)
            slabs(encoder, 0..<min(opaque, shown))
            encoder.setDepthStencilState(seen)
            slabs(encoder, min(opaque, shown)..<shown)
            encoder.endEncoding()
        }
        then(buffer)
        buffer.commit()
    }

    private func ready(_ room: Room, for target: MTLTexture) -> Bool {
        if room.colour?.width != target.width || room.colour?.height != target.height {
            func texture(_ format: MTLPixelFormat) -> MTLTexture? {
                let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: target.width, height: target.height, mipmapped: false)
                (wanted.textureType, wanted.sampleCount, wanted.usage) = (.type2DMultisample, Self.samples, .renderTarget)
                // It lives only while the picture is drawn, and never leaves the chip.
                wanted.storageMode = device.supportsFamily(.apple2) ? .memoryless : .private
                return device.makeTexture(descriptor: wanted)
            }
            (room.colour, room.depth) = (texture(Self.format), texture(.depth32Float))
        }
        if room.map == nil {
            let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: Self.side, height: Self.side, mipmapped: false)
            (wanted.usage, wanted.storageMode) = ([.renderTarget, .shaderRead], .private)
            room.map = device.makeTexture(descriptor: wanted)
        }
        // One more than are on their way at once.
        while room.buffers.count < 4, let more = device.makeBuffer(length: MemoryLayout<Piece>.stride * Self.most, options: .storageModeShared) { room.buffers.append(more) }
        return room.colour != nil && room.depth != nil && room.map != nil && room.buffers.count == 4
    }

    private static func light(from sun: SIMD3<Float>) -> simd_float4x4 {
        let middle = SIMD3<Float>(0, 30, 0)
        return Eye.box(width: 400, height: 260, near: 1, far: 620) * Eye.looking(from: middle + sun * 300, at: middle)
    }
}

/// From where the bench is looked at.
struct Eye {
    /// Degrees: from the side, and from above.
    var side = -24.0
    var above = 30.0
    /// What is in the middle of the picture.
    var middle = SIMD3<Double>(0, 22, 0)
    /// How much lower than the middle the picture has it, of half its height.
    var lower = 0.0
    /// Less is nearer.
    var far = 1.0
    /// Small, so that lines which are parallel nearly stay so, as everything else on the page.
    private static let angle = 16.0 * .pi / 180

    fileprivate func matrix(field: SIMD2<Double>) -> simd_float4x4 {
        let distance = field.y * far / 2 / tan(Self.angle / 2), side = side * .pi / 180, above = above * .pi / 180
        let from = middle + SIMD3(sin(side) * cos(above), sin(above), cos(side) * cos(above)) * distance
        let near = Float(distance * 0.5), end = Float(distance * 1.8), high = Float(1 / tan(Self.angle / 2)), wide = high * Float(field.y / field.x)
        let lens = simd_float4x4(columns: (SIMD4(wide, 0, 0, 0), SIMD4(0, high, 0, 0), SIMD4(0, Float(lower), end / (near - end), -1), SIMD4(0, 0, near * end / (near - end), 0)))
        return lens * Self.looking(from: SIMD3<Float>(from), at: SIMD3<Float>(middle))
    }

    fileprivate static func looking(from: SIMD3<Float>, at: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(from - at), x = simd_normalize(simd_cross(SIMD3(0, 1, 0), z)), y = simd_cross(z, x)
        return simd_float4x4(
            columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0), SIMD4(-simd_dot(x, from), -simd_dot(y, from), -simd_dot(z, from), 1)))
    }

    fileprivate static func box(width: Float, height: Float, near: Float, far: Float) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(2 / width, 0, 0, 0), SIMD4(0, 2 / height, 0, 0), SIMD4(0, 0, 1 / (near - far), 0), SIMD4(0, 0, near / (near - far), 1)))
    }
}
