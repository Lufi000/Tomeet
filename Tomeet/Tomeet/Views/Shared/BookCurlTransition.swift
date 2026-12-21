import Observation
import SwiftData
import SwiftUI
import UIKit

/// EPUB 开书/合书的状态机：封面卷开 →（loading 时纸页持续翻）→ 落到当前页；合书反向。
///
/// `BookOpenTransition`（SwiftUI 层：压暗背板 + 封面抬起/缩回）和
/// `ReaderPagerController`（Metal 层：封面卷开、loading 翻页、内容翻页）共用这一个对象：
/// 双方只改 `phase`，对面通过回调接上自己的那半段，保证中间没有任何白屏缝隙。
@MainActor
@Observable
final class BookCurlTransition {
    enum Phase: Equatable {
        /// 封面从书架原位抬起到满屏（SwiftUI 动画）。
        case lifting
        /// 封面（满屏纸页）卷开；pager 从这里接手。
        case openingCurl
        /// 阅读中（正常翻页）。
        case reading
        /// 合书：pager 把内容页反向卷回封面页。
        case closingCurl
        /// 封面从满屏缩回书架原位（SwiftUI 动画）。
        case closingLift
        case finished
    }

    let book: Book
    let sourceFrame: CGRect?
    var phase: Phase = .lifting
    @ObservationIgnored var onPhaseChange: ((Phase) -> Void)?

    init(book: Book, sourceFrame: CGRect?) {
        self.book = book
        self.sourceFrame = sourceFrame
    }

    func setPhase(_ next: Phase) {
        guard phase != next else { return }
        phase = next
        onPhaseChange?(next)
    }
}

private struct BookCurlTransitionKey: EnvironmentKey {
    static let defaultValue: BookCurlTransition? = nil
}

extension EnvironmentValues {
    var bookCurlTransition: BookCurlTransition? {
        get { self[BookCurlTransitionKey.self] }
        set { self[BookCurlTransitionKey.self] = newValue }
    }
}

/// 封面图读取 + 全屏封面页纹理渲染。同步取图，避免 SwiftUI `.task` 异步加载时先闪占位图。
enum BookCoverArtwork {
    static func image(for book: Book) -> UIImage? {
        if let name = book.coverImageName, let image = UIImage(named: name) {
            return image
        }
        if let directoryURL = BookSourceResolver.existingDirectoryURL(for: book),
           let coverURL = try? EPUBCoverExtractor.coverURL(in: directoryURL),
           let image = UIImage(contentsOfFile: coverURL.path) {
            return image
        }
        return nil
    }

    /// 把封面画成整屏封面页（2:3 封面按高度铺满、水平居中裁切），供 Metal 卷页采样。
    static func fullScreenCoverImage(for book: Book, size: CGSize, scale: CGFloat) -> UIImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            drawCover(book: book, in: CGRect(origin: .zero, size: size), context: context.cgContext)
        }
    }

    private static func drawCover(book: Book, in rect: CGRect, context: CGContext) {
        if let image = image(for: book) {
            let imageSize = image.size
            guard imageSize.width > 0, imageSize.height > 0 else { return }
            let fillScale = max(rect.width / imageSize.width, rect.height / imageSize.height)
            let drawSize = CGSize(width: imageSize.width * fillScale, height: imageSize.height * fillScale)
            let drawRect = CGRect(
                x: rect.midX - drawSize.width / 2,
                y: rect.midY - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            context.saveGState()
            context.clip(to: rect)
            image.draw(in: drawRect)
            context.restoreGState()
        } else {
            UIColor(Theme.fill).setFill()
            context.fill(rect)
            let symbolSize = min(rect.width, rect.height) * 0.18
            let config = UIImage.SymbolConfiguration(pointSize: symbolSize, weight: .regular)
            if let symbol = UIImage(systemName: "book.closed", withConfiguration: config)?
                .withTintColor(UIColor(Theme.inkSecondary), renderingMode: .alwaysOriginal) {
                let size = symbol.size
                symbol.draw(in: CGRect(
                    x: rect.midX - size.width / 2,
                    y: rect.midY - size.height / 2,
                    width: size.width,
                    height: size.height
                ))
            }
        }
    }
}

/// 抬起/缩回时 SwiftUI 画的封面卡片：同步加载封面，避免先闪占位图。
struct CoverArtworkView: View {
    let book: Book
    @State private var image: UIImage?

    init(book: Book) {
        self.book = book
        _image = State(initialValue: BookCoverArtwork.image(for: book))
    }

    var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                Theme.fill
                    .overlay {
                        Image(systemName: "book.closed")
                            .resizable()
                            .scaledToFit()
                            .frame(
                                width: proxy.size.width * 0.34,
                                height: proxy.size.height * 0.34
                            )
                            .foregroundStyle(Theme.inkSecondary)
                    }
            }
        }
    }
}
