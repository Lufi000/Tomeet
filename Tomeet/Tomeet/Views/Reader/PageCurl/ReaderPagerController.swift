import MetalKit
import UIKit

@MainActor
protocol ReaderPagerDelegate: AnyObject {
    /// 取某一全局页的页面控制器（不存在返回 nil）。
    func pager(_ pager: ReaderPagerController, pageFor index: Int) -> UIViewController?
    /// 把某一页离屏渲染成快照（卷页纹理用）。
    func pager(_ pager: ReaderPagerController, snapshotImageFor index: Int, size: CGSize, scale: CGFloat) -> UIImage?
    /// 整屏封面页画面（封面卷开/合书用）。
    func pager(_ pager: ReaderPagerController, coverImageWith size: CGSize, scale: CGFloat) -> UIImage?
    /// 手势翻页落定：调用方据此更新 viewModel 当前位置。
    func pager(_ pager: ReaderPagerController, didSettleAt index: Int)
    /// 点击了页面（点在页面自身坐标系内）。
    func pager(_ pager: ReaderPagerController, didTapPage page: UIViewController?, at point: CGPoint)
}

/// 阅读器翻页容器（也是 EPUB 开书/合书连续动画的舞台）。
///
/// 静止时显示真正的 `ReaderPageVC`；其余时间在它上面盖一层 `MTKView` 画卷页：
/// 封面卷开 → 解析未完成时纸页持续翻动（翻页即 loading）→ 落入真实页面 / 扇形落到当前页；
/// 合书时反向：当前页卷回封面 → 交还给 `BookOpenTransition` 把封面缩回书架。
@MainActor
final class ReaderPagerController: UIViewController, UIGestureRecognizerDelegate {

    weak var delegate: ReaderPagerDelegate?

    /// 纸页背面的纸张色（跟随阅读主题）。
    var paperColor = SIMD4<Float>(1, 1, 1, 1)

    private(set) var currentIndex = 0
    private(set) var currentPageVC: UIViewController?

    private var mtkView: MTKView?
    private var renderer: PageCurlRenderer?
    private var textureCache: [Int: MTLTexture] = [:]
    private var coverTextureCache: MTLTexture?
    private var blankTextureCache: (color: SIMD4<Float>, texture: MTLTexture)?
    private var lastLayoutSize: CGSize = .zero

    // 开书/合书过渡
    private var transition: BookCurlTransition?
    private var pendingOpeningCurl = false
    private var readyContent: ReadyContent?
    private var contentIndex = 0
    private var hasLandedContent = false

    // 动画状态
    private var flip: ActiveFlip?
    private var animation: ProgressAnimation?
    private var entrance: EntranceState?
    private var coverCurl: CoverCurlState?
    private var loading: LoadingState?
    private var displayLink: CADisplayLink?
    private var pendingDirection: PageTurnDirection?
    /// 手动拖动只记最新指尖位置，由 display link 每帧画一次（不在触摸回调里同步 draw）。
    private var dragNeedsDraw = false
    private var prewarmTask: Task<Void, Never>?
    private var panRecognizer: UIPanGestureRecognizer!
    private var tapRecognizer: UITapGestureRecognizer!

    /// 斜向折痕：正/反向互为镜像，从纸角先起卷。
    private static let curlTilt: Float = 0.16
    /// 卷轴半径占屏宽的比例。
    private static let curlRadiusRatio: Float = 0.075
    /// 封面卷开 / 反卷回封面 / 空页→目标页 / 合书内容页反向卷回的时长。
    private static let coverCurlDuration: TimeInterval = 0.30
    private static let closeCurlDuration: TimeInterval = 0.28
    private static let landingFlipDuration: TimeInterval = 0.26
    /// loading 阶段每张空白纸翻动的周期。
    private static let loadingCycleDuration: TimeInterval = 0.24

    private struct ReadyContent {
        let index: Int
        let plan: EntranceRifflePlan?
    }

    private struct ActiveFlip {
        let direction: PageTurnDirection
        let fromIndex: Int
        let toIndex: Int
        var progress: Float
        var tilt: Float
        let purpose: Purpose
        let sheetTexture: MTLTexture
        let baseTexture: MTLTexture
        let curlRadius: Float
    }

    private enum Purpose {
        case dragging
        case settling(commit: Bool)
        case programmatic
        case landing
        case closing
    }

    private struct EntranceState {
        let plan: EntranceRifflePlan
        let targetIndex: Int
        let startTime: CFTimeInterval
        /// 与 `plan.sheets` 同序：最前面先翻的那张在前。
        let sheetTextures: [MTLTexture?]
        let baseTexture: MTLTexture
    }

    private struct CoverCurlState {
        let texture: MTLTexture
        let baseTexture: MTLTexture
        let baseIsRealPage: Bool
        let startTime: CFTimeInterval
        let duration: TimeInterval
        let fromProgress: Float
        let toProgress: Float
        /// true = 合书的反向动画，结束后把舞台交回 SwiftUI 缩封面。
        let closesBook: Bool
        let radius: Float
        let tilt: Float
    }

    private struct LoadingState {
        let startTime: CFTimeInterval
        /// 内容就绪后，当前这一圈翻完就落地。
        var landingAtCycle: Int?
    }

    private struct ProgressAnimation {
        let start: CFTimeInterval
        let duration: TimeInterval
        let from: Float
        let to: Float
        let easeInOut: Bool
        let onComplete: () -> Void
    }

    // MARK: - 生命周期

    override func loadView() {
        let root = UIView()
        root.backgroundColor = .clear
        view = root

        if let metalView = makeMetalView() {
            metalView.frame = root.bounds
            metalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            metalView.isHidden = true
            metalView.isUserInteractionEnabled = false
            root.addSubview(metalView)
            mtkView = metalView
        }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        root.addGestureRecognizer(pan)
        panRecognizer = pan

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        root.addGestureRecognizer(tap)
        tapRecognizer = tap
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if size != lastLayoutSize {
            lastLayoutSize = size
            textureCache.removeAll()
            coverTextureCache = nil
            blankTextureCache = nil
            // 尺寸变了（旋转/分屏/首帧布局）：旧纹理与进行中的翻页作废，
            // 但开书过渡的待启动标记要保留，稍后会按新尺寸重新起卷。
            hideCurl()
            currentPageVC?.view.isHidden = false
        }
        currentPageVC?.view.frame = view.bounds
        mtkView?.frame = view.bounds
        if pendingOpeningCurl {
            startOpeningCurlIfPossible()
        }
    }

    private func makeMetalView() -> MTKView? {
        guard let device = MTLCreateSystemDefaultDevice(),
              let renderer = PageCurlRenderer(device: device)
        else { return nil }
        let metalView = MTKView(frame: .zero, device: device)
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.framebufferOnly = true
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = false
        metalView.delegate = renderer
        self.renderer = renderer
        return metalView
    }

    // MARK: - 与开书/合书过渡对接

    func attach(transition newTransition: BookCurlTransition?) {
        guard let newTransition, transition !== newTransition else { return }
        transition = newTransition
        newTransition.onPhaseChange = { [weak self] phase in
            self?.handleTransitionPhase(phase)
        }
        handleTransitionPhase(newTransition.phase)
    }

    private func handleTransitionPhase(_ phase: BookCurlTransition.Phase) {
        switch phase {
        case .lifting, .reading, .closingLift, .finished:
            break
        case .openingCurl:
            pendingOpeningCurl = true
            startOpeningCurlIfPossible()
        case .closingCurl:
            startClosing()
        }
    }

    private func startOpeningCurlIfPossible() {
        guard pendingOpeningCurl, let mtkView, let renderer,
              let bounds = viewIfLoaded?.bounds, bounds.width > 0, bounds.height > 0,
              flip == nil, entrance == nil, coverCurl == nil, loading == nil
        else { return }
        pendingOpeningCurl = false
        let size = bounds.size
        guard let coverTex = coverTexture(size: size) else {
            landWithoutCover()
            return
        }
        let baseTex: MTLTexture
        var baseIsReal = false
        if let ready = readyContent {
            let basePage = ready.plan?.sheets.first?.fromPage ?? ready.index
            if let pageTex = texture(for: basePage) {
                baseTex = pageTex
                baseIsReal = true
            } else if let blank = blankTexture() {
                baseTex = blank
            } else {
                landWithoutCover()
                return
            }
        } else if let blank = blankTexture() {
            baseTex = blank
        } else {
            landWithoutCover()
            return
        }
        let width = Float(size.width)
        coverCurl = CoverCurlState(
            texture: coverTex,
            baseTexture: baseTex,
            baseIsRealPage: baseIsReal,
            startTime: CACurrentMediaTime(),
            duration: Self.coverCurlDuration,
            fromProgress: 0,
            toProgress: 1,
            closesBook: false,
            radius: max(18, width * 0.085),
            tilt: -Self.curlTilt
        )
        currentPageVC?.view.isHidden = true
        mtkView.isHidden = false
        startDisplayLink()
        drawCoverCurl(progress: 0)
    }

    private func landWithoutCover() {
        if let ready = readyContent {
            if let plan = ready.plan {
                startEntranceRiffle(plan: plan, target: ready.index)
            } else {
                finishLandingOnPage(ready.index)
            }
        } else {
            startLoadingRiffle()
        }
    }

    // MARK: - 内容就绪 / 失败

    /// 分页完成：记下当前页与入场计划。封面/loading 动画会自己找合适的时机落到真实页面。
    func deliverContent(initialIndex: Int, entrancePlan: EntranceRifflePlan?) {
        readyContent = ReadyContent(index: initialIndex, plan: entrancePlan)
        contentIndex = initialIndex

        if transition == nil && !hasLandedContent {
            hasLandedContent = true
            if let entrancePlan {
                startEntranceRiffle(plan: entrancePlan, target: initialIndex)
            } else {
                finishLandingOnPage(initialIndex)
            }
            return
        }
        if pendingOpeningCurl || coverCurl != nil || entrance != nil {
            return
        }
        if var state = loading {
            let elapsed = CACurrentMediaTime() - state.startTime
            state.landingAtCycle = Int(elapsed / Self.loadingCycleDuration) + 1
            loading = state
            return
        }
        if hasLandedContent {
            // 已在阅读中（重新排版/换字号后 session 重建）：直接换页。
            finishLandingOnPage(initialIndex)
        }
    }

    func contentFailed() {
        pendingOpeningCurl = false
        hideCurl()
        readyContent = nil
        if transition != nil {
            transition?.setPhase(.reading)
        }
    }

    // MARK: - 页面切换

    private var isPresentingTransition: Bool {
        pendingOpeningCurl || coverCurl != nil || loading != nil || entrance != nil
    }

    /// 直接显示某一页（不做动画）。页面无变化时只同步索引。
    func showPage(_ pageVC: UIViewController, at index: Int) {
        currentIndex = index
        trimTextures(around: index)
        pageVC.view.isHidden = isPresentingTransition
        guard currentPageVC !== pageVC else { return }
        if let old = currentPageVC {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(pageVC.view, at: 0)
        pageVC.didMove(toParent: self)
        currentPageVC = pageVC
        prewarmNeighbors()
    }

    func invalidateTextures() {
        textureCache.removeAll()
        coverTextureCache = nil
        blankTextureCache = nil
    }

    /// 立即中止进行中的卷页（不做收尾动画），露出当前真页面。
    func cancelActiveFlip() {
        hideCurl()
        pendingOpeningCurl = false
        currentPageVC?.view.isHidden = false
    }

    private func finishLandingOnPage(_ index: Int) {
        hideCurl()
        pendingOpeningCurl = false
        hasLandedContent = true
        contentIndex = index
        if let pageVC = delegate?.pager(self, pageFor: index) {
            showPage(pageVC, at: index)
        }
        currentPageVC?.view.isHidden = false
        trimTextures(around: index)
        prewarmNeighbors()
        if transition?.phase == .openingCurl {
            transition?.setPhase(.reading)
        }
    }

    // MARK: - 手势（跟手卷页）

    private var isTransitionActive: Bool {
        pendingOpeningCurl || coverCurl != nil || loading != nil || entrance != nil
            || (transition != nil && !hasLandedContent)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard flip == nil, let direction = pendingDirection, !isTransitionActive else { return }
            pendingDirection = nil
            let target = currentIndex + (direction == .forward ? 1 : -1)
            guard let sheet = texture(for: currentIndex), let base = texture(for: target) else { return }
            let defaultTilt: Float = direction == .forward ? -Self.curlTilt : Self.curlTilt
            guard startFlip(
                sheet: sheet,
                base: base,
                direction: direction,
                from: currentIndex,
                to: target,
                tilt: defaultTilt,
                purpose: .dragging
            ) else { return }
            startDisplayLink()
            updateManualDrag(with: gesture)
        case .changed:
            guard flip != nil else { return }
            updateManualDrag(with: gesture)
        case .ended, .cancelled, .failed:
            guard var active = flip, case .dragging = active.purpose else {
                pendingDirection = nil
                return
            }
            let velocity = gesture.velocity(in: view).x
            // 用相对页宽的拖动位移判断是否翻过：progress 会被 tilt 后的 extent 摊薄，
            // 直接拿它比对阈值会变成「要拖大半屏才翻页」。
            let draggedFraction = PageTurnMotion.dragProgress(
                translationX: gesture.translation(in: view).x,
                width: view.bounds.width,
                direction: active.direction
            )
            let commit = gesture.state == .ended
                && PageTurnMotion.shouldComplete(
                    progress: draggedFraction,
                    velocityX: velocity,
                    direction: active.direction
                )
            active = ActiveFlip(
                direction: active.direction,
                fromIndex: active.fromIndex,
                toIndex: active.toIndex,
                progress: active.progress,
                tilt: active.tilt,
                purpose: .settling(commit: commit),
                sheetTexture: active.sheetTexture,
                baseTexture: active.baseTexture,
                curlRadius: active.curlRadius
            )
            flip = active
            let target: Float = commit ? 1 : 0
            let duration = PageTurnMotion.settleDuration(
                from: CGFloat(active.progress),
                towards: CGFloat(target)
            )
            animate(from: active.progress, to: target, duration: duration, easeInOut: false) { [weak self] in
                self?.finishManualSettle(commit: commit)
            }
        default:
            break
        }
    }

    private func updateManualDrag(with gesture: UIPanGestureRecognizer) {
        guard var active = flip, case .dragging = active.purpose else { return }
        let finger = PageTurnMotion.fingerCurl(
            translation: gesture.translation(in: view),
            point: gesture.location(in: view),
            size: view.bounds.size,
            direction: active.direction,
            curlRadius: CGFloat(active.curlRadius)
        )
        active.progress = Float(finger.progress)
        active.tilt = finger.tilt
        flip = active
        dragNeedsDraw = true
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        if entrance != nil {
            finishEntrance()
            return
        }
        guard flip == nil, !isPresentingTransition else { return }
        let point = currentPageVC.map { gesture.location(in: $0.view) } ?? .zero
        delegate?.pager(self, didTapPage: currentPageVC, at: point)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer else { return true }
        guard flip == nil, !isTransitionActive, view.bounds.width > 0, let page = currentPageVC else { return false }
        if let readerPage = page as? ReaderHostView.ReaderPageVC, readerPage.hasActiveSelection {
            return false
        }
        // 用累计位移判方向（比瞬时速度稳、不过严）：起手斜一点也能跟手翻，不会整次作废。
        let translation = panRecognizer.translation(in: view)
        let delta = translation == .zero ? panRecognizer.velocity(in: view) : translation
        guard abs(delta.x) > abs(delta.y), delta.x != 0 else { return false }
        let direction: PageTurnDirection = delta.x < 0 ? .forward : .backward
        let target = currentIndex + (direction == .forward ? 1 : -1)
        guard delegate?.pager(self, pageFor: target) != nil else { return false }
        pendingDirection = direction
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === tapRecognizer && otherGestureRecognizer is UIPanGestureRecognizer
    }

    // MARK: - 手动翻页收尾

    private func finishManualSettle(commit: Bool) {
        guard let active = flip, case .settling = active.purpose else { return }
        if commit {
            let target = active.toIndex
            delegate?.pager(self, didSettleAt: target)
            finishLandingOnPage(target)
        } else {
            hideCurl()
            trimTextures(around: currentIndex)
            prewarmNeighbors()
        }
    }

    // MARK: - 程序化翻页（相邻页跳转）

    func flip(from: Int, to: Int, direction: PageTurnDirection, completion: (() -> Void)? = nil) {
        guard hasLandedContent, flip == nil, !isTransitionActive, view.bounds.width > 0,
              let sheet = texture(for: from), let base = texture(for: to),
              startFlip(
                sheet: sheet,
                base: base,
                direction: direction,
                from: from,
                to: to,
                tilt: direction == .forward ? -Self.curlTilt : Self.curlTilt,
                purpose: .programmatic
              )
        else {
            hideCurl()
            pendingOpeningCurl = false
            if let pageVC = delegate?.pager(self, pageFor: to) {
                showPage(pageVC, at: to)
            }
            currentPageVC?.view.isHidden = false
            hasLandedContent = true
            completion?()
            return
        }
        animate(from: 0, to: 1, duration: 0.26, easeInOut: false) { [weak self] in
            guard let self else { return }
            self.finishLandingOnPage(to)
            completion?()
        }
    }

    // MARK: - 入场扇形快速翻页

    private func startEntranceRiffle(plan: EntranceRifflePlan, target: Int) {
        guard let baseTex = texture(for: target) else {
            finishLandingOnPage(target)
            return
        }
        let sheetTextures = plan.sheets.map { texture(for: $0.fromPage) }
        guard sheetTextures.contains(where: { $0 != nil }) else {
            finishLandingOnPage(target)
            return
        }
        currentPageVC?.view.isHidden = true
        entrance = EntranceState(
            plan: plan,
            targetIndex: target,
            startTime: CACurrentMediaTime(),
            sheetTextures: sheetTextures,
            baseTexture: baseTex
        )
        flip = nil
        coverCurl = nil
        loading = nil
        mtkView?.isHidden = false
        startDisplayLink()
        tickEntrance()
    }

    private func tickEntrance() {
        guard let state = entrance, let renderer, let mtkView else { return }
        let elapsed = CACurrentMediaTime() - state.startTime
        let width = Float(view.bounds.width)
        let baseRadius = max(16, width * Self.curlRadiusRatio)

        // 由下到上画：后翻的那张在最下面，最先翻的那张盖在最上面。
        var sheets: [PageCurlRenderer.CurlSheet] = []
        for index in stride(from: state.plan.sheets.count - 1, through: 0, by: -1) {
            let progress = Float(state.plan.progress(at: elapsed, sheetAt: index))
            guard let texture = state.sheetTextures[index] else { continue }
            let radius = baseRadius * (1 + 0.08 * Float(state.plan.sheets.count - 1 - index))
            sheets.append(PageCurlRenderer.CurlSheet(
                texture: texture,
                progress: progress,
                backward: false,
                curlRadius: radius,
                tilt: -Self.curlTilt,
                shadowStrength: 0.42 * sin(Float.pi * progress)
            ))
        }
        renderer.baseTexture = state.baseTexture
        renderer.paperColor = paperColor
        renderer.shadowWidth = max(24, width * 0.24)
        renderer.sheets = sheets
        mtkView.draw()

        if elapsed >= state.plan.totalDuration {
            finishEntrance()
        }
    }

    private func finishEntrance() {
        guard let state = entrance else { return }
        finishLandingOnPage(state.targetIndex)
    }

    // MARK: - 空页 → 目标页（没有入场计划时的落地翻页）

    private func startBlankToTargetFlip(target: Int) {
        guard let blank = blankTexture(), let baseTex = texture(for: target) else {
            finishLandingOnPage(target)
            return
        }
        guard startFlip(
            sheet: blank,
            base: baseTex,
            direction: .forward,
            from: target,
            to: target,
            tilt: -Self.curlTilt,
            purpose: .landing
        ) else {
            finishLandingOnPage(target)
            return
        }
        animate(from: 0, to: 1, duration: Self.landingFlipDuration, easeInOut: false) { [weak self] in
            self?.finishLandingOnPage(target)
        }
    }

    // MARK: - loading：空白纸页持续翻动，翻页即加载

    private func startLoadingRiffle() {
        guard blankTexture() != nil, let mtkView else {
            hideCurl()
            return
        }
        loading = LoadingState(startTime: CACurrentMediaTime(), landingAtCycle: nil)
        coverCurl = nil
        entrance = nil
        flip = nil
        mtkView.isHidden = false
        startDisplayLink()
        tickLoading()
    }

    private func tickLoading() {
        guard var state = loading, let renderer, let mtkView, let blank = blankTexture() else { return }
        let elapsed = CACurrentMediaTime() - state.startTime
        let cyclePos = elapsed / Self.loadingCycleDuration
        let cycleIndex = Int(cyclePos)
        let frac = cyclePos - Double(cycleIndex)

        if state.landingAtCycle == nil, readyContent != nil {
            state.landingAtCycle = cycleIndex + 1
            loading = state
        }
        if let landingCycle = state.landingAtCycle, cycleIndex >= landingCycle {
            loading = nil
            if let ready = readyContent {
                if let plan = ready.plan {
                    startEntranceRiffle(plan: plan, target: ready.index)
                } else {
                    startBlankToTargetFlip(target: ready.index)
                }
            } else {
                loading = state
            }
            return
        }

        let eased = frac * frac * (3 - 2 * frac)
        let progress = Float(eased)
        let width = Float(view.bounds.width)
        renderer.baseTexture = blank
        renderer.paperColor = paperColor
        renderer.shadowWidth = max(24, width * 0.24)
        renderer.sheets = [PageCurlRenderer.CurlSheet(
            texture: blank,
            progress: progress,
            backward: false,
            curlRadius: max(18, width * 0.08),
            tilt: -Self.curlTilt,
            shadowStrength: 0.42 * sin(Float.pi * progress)
        )]
        mtkView.draw()
    }

    // MARK: - 封面卷页渲染

    private func drawCoverCurl(progress: Float) {
        guard let state = coverCurl, let renderer, let mtkView else { return }
        renderer.baseTexture = state.baseTexture
        renderer.paperColor = paperColor
        renderer.shadowWidth = max(24, Float(view.bounds.width) * 0.24)
        renderer.sheets = [PageCurlRenderer.CurlSheet(
            texture: state.texture,
            progress: min(max(progress, 0), 1),
            backward: false,
            curlRadius: state.radius,
            tilt: state.tilt,
            shadowStrength: 0.42 * sin(Float.pi * min(max(progress, 0), 1))
        )]
        mtkView.draw()
    }

    private func tickCoverCurl() {
        guard let state = coverCurl else { return }
        let elapsed = CACurrentMediaTime() - state.startTime
        let raw = min(max(elapsed / max(state.duration, 0.001), 0), 1)
        if raw >= 1 {
            if state.closesBook {
                coverCurl = nil
                finishClosingToCover()
            } else {
                coverCurl = nil
                finishOpeningCurl(baseIsRealPage: state.baseIsRealPage)
            }
            return
        }
        let eased = raw * raw * (3 - 2 * raw)
        let progress = state.fromProgress + (state.toProgress - state.fromProgress) * Float(eased)
        drawCoverCurl(progress: progress)
    }

    private func finishOpeningCurl(baseIsRealPage: Bool) {
        if let ready = readyContent {
            if baseIsRealPage {
                if let plan = ready.plan {
                    startEntranceRiffle(plan: plan, target: ready.index)
                } else {
                    finishLandingOnPage(ready.index)
                }
            } else if let plan = ready.plan {
                startEntranceRiffle(plan: plan, target: ready.index)
            } else {
                startBlankToTargetFlip(target: ready.index)
            }
        } else {
            startLoadingRiffle()
        }
    }

    // MARK: - 合书：内容页反向卷回封面

    private func startClosing() {
        if let state = coverCurl {
            if state.baseIsRealPage {
                startClosingFromContent()
            } else {
                let elapsed = CACurrentMediaTime() - state.startTime
                let raw = min(max(elapsed / max(state.duration, 0.001), 0), 1)
                let eased = Float(raw * raw * (3 - 2 * raw))
                let current = state.fromProgress + (state.toProgress - state.fromProgress) * eased
                let distance = abs(current)
                coverCurl = CoverCurlState(
                    texture: state.texture,
                    baseTexture: state.baseTexture,
                    baseIsRealPage: false,
                    startTime: CACurrentMediaTime(),
                    duration: max(0.16, 0.38 * Double(distance)),
                    fromProgress: current,
                    toProgress: 0,
                    closesBook: true,
                    radius: state.radius,
                    tilt: state.tilt
                )
                mtkView?.isHidden = false
                startDisplayLink()
            }
            return
        }
        if loading != nil {
            loading = nil
            if let cover = coverTexture(size: view.bounds.size), let blank = blankTexture() {
                coverCurl = CoverCurlState(
                    texture: cover,
                    baseTexture: blank,
                    baseIsRealPage: false,
                    startTime: CACurrentMediaTime(),
                    duration: 0.38,
                    fromProgress: 1,
                    toProgress: 0,
                    closesBook: true,
                    radius: max(18, Float(view.bounds.width) * 0.085),
                    tilt: -Self.curlTilt
                )
                mtkView?.isHidden = false
                startDisplayLink()
            } else {
                finishClosingToCover()
            }
            return
        }
        startClosingFromContent()
    }

    private func startClosingFromContent() {
        let size = view.bounds.size
        let scale = max(view.window?.screen.scale ?? UIScreen.current?.scale ?? 2, 1)
        guard size.width > 0, size.height > 0,
              let pageImage = delegate?.pager(self, snapshotImageFor: contentIndex, size: size, scale: scale),
              let pageTex = renderer?.makeTexture(from: pageImage),
              let coverTex = coverTexture(size: size)
        else {
            finishClosingToCover()
            return
        }
        stopDisplayLink()
        animation = nil
        entrance = nil
        loading = nil
        coverCurl = nil
        flip = nil
        let active = ActiveFlip(
            direction: .backward,
            fromIndex: contentIndex,
            toIndex: contentIndex,
            progress: 0,
            tilt: Self.curlTilt,
            purpose: .closing,
            sheetTexture: pageTex,
            baseTexture: coverTex,
            curlRadius: max(16, Float(size.width) * Self.curlRadiusRatio)
        )
        flip = active
        mtkView?.isHidden = false
        applyProgress(0)
        animate(from: 0, to: 1, duration: Self.closeCurlDuration, easeInOut: true) { [weak self] in
            self?.finishClosingToCover()
        }
    }

    private func finishClosingToCover() {
        hideCurl()
        pendingOpeningCurl = false
        currentPageVC?.view.isHidden = false
        transition?.setPhase(.closingLift)
    }

    // MARK: - 单张卷页（手动 / 程序化 / 落地 / 合书）

    @discardableResult
    private func startFlip(
        sheet: MTLTexture,
        base: MTLTexture,
        direction: PageTurnDirection,
        from: Int,
        to: Int,
        tilt: Float,
        purpose: Purpose
    ) -> Bool {
        guard flip == nil, entrance == nil, coverCurl == nil, loading == nil,
              let mtkView, let renderer
        else { return false }
        let width = Float(view.bounds.width)
        let active = ActiveFlip(
            direction: direction,
            fromIndex: from,
            toIndex: to,
            progress: 0,
            tilt: tilt,
            purpose: purpose,
            sheetTexture: sheet,
            baseTexture: base,
            curlRadius: max(16, width * Self.curlRadiusRatio)
        )
        flip = active
        renderer.paperColor = paperColor
        mtkView.isHidden = false
        applyProgress(0)
        return true
    }

    private func applyProgress(_ progress: Float) {
        guard let active = flip, let renderer, let mtkView else { return }
        let clamped = min(max(progress, 0), 1)
        renderer.baseTexture = active.baseTexture
        renderer.paperColor = paperColor
        renderer.shadowWidth = max(24, Float(view.bounds.width) * 0.24)
        renderer.sheets = [PageCurlRenderer.CurlSheet(
            texture: active.sheetTexture,
            progress: clamped,
            backward: active.direction == .backward,
            curlRadius: active.curlRadius,
            tilt: active.tilt,
            shadowStrength: 0.42 * sin(Float.pi * clamped)
        )]
        mtkView.draw()
    }

    private func hideCurl() {
        stopDisplayLink()
        animation = nil
        flip = nil
        entrance = nil
        coverCurl = nil
        loading = nil
        mtkView?.isHidden = true
        renderer?.baseTexture = nil
        renderer?.sheets = []
        dragNeedsDraw = false
    }

    // MARK: - 动画驱动

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(displayTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func animate(
        from: Float,
        to: Float,
        duration: TimeInterval,
        easeInOut: Bool,
        onComplete: @escaping () -> Void
    ) {
        animation = ProgressAnimation(
            start: CACurrentMediaTime(),
            duration: max(duration, 0.001),
            from: from,
            to: to,
            easeInOut: easeInOut,
            onComplete: onComplete
        )
        startDisplayLink()
    }

    @objc private func displayTick(_ link: CADisplayLink) {
        if coverCurl != nil {
            tickCoverCurl()
            return
        }
        if entrance != nil {
            tickEntrance()
            return
        }
        if loading != nil {
            tickLoading()
            return
        }
        if animation != nil {
            tickAnimation()
            return
        }
        if let active = flip, case .dragging = active.purpose {
            if dragNeedsDraw {
                dragNeedsDraw = false
                applyProgress(active.progress)
            }
            return
        }
        stopDisplayLink()
    }

    private func tickAnimation() {
        guard let progressAnimation = animation else {
            stopDisplayLink()
            return
        }
        let elapsed = CACurrentMediaTime() - progressAnimation.start
        let t = min(max(elapsed / progressAnimation.duration, 0), 1)
        let eased: Float
        if progressAnimation.easeInOut {
            eased = Float(t * t * (3 - 2 * t))
        } else {
            eased = Float(1 - pow(1 - t, 3))
        }
        let progress = progressAnimation.from + (progressAnimation.to - progressAnimation.from) * eased
        if var active = flip {
            active.progress = progress
            flip = active
        }
        applyProgress(progress)
        if t >= 1 {
            animation = nil
            progressAnimation.onComplete()
        }
    }

    // MARK: - 快照纹理

    private func texture(for index: Int) -> MTLTexture? {
        if let cached = textureCache[index] { return cached }
        guard let renderer, let delegate,
              view.bounds.width > 0, view.bounds.height > 0
        else { return nil }
        let size = view.bounds.size
        let scale = max(view.window?.screen.scale ?? UIScreen.current?.scale ?? 2, 1)
        guard let image = delegate.pager(self, snapshotImageFor: index, size: size, scale: scale),
              let texture = renderer.makeTexture(from: image)
        else { return nil }
        textureCache[index] = texture
        return texture
    }

    private func coverTexture(size: CGSize) -> MTLTexture? {
        if let cached = coverTextureCache { return cached }
        guard let renderer, let delegate, size.width > 0, size.height > 0 else { return nil }
        let scale = max(view.window?.screen.scale ?? UIScreen.current?.scale ?? 2, 1)
        guard let image = delegate.pager(self, coverImageWith: size, scale: scale),
              let texture = renderer.makeTexture(from: image)
        else { return nil }
        coverTextureCache = texture
        return texture
    }

    private func blankTexture() -> MTLTexture? {
        if let cached = blankTextureCache, cached.color == paperColor {
            return cached.texture
        }
        guard let renderer, let texture = renderer.makeSolidTexture(color: paperColor) else { return nil }
        blankTextureCache = (paperColor, texture)
        return texture
    }

    private func trimTextures(around index: Int) {
        for key in textureCache.keys where abs(key - index) > 1 {
            textureCache.removeValue(forKey: key)
        }
    }

    private func prewarmNeighbors() {
        prewarmTask?.cancel()
        prewarmTask = Task { @MainActor [weak self] in
            // 只让出一帧给 SwiftUI/收尾更新，随后立刻备好当前页与前后页纹理，
            // 手指起拖时 texture(for:) 全部命中缓存，不在 .began 里同步快照卡一下。
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, let self else { return }
            guard self.flip == nil, !self.isTransitionActive else { return }
            let index = self.currentIndex
            _ = self.texture(for: index)
            try? await Task.sleep(for: .milliseconds(24))
            guard !Task.isCancelled, self.flip == nil, !self.isTransitionActive else { return }
            _ = self.texture(for: index + 1)
            try? await Task.sleep(for: .milliseconds(24))
            guard !Task.isCancelled, self.flip == nil, !self.isTransitionActive else { return }
            _ = self.texture(for: index - 1)
            self.trimTextures(around: index)
        }
    }
}
