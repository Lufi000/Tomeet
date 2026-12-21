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
        #expect(PageTurnMotion.shouldComplete(progress: 0.2, velocityX: -80, direction: .forward) == false)
    }

    @Test func slowDragPastThresholdCommits() {
        #expect(PageTurnMotion.shouldComplete(progress: 0.5, velocityX: -20, direction: .forward))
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

    // MARK: - 手指跟手

    @Test func fingerCurlIsFlatAtTheOuterEdge() {
        let size = CGSize(width: 400, height: 800)
        let forward = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 400, y: 400), size: size, direction: .forward
        )
        #expect(abs(forward.progress) < 0.001)
        #expect(forward.tilt == 0)

        let backward = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 0, y: 400), size: size, direction: .backward
        )
        #expect(abs(backward.progress) < 0.001)
    }

    @Test func fingerCurlProgressFollowsFingerHorizontally() {
        let size = CGSize(width: 400, height: 800)
        let middle = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 200, y: 400), size: size, direction: .forward
        )
        #expect(abs(middle.progress - 0.5) < 0.001)

        let farLeft = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 0, y: 400), size: size, direction: .forward
        )
        #expect(abs(farLeft.progress - 1) < 0.001)

        // 手指往回拖：卷起的纸页能原样展开。
        let draggedBack = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 300, y: 400), size: size, direction: .forward
        )
        #expect(draggedBack.progress < middle.progress)
    }

    @Test func fingerCurlTiltsTowardTheFingerSide() {
        let size = CGSize(width: 400, height: 800)
        let bottom = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 400, y: 760), size: size, direction: .forward
        )
        #expect(bottom.tilt < 0)
        let top = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 400, y: 40), size: size, direction: .forward
        )
        #expect(top.tilt > 0)
        let bottomBack = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 0, y: 760), size: size, direction: .backward
        )
        #expect(bottomBack.tilt > 0)
    }

    @Test func fingerAtTheCornerIsStillFlat() {
        let size = CGSize(width: 400, height: 800)
        let corner = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 400, y: 800), size: size, direction: .forward
        )
        #expect(corner.progress < 0.01, "指尖在纸角时折痕正好穿过纸角，页面还没卷起")
    }

    @Test func fingerCurlClampsOutsideThePage() {
        let size = CGSize(width: 400, height: 800)
        let farRight = PageTurnMotion.fingerCurl(
            point: CGPoint(x: 900, y: 400), size: size, direction: .forward
        )
        #expect(farRight.progress == 0)
        let farLeft = PageTurnMotion.fingerCurl(
            point: CGPoint(x: -500, y: 400), size: size, direction: .forward
        )
        #expect(farLeft.progress == 1)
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
