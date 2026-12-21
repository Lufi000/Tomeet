import SwiftUI

/// 动效刻度。和 `UnreadBookPeekView` 里的 `Peek` 一样集中放一处：
/// `shadow(radius:)` / `blur(radius:)` 这类数值不属于圆角刻度，硬套 `Radius` 令牌
/// 只会让门禁闭嘴、却把语义写错。给它们一个有名字的家，既不裸奔又不说谎。
private enum Open {
    /// 整段翻开的曲线 —— 抬起和荡开跑的是**同一次运动**，中间不停。
    static let open: Animation = .spring(response: 0.62, dampingFraction: 0.92)
    /// 合书用的曲线。和 `open` 同一条：倒着走回去时才不会走样。
    static let close: Animation = open
    /// 合书动画播完到拆层的等待。比曲线沉降久一点，早了会在半空把层拆掉。
    static let settleMilliseconds: Int = 900
    /// 「减弱动效」下的交叉淡入时长（秒）。
    static let fadeSeconds: Double = 0.2

    /// 封面投影的模糊半径与下移量。抬起时淡入 —— 没有投影，封面看着就是贴在背景上的。
    static let coverShadow: CGFloat = 24
    static let coverShadowY: CGFloat = 8
    /// 背板压暗浓度。比未读弹层轻：那里要盖住整个书架，这里封面自己就是主角。
    static let backdropDim: Double = 0.22

    /// 封面从书架原位抬到满屏（卷页过渡里的抬起/缩回）时长。
    static let liftSeconds: Double = 0.18
}

/// 「翻开一本书」的全屏呈现层。
///
/// EPUB 走新的连续卷页路径：封面抬起 → 同一套 Metal 卷页引擎把封面卷开 →
/// （解析未完成时纸页继续翻动充当 loading）→ 落到当前页；合书反向。
/// 非 EPUB（PDF/MOBI）或「减弱动效」仍走旧的三层 3D 翻转。
struct BookOpenTransition: View {
    let request: BookOpening.Request
    let onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var transition: BookCurlTransition
    /// 形态进度（旧路径）：0 = 封面还贴在书架上，1 = 书已翻开、阅读器满屏。
    @State private var t: Double = 0
    /// 只在「不演动效」时参与：那时不画封面，只把阅读器交叉淡入。
    @State private var fade: Double = 1
    @State private var didStartClosing = false
    /// 卷页路径：封面抬起进度（0 = 书架原位，1 = 满屏）与背板压暗。
    @State private var liftProgress: Double
    @State private var backdropDim: Double = 0

    init(request: BookOpening.Request, onFinished: @escaping () -> Void) {
        self.request = request
        self.onFinished = onFinished
        _transition = State(initialValue: BookCurlTransition(book: request.book, sourceFrame: request.sourceFrame))
        _liftProgress = State(initialValue: request.sourceFrame == nil ? 1 : 0)
    }

    /// EPUB 且没开「减弱动效」才用连续卷页；其余走旧路径。
    private var usesCurlTransition: Bool {
        guard !reduceMotion else { return false }
        switch request.book.format {
        case .epub, .audiobook: return true
        default: return false
        }
    }

    var body: some View {
        if usesCurlTransition {
            curlBody
        } else {
            legacyBody
        }
    }

    // MARK: - 连续卷页路径

    private var readerVisible: Bool {
        switch transition.phase {
        case .openingCurl, .reading, .closingCurl: return true
        case .lifting, .closingLift, .finished: return false
        }
    }

    private var showsLiftCard: Bool {
        switch transition.phase {
        case .lifting: return request.sourceFrame != nil
        case .closingLift: return true
        default: return false
        }
    }

    private var curlBody: some View {
        ZStack {
            Theme.shadow
                .opacity(backdropDim)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            BookReaderPresenter.view(for: request.book)
                .environment(\.bookCurlTransition, transition)
                .environment(\.bookClose, { closeCurl() })
                .opacity(readerVisible ? 1 : 0)

            if showsLiftCard {
                GeometryReader { proxy in
                    liftCard(canvas: proxy.size)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .task { await runCurlOpen() }
        .onChange(of: transition.phase) { _, phase in
            if phase == .closingLift {
                runCurlCloseLift()
            }
        }
    }

    /// 封面从书架原位平滑放大到满屏（按 2:3 封面比例，铺满高度、两侧出屏裁切），
    /// 终态与 Metal 卷页用的整屏封面页纹理对齐。
    private func liftCard(canvas: CGSize) -> some View {
        let full = CGRect(origin: .zero, size: canvas)
        let source = request.sourceFrame ?? full
        let progress = min(max(liftProgress, 0), 1)
        let rect = interpolatedRect(from: source, to: full, progress: progress)
        let corner = Radius.sm * CGFloat(1 - progress)
        let cardOpacity: Double = (request.sourceFrame == nil && transition.phase == .closingLift)
            ? progress
            : 1
        return CoverArtworkView(book: request.book)
            .frame(width: rect.width, height: rect.height)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(
                color: Theme.shadow.opacity(0.3 * (1 - progress)),
                radius: Open.coverShadow * CGFloat(1 - progress),
                y: Open.coverShadowY * CGFloat(1 - progress)
            )
            .opacity(cardOpacity)
            .position(x: rect.midX, y: rect.midY)
    }

    private func interpolatedRect(from: CGRect, to: CGRect, progress: Double) -> CGRect {
        let center = CGPoint(
            x: from.midX + (to.midX - from.midX) * progress,
            y: from.midY + (to.midY - from.midY) * progress
        )
        let width = from.width + (to.width - from.width) * progress
        let height = from.height + (to.height - from.height) * progress
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    private func runCurlOpen() async {
        if request.sourceFrame != nil {
            withAnimation(.easeInOut(duration: Open.liftSeconds)) {
                liftProgress = 1
                backdropDim = Open.backdropDim
            }
            try? await Task.sleep(for: .milliseconds(Int(Open.liftSeconds * 1000)))
            guard !didStartClosing else { return }
        } else {
            backdropDim = Open.backdropDim
        }
        transition.setPhase(.openingCurl)
    }

    private func closeCurl() {
        guard !didStartClosing else { return }
        didStartClosing = true
        if transition.phase == .lifting {
            transition.setPhase(.closingLift)
        } else {
            transition.setPhase(.closingCurl)
            // 兜底：pager 没接上或动画异常时，别把用户困在 closingCurl。
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                if transition.phase == .closingCurl {
                    transition.setPhase(.closingLift)
                }
            }
        }
    }

    private func runCurlCloseLift() {
        withAnimation(.easeInOut(duration: Open.liftSeconds)) {
            liftProgress = 0
            backdropDim = 0
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(Open.liftSeconds * 1000) + 40))
            guard transition.phase == .closingLift else { return }
            transition.setPhase(.finished)
            onFinished()
        }
    }

    // MARK: - 旧路径（PDF/MOBI 或减弱动效）

    /// 有没有原位坐标可演。开了「减弱动效」就当作没有 —— 一页纸绕着书脊荡开，
    /// 正是这类动画最该被关掉的样子。
    private var isAnimated: Bool {
        request.sourceFrame != nil && !reduceMotion
    }

    private var legacyBody: some View {
        ZStack {
            // 1. 压暗书架。**必须在阅读器之下** —— 它上面只该盖封面。
            Theme.shadow
                .opacity(isAnimated ? Open.backdropDim * BookOpenGeometry.backdropDim(at: t) : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // 2. 阅读器。**不** ignore 安全区：它内部按 `proxy.safeAreaInsets` 算分页内衬，
            //    在这一层把安全区吃掉，正文就会排到灵动岛和 Home 指示条底下。
            BookReaderPresenter.view(for: request.book)
                .environment(\.bookClose, { closeLegacy() })
                .opacity(isAnimated ? BookOpenGeometry.readerOpacity(at: t) : fade)

            // 3. 封面。要的是**整屏**坐标：`sourceFrame` 是全局坐标系的，
            //    画布必须是整屏，两者才对得上。
            if isAnimated {
                GeometryReader { proxy in
                    let pose = BookOpenGeometry(source: request.sourceFrame, canvas: proxy.size).pose(at: t)
                    legacyCover(pose)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .task { await runLegacy() }
    }

    private func legacyCover(_ pose: BookOpenGeometry.Pose) -> some View {
        BookCoverView(book: request.book)
            .frame(width: pose.width, height: pose.height)
            .shadow(
                color: Theme.shadow.opacity(0.3 * pose.lift),
                radius: Open.coverShadow,
                y: Open.coverShadowY
            )
            // 转轴是封面左边缘 = 书脊。必须挂在 `position` **之前**：`position` 会把自身的
            // 布局框撑成整屏，之后再挂旋转，转的就不是书脊而是屏幕左边缘了。
            .rotation3DEffect(
                .degrees(pose.angle),
                axis: (x: 0, y: 1, z: 0),
                anchor: .leading,
                perspective: BookOpenGeometry.perspective
            )
            .position(pose.center)
    }

    private func runLegacy() async {
        guard isAnimated else {
            // 没有原位、或开了「减弱动效」：不画封面，只把阅读器淡进来。
            fade = 0
            t = 1
            withAnimation(.easeOut(duration: Open.fadeSeconds)) { fade = 1 }
            return
        }
        withAnimation(Open.open) { t = 1 }
    }

    /// 合书：`t` 倒着走回 0，封面沿来路落回书架那一格。
    private func closeLegacy() {
        guard !didStartClosing else { return }
        didStartClosing = true
        let settle = isAnimated ? Open.settleMilliseconds : Int(Open.fadeSeconds * 1000) + 50
        if isAnimated {
            withAnimation(Open.close) { t = 0 }
        } else {
            withAnimation(.easeOut(duration: Open.fadeSeconds)) { fade = 0 }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(settle))
            onFinished()
        }
    }
}
