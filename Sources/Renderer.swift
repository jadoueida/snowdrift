import Metal
import MetalKit

/// Matches `SnowVertex` in the shader: 48 bytes, no padding surprises.
struct SnowVertex {
    var position: SIMD2<Float>
    var uv: SIMD2<Float>
    var color: SIMD4<Float>
    /// x: 0 for a round flake or clump, 1 for pile snow, 2 for a flat colored square (Bobert's pixels).
    /// y: edge tint for a disc, column height for a pile.
    /// z: for a pile, the distance above the surface it rests on (negative in the soft fringe below it).
    var params: SIMD4<Float>
}

/// Shaders are compiled at launch from this source, so the build needs no Metal toolchain.
private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct SnowVertex {
    float2 position;
    float2 uv;
    float4 color;
    float4 params;
};

struct Varyings {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float3 params;
};

vertex Varyings snow_vertex(const device SnowVertex *vertices [[buffer(0)]],
                            constant float2 &viewport [[buffer(1)]],
                            uint vid [[vertex_id]]) {
    SnowVertex v = vertices[vid];
    Varyings out;
    out.position = float4(v.position.x / viewport.x * 2.0 - 1.0,
                          1.0 - v.position.y / viewport.y * 2.0, 0.0, 1.0);
    out.uv = v.uv;
    out.color = v.color;
    out.params = v.params.xyz;
    return out;
}

fragment float4 snow_fragment(Varyings in [[stage_in]]) {
    if (in.params.x > 1.5) {
        return float4(in.color.rgb * in.color.a, in.color.a);
    }
    // A cool grey edge keeps white snow readable on white windows.
    float3 edge = float3(0.60, 0.68, 0.80);
    if (in.params.x < 0.5) {
        float d = length(in.uv);
        float coverage = 1.0 - smoothstep(0.72, 1.0, d);
        float3 c = mix(float3(1.0), edge, smoothstep(0.35, 0.9, d) * in.params.y);
        float a = coverage * in.color.a;
        return float4(c * a, a);
    }
    // Pile: uv.x is the depth below the snow surface in points, negative in the soft fringe above it.
    float depth = in.uv.x;
    float coverage = smoothstep(-1.2, 0.0, depth) * smoothstep(-0.9, 0.0, in.params.z);
    float3 c = mix(float3(1.0), float3(0.83, 0.88, 0.95), smoothstep(1.5, 16.0, depth));
    // The edge shows from the first dusting, so thin snow is visible on white windows too.
    float rim = (1.0 - smoothstep(0.0, 1.0, abs(depth - 0.3))) * smoothstep(0.15, 1.2, in.params.y);
    c = mix(c, edge, rim * 0.55);
    float a = coverage * in.color.a;
    return float4(c * a, a);
}
"""

/// Metal objects shared by every screen's overlay.
final class MetalContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "snow_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "snow_fragment")
            guard let attachment = descriptor.colorAttachments[0] else { return nil }
            attachment.pixelFormat = .bgra8Unorm
            // Premultiplied alpha, so the overlay composites cleanly over the desktop.
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Snowdrift: Metal setup failed: %@", String(describing: error))
            return nil
        }
        self.device = device
        self.queue = queue
    }
}

/// Draws one scene into one view. Builds a single triangle list per frame.
final class SnowRenderer {
    private let context: MetalContext
    private var buffers: [MTLBuffer?] = [nil, nil, nil]
    private var slot = 0
    private let inFlight = DispatchSemaphore(value: 3)
    private var vertices: [SnowVertex] = []

    init(context: MetalContext) {
        self.context = context
        vertices.reserveCapacity(32_768)
    }

    func draw(_ scene: SnowScene, sprites: [SpriteDrawing] = [], in view: MTKView) {
        inFlight.wait()
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = context.queue.makeCommandBuffer()
        else {
            inFlight.signal()
            return
        }
        let viewport = SIMD2<Float>(Float(view.bounds.width), Float(view.bounds.height))
        guard encode(scene, sprites: sprites, pass: pass, commands: commands, viewport: viewport) else {
            inFlight.signal()
            return
        }
        let semaphore = inFlight
        commands.addCompletedHandler { _ in semaphore.signal() }
        commands.present(drawable)
        commands.commit()
    }

    /// Encodes one frame of the scene into a render pass. The caller must hold an in-flight slot.
    func encode(_ scene: SnowScene, sprites: [SpriteDrawing] = [], pass: MTLRenderPassDescriptor,
                commands: MTLCommandBuffer, viewport: SIMD2<Float>) -> Bool {
        vertices.removeAll(keepingCapacity: true)
        appendPile(scene.ground, alpha: 0.96)
        for pile in scene.piles.values { appendPile(pile, alpha: 1) }
        for sprite in sprites { appendSprite(sprite) }
        for clump in scene.clumps {
            appendDisc(x: clump.x, y: clump.y, radius: clump.radius * 1.2, alpha: 1, tint: 0.3)
        }
        for flake in scene.flakes {
            appendDisc(x: flake.x, y: flake.y, radius: flake.radius, alpha: flake.alpha, tint: 0.6)
        }

        slot = (slot + 1) % buffers.count
        let byteCount = max(vertices.count, 1) * MemoryLayout<SnowVertex>.stride
        if (buffers[slot]?.length ?? 0) < byteCount {
            buffers[slot] = context.device.makeBuffer(length: max(byteCount * 3 / 2, 64 * 1024),
                                                      options: .storageModeShared)
        }
        guard let buffer = buffers[slot] else { return false }
        vertices.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress, bytes.count <= buffer.length {
                buffer.contents().copyMemory(from: base, byteCount: bytes.count)
            }
        }

        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        if !vertices.isEmpty {
            encoder.setRenderPipelineState(context.pipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            var size = viewport
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        }
        encoder.endEncoding()
        return true
    }

    private func appendRect(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ color: SIMD4<Float>) {
        let params = SIMD4<Float>(2, 0, 0, 0)
        let a = SnowVertex(position: [x0, y0], uv: .zero, color: color, params: params)
        let b = SnowVertex(position: [x1, y0], uv: .zero, color: color, params: params)
        let c = SnowVertex(position: [x1, y1], uv: .zero, color: color, params: params)
        let d = SnowVertex(position: [x0, y1], uv: .zero, color: color, params: params)
        vertices.append(a)
        vertices.append(b)
        vertices.append(c)
        vertices.append(a)
        vertices.append(c)
        vertices.append(d)
    }

    /// Bobert, as runs of same-colored art pixels.
    private func appendSprite(_ sprite: SpriteDrawing) {
        let canvas = sprite.canvas
        let w = SpriteCanvas.width
        let (minX, minY, maxX, maxY) = canvas.filled
        guard maxX >= minX else { return }
        canvas.pixels.withUnsafeBufferPointer { pixels in
            for row in minY...maxY {
                var col = minX
                while col <= maxX {
                    let ink = pixels[row * w + col]
                    guard ink != .none else { col += 1; continue }
                    var end = col
                    while end + 1 <= maxX, pixels[row * w + end + 1] == ink { end += 1 }
                    let r = sprite.rect(row: row, from: col, to: end)
                    appendRect(r.x0, r.y0, r.x1, r.y1, ink.color)
                    col = end + 1
                }
            }
        }
        for z in sprite.sleepZs { appendZ(z, pixel: sprite.pixel) }
    }

    /// A small "z", white with a dark outline, rising from a sleeping Bobert.
    private func appendZ(_ z: SpriteDrawing.Z, pixel: Float) {
        let cells = z.big ? [(0, 0), (1, 0), (2, 0), (2, 1), (1, 2), (0, 3), (0, 4), (1, 4), (2, 4)]
                          : [(0, 0), (1, 0), (2, 0), (1, 1), (0, 2), (1, 2), (2, 2)]
        let shape = Set(cells.map { $0.0 * 16 + $0.1 })
        var outline = Ink.outline.color
        outline.w = z.alpha
        var fill = Ink.pompom.color
        fill.w = z.alpha
        for (cx, cy) in cells {
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] where !shape.contains((cx + dx) * 16 + cy + dy) {
                let x = z.x + Float(cx + dx) * pixel, y = z.y + Float(cy + dy) * pixel
                appendRect(x, y, x + pixel, y + pixel, outline)
            }
        }
        for (cx, cy) in cells {
            let x = z.x + Float(cx) * pixel, y = z.y + Float(cy) * pixel
            appendRect(x, y, x + pixel, y + pixel, fill)
        }
    }

    private func appendDisc(x: Float, y: Float, radius r: Float, alpha: Float, tint: Float) {
        let color = SIMD4<Float>(1, 1, 1, alpha)
        let params = SIMD4<Float>(0, tint, 0, 0)
        let topLeft = SnowVertex(position: [x - r, y - r], uv: [-1, -1], color: color, params: params)
        let topRight = SnowVertex(position: [x + r, y - r], uv: [1, -1], color: color, params: params)
        let bottomRight = SnowVertex(position: [x + r, y + r], uv: [1, 1], color: color, params: params)
        let bottomLeft = SnowVertex(position: [x - r, y + r], uv: [-1, 1], color: color, params: params)
        vertices.append(topLeft)
        vertices.append(topRight)
        vertices.append(bottomRight)
        vertices.append(topLeft)
        vertices.append(bottomRight)
        vertices.append(bottomLeft)
    }

    private func appendPile(_ pile: Pile, alpha: Float) {
        let count = pile.count
        guard count >= 2 else { return }
        let x0 = pile.x0
        let step = Pile.columnWidth
        let color = SIMD4<Float>(1, 1, 1, alpha)
        let fringe: Float = 1.2
        let baseFringe: Float = 0.9

        pile.heights.withUnsafeBufferPointer { h in
            pile.visible.withUnsafeBufferPointer { visible in
                pile.drops.withUnsafeBufferPointer { drops in
                    // Smoothing for display only: a 1-2-3-2-1 average over visible neighbors.
                    func neighbor(_ n: Int, _ c: Int) -> Float {
                        n >= 0 && n < count && visible[n] ? h[n] : h[c]
                    }
                    func shown(_ c: Int) -> Float {
                        let near = neighbor(c - 1, c) + neighbor(c + 1, c)
                        let far = neighbor(c - 2, c) + neighbor(c + 2, c)
                        return (3 * h[c] + 2 * near + far) / 9
                    }
                    var current = shown(0)
                    for c in 0..<(count - 1) {
                        let next = shown(c + 1)
                        defer { current = next }
                        guard visible[c], visible[c + 1], current > 0.05 || next > 0.05 else { continue }
                        let xa = x0 + (Float(c) + 0.5) * step
                        let xb = xa + step
                        let baseA = pile.edgeY + drops[c]
                        let baseB = pile.edgeY + drops[c + 1]
                        let topA = baseA - current
                        let topB = baseB - next

                        func vertex(_ x: Float, _ y: Float, depth: Float, height: Float, above: Float) -> SnowVertex {
                            SnowVertex(position: [x, y], uv: [depth, 0], color: color, params: [1, height, above, 0])
                        }
                        let surfaceA = vertex(xa, topA, depth: 0, height: current, above: current)
                        let surfaceB = vertex(xb, topB, depth: 0, height: next, above: next)
                        let bottomA = vertex(xa, baseA, depth: current, height: current, above: 0)
                        let bottomB = vertex(xb, baseB, depth: next, height: next, above: 0)
                        vertices.append(surfaceA)
                        vertices.append(surfaceB)
                        vertices.append(bottomB)
                        vertices.append(surfaceA)
                        vertices.append(bottomB)
                        vertices.append(bottomA)

                        let fringeA = vertex(xa, topA - fringe, depth: -fringe, height: current, above: current + fringe)
                        let fringeB = vertex(xb, topB - fringe, depth: -fringe, height: next, above: next + fringe)
                        vertices.append(fringeA)
                        vertices.append(fringeB)
                        vertices.append(surfaceB)
                        vertices.append(fringeA)
                        vertices.append(surfaceB)
                        vertices.append(surfaceA)

                        // Around a rounded corner the bottom edge is a slope: soften it so it does not stair-step.
                        if drops[c] > 0.05 || drops[c + 1] > 0.05 {
                            let lowA = vertex(xa, baseA + baseFringe, depth: current + baseFringe, height: current,
                                              above: -baseFringe)
                            let lowB = vertex(xb, baseB + baseFringe, depth: next + baseFringe, height: next,
                                              above: -baseFringe)
                            vertices.append(bottomA)
                            vertices.append(bottomB)
                            vertices.append(lowB)
                            vertices.append(bottomA)
                            vertices.append(lowB)
                            vertices.append(lowA)
                        }
                    }
                }
            }
        }
    }
}
