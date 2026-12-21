import CoreGraphics
import Testing
@testable import Tomeet

/// 单页卷页的手势判定与入场快速翻页计划（纯逻辑，不碰 Metal）。
struct PageCurlPlanTests {

    // MARK: - 拖动进度

    @Test func dragProgressMapsLeftSwipeToForward() {
        #expect(PageTurnMotion.dragProgress(translationX: -150, width: 300, direction: .forward) == 0.5)
    }

    @Test func dragProgressMapsRightSwipeToBackward() {
        #expect(PageTurnMotion.dragProgress(translationX: 150, width: 300, direction: .backward) == 0.5)
    }

    @Test func dragProgressClampsOppositeDirectionToZero() {
        #expect(PageTurnMotion.dragProgress(translationX: 120, width: 300, direction: .forward) == 0)
        #expect(PageTurnMotion.dragProgress(translationX: -120, width: 300, direction: .backward) == 0)
    }

    @Test func dragProgressClampsPastFullWidthToOne() {
        #expect(PageTurnMotion.dragProgress(translationX: -420, width: 300, direction: .forward) == 1)
    }

    @Test func dragProgressIsZeroForZeroWidth() {
        #expect(PageTurnMotion.dragProgress(translationX: -100, width: 0, direction: .forward) == 0)
    }

    // MARK: - 松手判定

    @Test func slowShortDragCancels() {
        #expect(PageTurnMotion.shouldComplete(progress: 0.12, velocityX: -80, direction: .forward) == false)
    }

    @Test func slowDragPastThresholdCommits() {
        // 拖过约四分之一页宽即可翻页（进度现在传的是相对页宽的拖动比例）。
        let quarterDrag = PageTurnMotion.dragProgress(translationX: -100, width: 400, direction: .forward)
        #expect(PageTurnMotion.shouldComplete(progress: quarterDrag, velocityX: -20, direction: .forward))
    }

    @Test func fastLeftFlickCommitsEvenFromSmallProgress() {
        #expect(PageTurnMotion.shouldComplete(progress: 0.08, velocityX: -700, direction: .forward))
    }

    @Test func fastBackFlickCancelsEvenPastThreshold() {
        #expect(PageTurnMotion.shouldComplete(progress: 0.7, velocityX: 700, direction: .forward) == false)
    }

    @Test func backwardDirectionFlipsVelocitySign() {
        #expect(PageTurnMotion.shouldComplete(progress: 0.08, velocityX: 700, direction: .backward))
        #expect(PageTurnMotion.shouldComplete(progress: 0.7, velocityX: -700, direction: .backward) == false)
    }

    @Test func settleDurationGrowsWithRemainingDistance() {
        let near = PageTurnMotion.settleDuration(from: 0.9, towards: 1)
        let far = PageTurnMotion.settleDuration(from: 0.1, towards: 1)
        #expect(far > near)
        #expect(near > 0)
        #expect(far < 0.5)
    }

    // MARK: - 手指跟手（纸角/纸边钉在指尖上）

    private static let pageSize = CGSize(width: 400, height: 800)
    private static let curlRadius: CGFloat = 30

    /// 折纸几何（tilt = 0）：给定进度，纸张自由边（原纸角/纸边）落在屏幕上的 x。
    private static func freeEdgeX(progress: CGFloat, width: CGFloat, radius: CGFloat) -> CGFloat {
        let c = width * (1 - progress)
        let rolled = CGFloat.pi * radius
        if width - c <= rolled {
            return c + radius * sin((width - c) / radius)
        }
        return 2 * c + rolled - width
    }

    @Test func fingerCurlIsFlatBeforeDragging() {
        let state = PageTurnMotion.fingerCurl(
            translation: .zero,
            point: CGPoint(x: 200, y: 400),
            size: Self.pageSize,
            direction: .forward,
            curlRadius: Self.curlRadius
        )
        #expect(state.progress == 0)
        #expect(state.tilt == 0)
    }

    @Test func fingerCurlPinsPageEdgeToFinger() {
        for distance in [CGFloat(10), 40, 94.25, 150, 250, 350] {
            let state = PageTurnMotion.fingerCurl(
                translation: CGPoint(x: -distance, y: 0),
                point: CGPoint(x: 400 - distance, y: 400),
                size: Self.pageSize,
                direction: .forward,
                curlRadius: Self.curlRadius
            )
            let edge = Self.freeEdgeX(progress: state.progress, width: 400, radius: Self.curlRadius)
            #expect(
                abs(edge - (400 - distance)) < 0.5,
                "拖 \(distance)pt，纸边应在指尖 \(400 - distance)，实际 \(edge)"
            )
        }
    }

    @Test func fingerCurlMatchesHandDerivedProgress() {
        // D=94.25≈πR：自由边刚卷过折痕，u=πR，进度=94.25/400。
        let atRollEnd = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -94.25, y: 0), point: CGPoint(x: 305.75, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(abs(atRollEnd.progress - 0.2356) < 0.001)

        // D=200：折痕走一半，u=(200+πR)/2=147.12，进度=147.12/400。
        let half = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -200, y: 0), point: CGPoint(x: 200, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(abs(half.progress - 0.3678) < 0.001)
    }

    @Test func fingerCurlIsAnchoredToDragNotAbsolutePosition() {
        let inMiddle = PageTurnMotion.fingerCurl(
            translation: .zero, point: CGPoint(x: 100, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(inMiddle.progress == 0, "在页面中间起手不该瞬跳到手指位置")

        let fromEdge = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -200, y: 0), point: CGPoint(x: 200, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        let fromMiddle = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -200, y: 0), point: CGPoint(x: 50, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(
            abs(fromEdge.progress - fromMiddle.progress) < 0.0001,
            "同样拖 200pt，起手位置不同进度应一致"
        )
    }

    @Test func fingerCurlTiltsTowardTheFingerSide() {
        let bottom = PageTurnMotion.fingerCurl(
            translation: .zero, point: CGPoint(x: 400, y: 760),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(bottom.tilt < 0)
        let top = PageTurnMotion.fingerCurl(
            translation: .zero, point: CGPoint(x: 400, y: 40),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(top.tilt > 0)
        let bottomBack = PageTurnMotion.fingerCurl(
            translation: .zero, point: CGPoint(x: 0, y: 760),
            size: Self.pageSize, direction: .backward, curlRadius: Self.curlRadius
        )
        #expect(bottomBack.tilt > 0)
    }

    @Test func fingerCurlBackwardMirrorsForward() {
        let forward = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -200, y: 0), point: CGPoint(x: 200, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        let backward = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: 200, y: 0), point: CGPoint(x: 200, y: 400),
            size: Self.pageSize, direction: .backward, curlRadius: Self.curlRadius
        )
        #expect(abs(forward.progress - backward.progress) < 0.0001)
    }

    @Test func fingerCurlClampsDragAgainstDirectionAndPastTheEnd() {
        let wrongWay = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: 150, y: 0), point: CGPoint(x: 300, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(wrongWay.progress == 0)
        let past = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -5000, y: 0), point: CGPoint(x: -100, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(past.progress == 1)
        let zero = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -100, y: 0), point: .zero, size: .zero,
            direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(zero.progress == 0)
    }

    @Test func fingerCurlFullWidthDragCanCommit() {
        let full = PageTurnMotion.fingerCurl(
            translation: CGPoint(x: -400, y: 0), point: CGPoint(x: 0, y: 400),
            size: Self.pageSize, direction: .forward, curlRadius: Self.curlRadius
        )
        #expect(PageTurnMotion.shouldComplete(progress: full.progress, velocityX: -1, direction: .forward))
    }

    // MARK: - 入场快速翻页计划

    @Test func entrancePlanSkippedOnFirstPage() {
        #expect(EntranceRifflePlan.plan(target: 0) == nil)
    }

    @Test func entrancePlanEndsOnTargetPage() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 6))
        #expect(plan.sheets.count == 3)
        #expect(plan.basePage == 6)
        #expect(plan.sheets.last?.toPage == 6)
        for (index, sheet) in plan.sheets.enumerated() {
            #expect(sheet.toPage == sheet.fromPage + 1)
            if index > 0 {
                #expect(sheet.fromPage == plan.sheets[index - 1].toPage)
            }
        }
    }

    @Test func entrancePlanFansOutOverlappingSheets() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 6))
        #expect(plan.sheets[0].delay < plan.sheets[1].delay)
        #expect(plan.sheets[1].delay < plan.sheets[2].delay)
        // 中间某一刻三张纸同时都在翻，进度从先翻的到后翻的依次递减 —— 扇形错开。
        let mid = plan.totalDuration * 0.45
        let first = plan.progress(at: mid, sheetAt: 0)
        let second = plan.progress(at: mid, sheetAt: 1)
        let third = plan.progress(at: mid, sheetAt: 2)
        #expect(first > second && second > third && third > 0)
        #expect(first < 1)
    }

    @Test func entrancePlanSettlesEverythingAtEnd() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 6))
        for index in plan.sheets.indices {
            #expect(plan.progress(at: plan.totalDuration, sheetAt: index) == 1)
        }
        #expect(plan.progress(at: 0, sheetAt: 0) == 0)
        #expect(plan.progress(at: 0, sheetAt: 2) == 0)
    }

    @Test func entrancePlanStartsFrontLoaded() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 6))
        let quarter = plan.progress(at: plan.sheets[0].duration * 0.25, sheetAt: 0)
        let half = plan.progress(at: plan.sheets[0].duration * 0.5, sheetAt: 0)
        #expect(quarter > 0.5, "ease-out：一上来就走得快")
        #expect(half > quarter)
        #expect(plan.progress(at: plan.sheets[0].duration, sheetAt: 0) == 1)
    }

    @Test func entrancePlanUsesFewerSheetsNearStart() throws {
        let one = try #require(EntranceRifflePlan.plan(target: 1))
        #expect(one.sheets.count == 1)
        #expect(one.sheets[0].fromPage == 0)
        #expect(one.sheets[0].toPage == 1)
        #expect(one.basePage == 1)

        let two = try #require(EntranceRifflePlan.plan(target: 2))
        #expect(two.sheets.count == 2)
        #expect(two.sheets.first?.fromPage == 0)
        #expect(two.sheets.last?.toPage == 2)
        #expect(two.basePage == 2)
    }

    @Test func entrancePlanStaysShortEnoughToNotDelayReading() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 30))
        #expect(plan.totalDuration < 0.7, "入场翻页不应让用户等")
    }
}
