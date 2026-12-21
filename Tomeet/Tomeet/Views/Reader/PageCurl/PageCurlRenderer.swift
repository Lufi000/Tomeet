import MetalKit
import UIKit

/// 单页卷页的 Metal 渲染器。
///
/// 一帧里先画底面页，再依次画每张纸页（由下到上）：
/// 1. 这张纸在下面几层上投下的软阴影（alpha 混合）；
/// 2. 纸页正面（法线朝观察者，带卷曲高光）；
/// 3. 纸页背面（翻过折痕的另一面，带一点正面的透印）。
///
/// 纸页是一条沿「折痕法向」展开的纸带绕圆柱折回：折痕 `c` 之前平铺；
/// 之后按弧长绕圆柱卷过半周，再平铺成翻过去的一层（悬在 2R 高处）。
/// 折痕可以倾斜（`tilt`）：卷轴轴线和屏幕竖直方向成角，纸页从纸角斜着卷起，
/// 而不是像卷帘一样整条横推。多张纸同时传入即构成扇形连翻。
///
/// 正面/背面拆成两趟画，是因为卷曲处两侧在屏幕上投影重叠、背面总在上方，
/// 用深度缓冲还要处理预览层，直接按面朝向分趟更简单。
final class PageCurlRenderer: NSObject, MTKViewDelegate {
    /// 网格列数/行数（shader 里用同样的常量）。
    static let columns = 96
    static let rows = 40

    /// 一张正在卷的纸。
    struct CurlSheet {
        var texture: MTLTexture?
        var progress: Float
        var backward: Bool
        var curlRadius: Float
        var tilt: Float
        var shadowStrength: Float
    }

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let basePipeline: MTLRenderPipelineState
    private let curlPipeline: MTLRenderPipelineState
    private let shadowPipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private let indexBuffer: MTLBuffer
    private let indexCount: Int

    // 当前这一帧要画什么，由 ReaderPagerController 设置。
    var baseTexture: MTLTexture?
    /// 由下到上（先画的在下层，后画的盖在上面）。
    var sheets: [CurlSheet] = []
    var paperColor = SIMD4<Float>(1, 1, 1, 1)
    var shadowWidth: Float = 80

    init?(device: MTLDevice) {
        guard let commandQueue = device.makeCommandQueue() else {
            NSLog("[PageCurl] makeCommandQueue failed")
            return nil
        }
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            NSLog("[PageCurl] shader compile failed: %@", "\(error)")
            return nil
        }
        guard let curlVertex = library.makeFunction(name: "curlVertex"),
              let curlFragment = library.makeFunction(name: "curlFragment"),
              let baseVertex = library.makeFunction(name: "baseVertex"),
              let baseFragment = library.makeFunction(name: "baseFragment"),
              let shadowFragment = library.makeFunction(name: "shadowFragment")
        else {
            NSLog("[PageCurl] missing shader functions")
            return nil
        }

        let curlDescriptor = MTLRenderPipelineDescriptor()
        curlDescriptor.vertexFunction = curlVertex
        curlDescriptor.fragmentFunction = curlFragment
        curlDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm

        let baseDescriptor = MTLRenderPipelineDescriptor()
        baseDescriptor.vertexFunction = baseVertex
        baseDescriptor.fragmentFunction = baseFragment
        baseDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm

        let shadowDescriptor = MTLRenderPipelineDescriptor()
        shadowDescriptor.vertexFunction = baseVertex
        shadowDescriptor.fragmentFunction = shadowFragment
        let shadowAttachment = shadowDescriptor.colorAttachments[0]!
        shadowAttachment.pixelFormat = .bgra8Unorm
        shadowAttachment.isBlendingEnabled = true
        shadowAttachment.rgbBlendOperation = .add
        shadowAttachment.alphaBlendOperation = .add
        // 预乘黑色：只把底下几层按 alpha 压暗。
        shadowAttachment.sourceRGBBlendFactor = .one
        shadowAttachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        shadowAttachment.sourceAlphaBlendFactor = .one
        shadowAttachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge

        let curlPipeline: MTLRenderPipelineState
        let basePipeline: MTLRenderPipelineState
        let shadowPipeline: MTLRenderPipelineState
        do {
            curlPipeline = try device.makeRenderPipelineState(descriptor: curlDescriptor)
            basePipeline = try device.makeRenderPipelineState(descriptor: baseDescriptor)
            shadowPipeline = try device.makeRenderPipelineState(descriptor: shadowDescriptor)
        } catch {
            NSLog("[PageCurl] pipeline creation failed: %@", "\(error)")
            return nil
        }
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            NSLog("[PageCurl] sampler creation failed")
            return nil
        }

        var indices: [UInt16] = []
        let stride = Self.columns + 1
        indices.reserveCapacity(Self.columns * Self.rows * 6)
        for row in 0..<Self.rows {
            for col in 0..<Self.columns {
                let topLeft = UInt16(row * stride + col)
                let topRight = topLeft + 1
                let bottomLeft = topLeft + UInt16(stride)
                let bottomRight = bottomLeft + 1
                indices.append(contentsOf: [topLeft, bottomLeft, topRight, topRight, bottomLeft, bottomRight])
            }
        }
        guard let indexBuffer = device.makeBuffer(
            bytes: indices,
            length: indices.count * MemoryLayout<UInt16>.size,
            options: .storageModeShared
        ) else {
            NSLog("[PageCurl] index buffer creation failed")
            return nil
        }

        self.device = device
        self.commandQueue = commandQueue
        self.curlPipeline = curlPipeline
        self.basePipeline = basePipeline
        self.shadowPipeline = shadowPipeline
        self.sampler = sampler
        self.indexBuffer = indexBuffer
        self.indexCount = indices.count
        super.init()
    }

    /// 纯色小纹理：loading 翻页阶段的空白纸张底色，或者占位封面底。
    func makeSolidTexture(color: SIMD4<Float>) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 4,
            height: 4,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let b = UInt8(min(max(color.z, 0), 1) * 255)
        let g = UInt8(min(max(color.y, 0), 1) * 255)
        let r = UInt8(min(max(color.x, 0), 1) * 255)
        var pixels = [UInt8](repeating: 255, count: 4 * 4 * 4)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            pixels[offset] = b
            pixels[offset + 1] = g
            pixels[offset + 2] = r
            pixels[offset + 3] = 255
        }
        pixels.withUnsafeBytes { buffer in
            texture.replace(
                region: MTLRegionMake2D(0, 0, 4, 4),
                mipmapLevel: 0,
                withBytes: buffer.baseAddress!,
                bytesPerRow: 16
            )
        }
        return texture
    }

    func makeTexture(from image: UIImage) -> MTLTexture? {
        guard let cgImage = image.cgImage else { return nil }
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .origin: MTKTextureLoader.Origin.topLeft,
            .generateMipmaps: false
        ]
        do {
            return try loader.newTexture(cgImage: cgImage, options: options)
        } catch {
            NSLog("[PageCurl] newTexture failed: %@ (bpc=%d bpp=%d cs=%@)", "\(error)", cgImage.bitsPerComponent, cgImage.bitsPerPixel, "\(String(describing: cgImage.colorSpace?.name))")
            return nil
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let pointSize = view.bounds.size
        guard pointSize.width > 0, pointSize.height > 0,
              let base = baseTexture, !sheets.isEmpty,
              let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }

        let size = SIMD2(Float(pointSize.width), Float(pointSize.height))
        let length = MemoryLayout<Uniforms>.stride

        var uniforms = makeUniforms(
            size: size,
            progress: 0,
            curlRadius: 1,
            backward: false,
            pass: 0,
            shadowStrength: 0,
            tilt: 0
        )

        // 底面页
        encoder.setRenderPipelineState(basePipeline)
        encoder.setVertexBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentTexture(base, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        for sheet in sheets {
            guard let texture = sheet.texture else { continue }
            uniforms = makeUniforms(
                size: size,
                progress: sheet.progress,
                curlRadius: sheet.curlRadius,
                backward: sheet.backward,
                pass: 0,
                shadowStrength: sheet.shadowStrength,
                tilt: sheet.tilt
            )

            // 这张纸投在下面几层上的阴影
            if sheet.shadowStrength > 0.001 {
                encoder.setRenderPipelineState(shadowPipeline)
                encoder.setVertexBytes(&uniforms, length: length, index: 0)
                encoder.setFragmentBytes(&uniforms, length: length, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            // 纸页正面、背面
            encoder.setRenderPipelineState(curlPipeline)
            encoder.setFragmentTexture(texture, index: 0)
            for pass in 0...1 {
                uniforms.pass = Float(pass)
                encoder.setVertexBytes(&uniforms, length: length, index: 0)
                encoder.setFragmentBytes(&uniforms, length: length, index: 0)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: indexCount,
                    indexType: .uint16,
                    indexBuffer: indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func makeUniforms(
        size: SIMD2<Float>,
        progress: Float,
        curlRadius: Float,
        backward: Bool,
        pass: Float,
        shadowStrength: Float,
        tilt: Float
    ) -> Uniforms {
        Uniforms(
            size: size,
            progress: progress,
            curlRadius: max(curlRadius, 1),
            backward: backward ? 1 : 0,
            pass: pass,
            shadowStrength: shadowStrength,
            shadowWidth: max(shadowWidth, 1),
            paperColor: paperColor,
            tilt: tilt,
            pad0: 0,
            pad1: 0,
            pad2: 0
        )
    }

    /// 与 shader 里的 `struct Uniforms` 逐字段对应（float2 + 6 float + float4 + 4 float = 64 字节）。
    private struct Uniforms {
        var size: SIMD2<Float>
        var progress: Float
        var curlRadius: Float
        var backward: Float
        var pass: Float
        var shadowStrength: Float
        var shadowWidth: Float
        var paperColor: SIMD4<Float>
        var tilt: Float
        var pad0: Float
        var pad1: Float
        var pad2: Float
    }

    private static let shaderSource = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 size;
        float progress;
        float curlRadius;
        float backward;
        float pass;
        float shadowStrength;
        float shadowWidth;
        float4 paperColor;
        float tilt;
        float pad0;
        float pad1;
        float pad2;
    };

    struct Varying {
        float4 position [[position]];
        float2 uv;
        float3 normal;
    };

    struct FoldSample {
        float x;
        float z;
        float3 normal;
    };

    // 折痕位置：p=0 时在纸页最外缘（纸页平铺），p=1 时卷到装订边（整页翻走）。
    static inline float foldPosition(float extent, float progress) {
        return extent * (1.0 - progress);
    }

    // s 是从「卷轴起始边」量起的材料坐标（forward 从左边量，backward 从右边量）。
    static inline FoldSample foldSheet(float s, float c, float radius) {
        FoldSample out;
        if (s <= c) {
            out.x = s;
            out.z = 0.0;
            out.normal = float3(0.0, 0.0, 1.0);
            return out;
        }
        float d = s - c;
        float phi = d / radius;
        const float pi = 3.14159265358979323846;
        if (phi <= pi) {
            out.x = c + radius * sin(phi);
            out.z = radius * (1.0 - cos(phi));
            out.normal = float3(-sin(phi), 0.0, cos(phi));
        } else {
            out.x = c - (d - pi * radius);
            out.z = 2.0 * radius;
            out.normal = float3(0.0, 0.0, -1.0);
        }
        return out;
    }

    vertex Varying curlVertex(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        const uint columns = 96;
        const uint rows = 40;
        uint ix = vid % (columns + 1);
        uint iy = vid / (columns + 1);
        float fx = float(ix) / float(columns);
        float fy = float(iy) / float(rows);

        float2 screen = float2(fx * u.size.x, fy * u.size.y);
        float2 center = u.size * 0.5;
        float2 d = screen - center;
        float ca = cos(u.tilt);
        float sa = sin(u.tilt);
        // 转到折痕坐标系：x 轴垂直于折痕，y 轴沿折痕。
        float2 local = float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
        bool backward = u.backward > 0.5;
        float lx = backward ? -local.x : local.x;
        float extent = abs(u.size.x * ca) + abs(u.size.y * sa);

        float s = lx + extent * 0.5;
        float c = foldPosition(extent, u.progress);
        FoldSample folded = foldSheet(s, c, u.curlRadius);

        float lxOut = backward ? -(folded.x - extent * 0.5) : (folded.x - extent * 0.5);
        float2 localOut = float2(lxOut, local.y);
        float2 screenOut = center + float2(localOut.x * ca + localOut.y * sa,
                                           -localOut.x * sa + localOut.y * ca);

        float nxLocal = backward ? -folded.normal.x : folded.normal.x;
        float3 screenNormal = float3(nxLocal * ca, -nxLocal * sa, folded.normal.z);

        Varying out;
        out.position = float4(screenOut.x / u.size.x * 2.0 - 1.0,
                              1.0 - screenOut.y / u.size.y * 2.0,
                              0.0, 1.0);
        out.uv = float2(fx, fy);
        out.normal = screenNormal;
        return out;
    }

    fragment half4 curlFragment(
        Varying in [[stage_in]],
        constant Uniforms &u [[buffer(0)]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        bool backPass = u.pass > 0.5;
        bool surfaceBack = in.normal.z < 0.0;
        if (backPass != surfaceBack) {
            discard_fragment();
        }

        float3 n = normalize(in.normal);
        float3 lightDir = normalize(float3(-0.35, -0.45, 0.9));
        float3 viewDir = float3(0.0, 0.0, 1.0);
        // 除以 lightDir.z：平铺时（n = +z）亮度正好是 1，与真正的页面无缝衔接。
        float lambert = max(dot(n, lightDir), 0.0) / max(lightDir.z, 0.001);

        float3 color;
        if (!backPass) {
            color = tex.sample(samp, in.uv).rgb;
            color *= clamp(0.55 + 0.45 * lambert, 0.0, 1.15);
        } else {
            float3 paper = u.paperColor.rgb;
            float3 showThrough = tex.sample(samp, float2(1.0 - in.uv.x, in.uv.y)).rgb;
            color = mix(paper, showThrough, 0.10);
            // 背面是没被灯直射的纸背：比正面暗一档，但仍保留纸张本色，别压成灰板。
            color *= clamp(0.74 + 0.20 * lambert, 0.0, 1.0);
        }

        float3 halfVec = normalize(lightDir + viewDir);
        float spec = pow(max(dot(n, halfVec), 0.0), 36.0) * (1.0 - abs(n.z));
        color += float3(1.0) * spec * 0.35;

        return half4(half3(clamp(color, 0.0, 1.0)), 1.0h);
    }

    vertex Varying baseVertex(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 p = float2(float(vid & 1), float((vid >> 1) & 1));
        Varying out;
        out.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
        out.uv = p;
        out.normal = float3(0.0, 0.0, 1.0);
        return out;
    }

    fragment half4 baseFragment(
        Varying in [[stage_in]],
        constant Uniforms &u [[buffer(0)]],
        texture2d<float> tex [[texture(0)]],
        sampler samp [[sampler(0)]]
    ) {
        float3 color = tex.sample(samp, in.uv).rgb;
        return half4(half3(clamp(color, 0.0, 1.0)), 1.0h);
    }

    fragment half4 shadowFragment(
        Varying in [[stage_in]],
        constant Uniforms &u [[buffer(0)]]
    ) {
        float2 screen = in.uv * u.size;
        float2 d = screen - u.size * 0.5;
        float ca = cos(u.tilt);
        float sa = sin(u.tilt);
        float2 local = float2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
        float lx = u.backward > 0.5 ? -local.x : local.x;
        float extent = abs(u.size.x * ca) + abs(u.size.y * sa);
        float s = lx + extent * 0.5;
        float c = foldPosition(extent, u.progress);
        float dist = s - (c + u.curlRadius);
        if (dist <= 0.0) {
            discard_fragment();
        }
        float alpha = exp(-dist / max(u.shadowWidth, 1.0)) * u.shadowStrength;
        return half4(0.0h, 0.0h, 0.0h, half(clamp(alpha, 0.0, 1.0)));
    }
    """#
}

extension UIColor {
    /// 转成 Metal uniform 用的 RGBA（不引 SwiftUI Color，避免和设计系统门禁的裸色规则冲突）。
    func curlRGBA() -> SIMD4<Float> {
        var r: CGFloat = 1
        var g: CGFloat = 1
        var b: CGFloat = 1
        var a: CGFloat = 1
        if getRed(&r, green: &g, blue: &b, alpha: &a) {
            return SIMD4(Float(r), Float(g), Float(b), 1)
        }
        var w: CGFloat = 1
        if getWhite(&w, alpha: &a) {
            return SIMD4(Float(w), Float(w), Float(w), 1)
        }
        return SIMD4(1, 1, 1, 1)
    }
}
