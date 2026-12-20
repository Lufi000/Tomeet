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

    // MARK: - 入场快速翻页计划

    @Test func entrancePlanSkippedOnFirstPage() {
        #expect(EntranceRifflePlan.plan(target: 0) == nil)
    }

    @Test func entrancePlanEndsOnTargetPage() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 6))
        #expect(plan.steps.count == 3)
        #expect(plan.steps.last?.toPage == 6)
        for (index, step) in plan.steps.enumerated() {
            #expect(step.toPage == step.fromPage + 1)
            if index > 0 {
                #expect(step.fromPage == plan.steps[index - 1].toPage)
            }
        }
    }

    @Test func entrancePlanDecelerates() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 6))
        let durations = plan.steps.map(\.duration)
        #expect(durations == durations.sorted())
        #expect(durations.last! > durations.first!, "最后一页要慢下来，才有落到当前页的停顿感")
    }

    @Test func entrancePlanUsesFewerStepsNearStart() throws {
        let one = try #require(EntranceRifflePlan.plan(target: 1))
        #expect(one.steps.count == 1)
        #expect(one.steps[0].fromPage == 0)
        #expect(one.steps[0].toPage == 1)

        let two = try #require(EntranceRifflePlan.plan(target: 2))
        #expect(two.steps.count == 2)
        #expect(two.steps.first?.fromPage == 0)
        #expect(two.steps.last?.toPage == 2)
    }

    @Test func entrancePlanStaysShortEnoughToNotDelayReading() throws {
        let plan = try #require(EntranceRifflePlan.plan(target: 30))
        #expect(plan.totalDuration < 0.7, "入场翻页不应让用户等")
    }
}
