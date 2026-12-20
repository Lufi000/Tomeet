import MetalKit
import UIKit

/// 单页卷页的 Metal 渲染器。
///
/// 每帧按画家顺序画三样：
/// 1. 底面页（翻起后露出的下一页/上一页），并按到卷轴的距离压出一道软阴影；
/// 2. 卷起纸页的正面（法线朝观察者）；
/// 3. 卷起纸页的背面（翻过折痕的另一面，带一点正面的透印）。
///
/// 纸页是一条沿 x 轴的纸带绕竖直圆柱折回：折痕 `c` 之前平铺；
/// 之后按弧长绕圆柱卷过半周，再平铺成翻过去的一层（悬在 2R 高处）。
/// 正面/背面拆成两趟画，是因为卷曲处两侧在屏幕上投影重叠、背面总在上方，
/// 用深度缓冲还要处理预览层，直接按面朝向分趟更简单。
final class PageCurlRenderer: NSObject, MTKViewDelegate {
    /// 纵向网格列数，与 shader 里的 `columns` 保持一致。
    static let columns = 128

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let basePipeline: MTLRenderPipelineState
    private let curlPipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState

    // 当前这一帧要画什么，由 ReaderPagerController 设置。
    var sheetTexture: MTLTexture?
    var baseTexture: MTLTexture?
    var progress: Float = 0
    var backward = false
    var paperColor = SIMD4<Float>(1, 1, 1, 1)
    var shadowStrength: Float = 0
    var shadowWidth: Float = 80
    var curlRadius: Float = 22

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
              let baseFragment = library.makeFunction(name: "baseFragment")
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

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge

        let curlPipeline: MTLRenderPipelineState
        let basePipeline: MTLRenderPipelineState
        do {
            curlPipeline = try device.makeRenderPipelineState(descriptor: curlDescriptor)
            basePipeline = try device.makeRenderPipelineState(descriptor: baseDescriptor)
        } catch {
            NSLog("[PageCurl] pipeline creation failed: %@", "\(error)")
            return nil
        }
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            NSLog("[PageCurl] sampler creation failed")
            return nil
        }

        self.device = device
        self.commandQueue = commandQueue
        self.curlPipeline = curlPipeline
        self.basePipeline = basePipeline
        self.sampler = sampler
        super.init()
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
              let base = baseTexture, let sheet = sheetTexture,
              let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }

        var uniforms = Uniforms(
            size: SIMD2(Float(pointSize.width), Float(pointSize.height)),
            progress: progress,
            curlRadius: max(curlRadius, 1),
            backward: backward ? 1 : 0,
            pass: 0,
            shadowStrength: shadowStrength,
            shadowWidth: max(shadowWidth, 1),
            paperColor: paperColor
        )
        let length = MemoryLayout<Uniforms>.stride

        // 1. 底面页 + 卷轴投影
        encoder.setRenderPipelineState(basePipeline)
        encoder.setVertexBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentTexture(base, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // 2/3. 纸页正面、背面
        encoder.setRenderPipelineState(curlPipeline)
        encoder.setFragmentTexture(sheet, index: 0)
        for pass in 0...1 {
            uniforms.pass = Float(pass)
            encoder.setVertexBytes(&uniforms, length: length, index: 0)
            encoder.setFragmentBytes(&uniforms, length: length, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 2 * (Self.columns + 1)
            )
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// 与 shader 里的 `struct Uniforms` 逐字段对应（float2 + 6 个 float + float4 = 48 字节）。
    private struct Uniforms {
        var size: SIMD2<Float>
        var progress: Float
        var curlRadius: Float
        var backward: Float
        var pass: Float
        var shadowStrength: Float
        var shadowWidth: Float
        var paperColor: SIMD4<Float>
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
    static inline float foldPosition(float width, float progress) {
        return width * (1.0 - progress);
    }

    // s 是从「卷轴起始边」量起的材料坐标：forward 从左边量，backward 从右边量。
    static inline FoldSample foldSheet(float x, float c, float radius) {
        FoldSample out;
        if (x <= c) {
            out.x = x;
            out.z = 0.0;
            out.normal = float3(0.0, 0.0, 1.0);
            return out;
        }
        float d = x - c;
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
        const uint columns = 128;
        uint ix = vid / 2;
        uint side = vid % 2;
        float fx = float(ix) / float(columns);
        float y = side == 0 ? 0.0 : u.size.y;
        bool backward = u.backward > 0.5;
        float s = backward ? (1.0 - fx) * u.size.x : fx * u.size.x;
        float c = foldPosition(u.size.x, u.progress);
        FoldSample sheet = foldSheet(s, c, u.curlRadius);
        float screenX = backward ? u.size.x - sheet.x : sheet.x;
        Varying out;
        out.position = float4(screenX / u.size.x * 2.0 - 1.0,
                              1.0 - (y / u.size.y) * 2.0,
                              0.0, 1.0);
        out.uv = float2(fx, side == 0 ? 0.0 : 1.0);
        out.normal = float3(backward ? -sheet.normal.x : sheet.normal.x,
                            sheet.normal.y,
                            sheet.normal.z);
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
            color = mix(paper, showThrough, 0.12);
            color *= 0.86 * clamp(0.62 + 0.30 * lambert, 0.0, 1.0);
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
        float c = foldPosition(u.size.x, u.progress);
        float sx = u.backward > 0.5 ? (1.0 - in.uv.x) : in.uv.x;
        float x = sx * u.size.x;
        float dist = x - (c + u.curlRadius);
        if (dist > 0.0) {
            float shadow = exp(-dist / max(u.shadowWidth, 1.0)) * u.shadowStrength;
            color *= (1.0 - shadow);
        }
        return half4(half3(clamp(color, 0.0, 1.0)), 1.0h);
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
