import Metal
import Testing
import UIKit
@testable import Tomeet

/// Metal 着色器是运行时字符串编译的：编译不过不会让项目编译失败，
/// 只会让渲染器静默返回 nil（翻页不出现）。这里拿真设备把它逼出来。
struct PageCurlRendererTests {
    @Test func rendererCompilesShadersAndBuildsPipelines() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "模拟器应提供 Metal 设备")
        #expect(PageCurlRenderer(device: device) != nil)
    }

    /// 翻页纹理走 `layer.render(in:)` 离屏快照：必须真把文字画出来，而且不能像
    /// `drawHierarchy(afterScreenUpdates:)` 那样慢到让入场动画前干等近一秒。
    @MainActor
    @Test func layerRenderSnapshotDrawsText() throws {
        let pageVC = ReaderHostView.ReaderPageVC(
            theme: .paper,
            insets: UIEdgeInsets(top: 36, left: 28, bottom: 36, right: 28)
        )
        let string = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 24)
        let attributed = NSAttributedString(
            string: string,
            attributes: [
                .font: UIFont.systemFont(ofSize: 18),
                .foregroundColor: UIColor(white: 0.1, alpha: 1)
            ]
        )
        pageVC.configure(text: TextPage(text: attributed, characterRange: NSRange(location: 0, length: attributed.length)))
        let size = CGSize(width: 402, height: 874)
        pageVC.view.frame = CGRect(origin: .zero, size: size)
        pageVC.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            pageVC.view.layer.render(in: context.cgContext)
        }
        let cgImage = try #require(image.cgImage)
        let data = try #require(cgImage.dataProvider?.data) as Data
        let bytes = [UInt8](data)
        let bpp = cgImage.bitsPerPixel / 8
        var darkPixels = 0
        for offset in stride(from: 0, to: bytes.count - bpp, by: bpp) {
            if Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2]) < 300 {
                darkPixels += 1
            }
        }
        #expect(darkPixels > 500, "离屏快照应包含文字像素，而不是一张空白纸")
    }
}
