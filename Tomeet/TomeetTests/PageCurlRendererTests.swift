import Metal
import Testing
@testable import Tomeet

/// Metal 着色器是运行时字符串编译的：编译不过不会让项目编译失败，
/// 只会让渲染器静默返回 nil（翻页不出现）。这里拿真设备把它逼出来。
struct PageCurlRendererTests {
    @Test func rendererCompilesShadersAndBuildsPipelines() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "模拟器应提供 Metal 设备")
        #expect(PageCurlRenderer(device: device) != nil)
    }
}
