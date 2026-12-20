import MetalKit
import UIKit

@MainActor
protocol ReaderPagerDelegate: AnyObject {
    /// 取某一全局页的页面控制器（不存在返回 nil）。
    func pager(_ pager: ReaderPagerController, pageFor index: Int) -> UIViewController?
    /// 把某一页离屏渲染成快照（卷页纹理用）。
    func pager(_ pager: ReaderPagerController, snapshotImageFor index: Int, size: CGSize, scale: CGFloat) -> UIImage?
    /// 手势翻页落定：调用方据此更新 viewModel 当前位置。
    func pager(_ pager: ReaderPagerController, didSettleAt index: Int)
    /// 点击了页面（点在页面自身坐标系内）。
    func pager(_ pager: ReaderPagerController, didTapPage page: UIViewController?, at point: CGPoint)
}

/// 阅读器翻页容器。
///
/// 静止时显示真正的 `ReaderPageVC`（选字、高亮、脚注照常）；
/// 拖动/程序化翻页/入场翻页时，在它上面盖一层 `MTKView` 画卷页快照，
/// 落位后再换回真正的页面控制器。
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
    private var flip: ActiveFlip?
    private var pendingDirection: PageTurnDirection?
    private var entrancePending: EntranceRifflePlan?
    private var didStartEntrance = false
    private var entranceScheduled = false
    private var displayLink: CADisplayLink?
    private var animation: ProgressAnimation?
    private var lastLayoutSize: CGSize = .zero
    private var prewarmTask: Task<Void, Never>?
    private var panRecognizer: UIPanGestureRecognizer!
    private var tapRecognizer: UITapGestureRecognizer!

    private struct ActiveFlip {
        let direction: PageTurnDirection
        let fromIndex: Int
        let toIndex: Int
        var progress: Float
        var purpose: Purpose
    }

    private enum Purpose {
        case dragging
        case settling(commit: Bool)
        case programmatic
        case entrance(plan: EntranceRifflePlan, step: Int)
    }

    private struct ProgressAnimation {
        let start: CFTimeInterval
        let duration: TimeInterval
        let from: Float
        let to: Float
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
            // 尺寸变了（旋转/分屏）：旧纹理与进行中的翻页都作废。
            cancelActiveFlip()
        }
        currentPageVC?.view.frame = view.bounds
        mtkView?.frame = view.bounds
        startEntranceIfPossible()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startEntranceIfPossible()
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

    // MARK: - 页面切换

    /// 直接显示某一页（不做动画）。页面无变化时只同步索引。
    func showPage(_ pageVC: UIViewController, at index: Int) {
        currentIndex = index
        trimTextures(around: index)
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
    }

    /// 立即中止进行中的卷页（不做收尾动画），露出底面/当前真页面。
    func cancelActiveFlip() {
        hideCurl()
        flip = nil
    }

    // MARK: - 手势

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard flip == nil, let direction = pendingDirection else { return }
            pendingDirection = nil
            let target = currentIndex + (direction == .forward ? 1 : -1)
            beginFlip(direction: direction, from: currentIndex, to: target, purpose: .dragging)
        case .changed:
            guard var active = flip, case .dragging = active.purpose else { return }
            let progress = PageTurnMotion.dragProgress(
                translationX: gesture.translation(in: view).x,
                width: view.bounds.width,
                direction: active.direction
            )
            active.progress = Float(progress)
            flip = active
            applyProgress(active.progress)
        case .ended, .cancelled, .failed:
            guard var active = flip, case .dragging = active.purpose else {
                pendingDirection = nil
                return
            }
            let velocity = gesture.velocity(in: view).x
            let commit = gesture.state == .ended
                && PageTurnMotion.shouldComplete(
                    progress: CGFloat(active.progress),
                    velocityX: velocity,
                    direction: active.direction
                )
            active.purpose = .settling(commit: commit)
            flip = active
            let target: Float = commit ? 1 : 0
            let duration = PageTurnMotion.settleDuration(
                from: CGFloat(active.progress),
                towards: CGFloat(target)
            )
            animate(from: active.progress, to: target, duration: duration) { [weak self] in
                self?.finishManualSettle(commit: commit)
            }
        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        if let active = flip, case .entrance = active.purpose {
            skipEntrance()
            return
        }
        // 入场翻页还在等首帧/拍快照时被点：直接取消入场，别等动画。
        if entrancePending != nil || entranceScheduled {
            entrancePending = nil
            entranceScheduled = false
            return
        }
        guard flip == nil else { return }
        let point = currentPageVC.map { gesture.location(in: $0.view) } ?? .zero
        delegate?.pager(self, didTapPage: currentPageVC, at: point)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer else { return true }
        guard flip == nil, view.bounds.width > 0, let page = currentPageVC else { return false }
        if let readerPage = page as? ReaderHostView.ReaderPageVC, readerPage.hasActiveSelection {
            return false
        }
        let velocity = panRecognizer.velocity(in: view)
        guard abs(velocity.x) > abs(velocity.y) * 1.2, velocity.x != 0 else { return false }
        let direction: PageTurnDirection = velocity.x < 0 ? .forward : .backward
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
            if let pageVC = delegate?.pager(self, pageFor: target) {
                showPage(pageVC, at: target)
            }
        }
        hideCurl()
        flip = nil
        trimTextures(around: currentIndex)
        prewarmNeighbors()
    }

    // MARK: - 程序化翻页（相邻页跳转）

    func flip(from: Int, to: Int, direction: PageTurnDirection, completion: (() -> Void)? = nil) {
        guard !isEntranceActive, view.bounds.width > 0,
              beginFlip(direction: direction, from: from, to: to, purpose: .programmatic)
        else {
            hideCurl()
            flip = nil
            entrancePending = nil
            if let pageVC = delegate?.pager(self, pageFor: to) {
                showPage(pageVC, at: to)
            }
            completion?()
            return
        }
        animate(from: 0, to: 1, duration: 0.32) { [weak self] in
            guard let self else { return }
            if let pageVC = self.delegate?.pager(self, pageFor: to) {
                self.showPage(pageVC, at: to)
            }
            self.hideCurl()
            self.flip = nil
            self.prewarmNeighbors()
            completion?()
        }
    }

    // MARK: - 入场快速翻页

    func setPendingEntrance(_ plan: EntranceRifflePlan?) {
        entrancePending = plan
        startEntranceIfPossible()
    }

    private var isEntranceActive: Bool {
        if entrancePending != nil { return true }
        if case .entrance = flip?.purpose { return true }
        return false
    }

    private func startEntranceIfPossible() {
        guard let plan = entrancePending, !didStartEntrance, !entranceScheduled, flip == nil,
              let bounds = viewIfLoaded?.bounds, bounds.width > 0, bounds.height > 0,
              mtkView != nil, renderer != nil
        else { return }
        entranceScheduled = true
        Task { @MainActor [weak self] in
            // 等首帧上屏再拍快照：首帧提交前 drawHierarchy 拍到的是全黑。
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, let plan = self.entrancePending,
                  !self.didStartEntrance, self.flip == nil
            else { return }
            self.entranceScheduled = false
            self.didStartEntrance = true
            self.entrancePending = nil
            // 先把这一串要用的页全部拍成纹理，翻动过程中不再卡在离屏快照上。
            let pages = Set(plan.steps.flatMap { [$0.fromPage, $0.toPage] }).sorted()
            for index in pages {
                _ = self.texture(for: index)
            }
            self.startEntranceStep(plan: plan, step: 0)
        }
    }

    private func startEntranceStep(plan: EntranceRifflePlan, step: Int) {
        guard step < plan.steps.count else {
            finishEntrance()
            return
        }
        let target = plan.steps[step]
        guard beginFlip(
            direction: .forward,
            from: target.fromPage,
            to: target.toPage,
            purpose: .entrance(plan: plan, step: step)
        ) else {
            finishEntrance()
            return
        }
        animate(from: 0, to: 1, duration: target.duration) { [weak self] in
            guard let self else { return }
            self.flip = nil
            self.startEntranceStep(plan: plan, step: step + 1)
        }
    }

    private func finishEntrance() {
        hideCurl()
        flip = nil
        entrancePending = nil
        if let pageVC = delegate?.pager(self, pageFor: currentIndex) {
            showPage(pageVC, at: currentIndex)
        }
        trimTextures(around: currentIndex)
        prewarmNeighbors()
    }

    private func skipEntrance() {
        guard isEntranceActive else { return }
        finishEntrance()
    }

    // MARK: - 卷页渲染

    @discardableResult
    private func beginFlip(
        direction: PageTurnDirection,
        from: Int,
        to: Int,
        purpose: Purpose
    ) -> Bool {
        guard flip == nil, let mtkView, let renderer,
              let sheet = texture(for: from), let base = texture(for: to)
        else { return false }
        let width = Float(view.bounds.width)
        renderer.sheetTexture = sheet
        renderer.baseTexture = base
        renderer.backward = direction == .backward
        renderer.curlRadius = max(16, width * 0.065)
        renderer.paperColor = paperColor
        renderer.shadowWidth = max(24, width * 0.22)
        flip = ActiveFlip(direction: direction, fromIndex: from, toIndex: to, progress: 0, purpose: purpose)
        mtkView.isHidden = false
        applyProgress(0)
        return true
    }

    private func applyProgress(_ progress: Float) {
        let clamped = min(max(progress, 0), 1)
        renderer?.progress = clamped
        // 阴影随卷起出现，落位时消失。
        renderer?.shadowStrength = 0.42 * sin(Float.pi * clamped)
        mtkView?.draw()
    }

    private func hideCurl() {
        displayLink?.invalidate()
        displayLink = nil
        animation = nil
        mtkView?.isHidden = true
        renderer?.sheetTexture = nil
        renderer?.baseTexture = nil
    }

    private func animate(from: Float, to: Float, duration: TimeInterval, onComplete: @escaping () -> Void) {
        displayLink?.invalidate()
        animation = ProgressAnimation(
            start: CACurrentMediaTime(),
            duration: max(duration, 0.001),
            from: from,
            to: to,
            onComplete: onComplete
        )
        let link = CADisplayLink(target: self, selector: #selector(displayTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func displayTick(_ link: CADisplayLink) {
        guard let progressAnimation = animation else {
            link.invalidate()
            displayLink = nil
            return
        }
        let elapsed = CACurrentMediaTime() - progressAnimation.start
        let t = min(max(elapsed / progressAnimation.duration, 0), 1)
        let eased = Float(1 - pow(1 - t, 3))
        let progress = progressAnimation.from + (progressAnimation.to - progressAnimation.from) * eased
        if var active = flip {
            active.progress = progress
            flip = active
        }
        applyProgress(progress)
        if t >= 1 {
            link.invalidate()
            displayLink = nil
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

    private func trimTextures(around index: Int) {
        for key in textureCache.keys where abs(key - index) > 1 {
            textureCache.removeValue(forKey: key)
        }
    }

    private func prewarmNeighbors() {
        prewarmTask?.cancel()
        prewarmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            guard self.flip == nil, !self.isEntranceActive else { return }
            let index = self.currentIndex
            _ = self.texture(for: index + 1)
            // 两次离屏快照之间让出一次主线程，别连着卡两拍。
            try? await Task.sleep(for: .milliseconds(24))
            guard !Task.isCancelled, self.flip == nil, !self.isEntranceActive else { return }
            _ = self.texture(for: index - 1)
            self.trimTextures(around: index)
        }
    }
}
