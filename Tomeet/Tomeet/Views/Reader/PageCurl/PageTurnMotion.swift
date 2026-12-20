import CoreGraphics
import Foundation

/// 翻页方向：forward 从右往左翻到下一页，backward 从左往右翻回上一页。
enum PageTurnDirection: Equatable {
    case forward
    case backward
}

/// 翻页手势的纯逻辑：拖动位移 → 进度、松手后翻过还是弹回、收尾时长。
enum PageTurnMotion {
    /// 松手时认定「甩出去」的速度阈值（pt/s）。
    static let flickVelocity: CGFloat = 420
    /// 慢速松手时翻过所需的最小进度。
    static let commitThreshold: CGFloat = 0.32

    static func dragProgress(translationX: CGFloat, width: CGFloat, direction: PageTurnDirection) -> CGFloat {
        guard width > 0 else { return 0 }
        let raw = direction == .forward ? -translationX / width : translationX / width
        return min(max(raw, 0), 1)
    }

    static func shouldComplete(progress: CGFloat, velocityX: CGFloat, direction: PageTurnDirection) -> Bool {
        // 沿翻页方向的速度为正：快甩决定结果，慢速才看拖过了多少。
        let along = direction == .forward ? -velocityX : velocityX
        if along >= flickVelocity { return true }
        if along <= -flickVelocity { return false }
        return progress >= commitThreshold
    }

    static func settleDuration(from progress: CGFloat, towards target: CGFloat) -> TimeInterval {
        let remaining = abs(target - progress)
        return TimeInterval(0.10 + 0.22 * Double(remaining))
    }
}

/// 重新进入阅读时的入场翻页计划：快速连翻几页，逐页减速，停在当前页。
struct EntranceRifflePlan: Equatable {
    struct Step: Equatable {
        let fromPage: Int
        let toPage: Int
        let duration: TimeInterval
    }

    let steps: [Step]

    var totalDuration: TimeInterval {
        steps.reduce(0) { $0 + $1.duration }
    }

    /// 最多连翻几页。
    static let maxSteps = 3
    /// 每一步的时长：越靠近目标页越慢，落位才有停顿感。
    static let stepDurations: [TimeInterval] = [0.13, 0.17, 0.24]

    /// 从当前页往前取最多 3 页做连续翻动；当前就在首页时不需要过渡。
    static func plan(target: Int) -> EntranceRifflePlan? {
        guard target > 0 else { return nil }
        let count = min(maxSteps, target)
        let start = target - count
        let durations = Array(stepDurations.suffix(count))
        let steps = (0..<count).map { offset in
            Step(
                fromPage: start + offset,
                toPage: start + offset + 1,
                duration: durations[offset]
            )
        }
        return EntranceRifflePlan(steps: steps)
    }
}
