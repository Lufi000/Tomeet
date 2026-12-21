import CoreGraphics
import Foundation

/// 翻页方向：forward 从右往左翻到下一页，backward 从左往右翻回上一页。
enum PageTurnDirection: Equatable {
    case forward
    case backward
}

/// 手指驱动的卷页状态：折痕线穿过指尖，角度由指尖的上下位置决定。
struct CurlFingerState: Equatable {
    let progress: CGFloat
    let tilt: Float
}

/// 翻页手势的纯逻辑：拖动位移 → 进度、松手后翻过还是弹回、收尾时长。
enum PageTurnMotion {
    /// 松手时认定「甩出去」的速度阈值（pt/s）。
    static let flickVelocity: CGFloat = 420
    /// 慢速松手时翻过所需的拖动比例（相对页宽）。
    static let commitThreshold: CGFloat = 0.2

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
        return TimeInterval(0.08 + 0.18 * Double(remaining))
    }

    /// 手指驱动的卷页跟手度：被抓的纸角/纸边钉在指尖上（1:1），折痕以一半速度跟进。
    ///
    /// 位移从起手点算起（相对量），从页面任何位置起手都不会瞬跳；指尖在上半屏或下半屏
    /// 决定折痕往哪边斜（从靠近指尖的纸角先卷）。折痕位置由「纸张自由边的折叠投影 =
    /// 指尖位移后的位置」反解：
    /// - 自由边还没卷过折痕（D ≤ πR）：解 `u - R·sin(u/R) = D`；
    /// - 自由边已翻过折痕（D > πR）：`u = (D + πR) / 2`，折痕走一半。
    static let maxTilt: Float = 0.24
    static func fingerCurl(
        translation: CGPoint,
        point: CGPoint,
        size: CGSize,
        direction: PageTurnDirection,
        curlRadius: CGFloat
    ) -> CurlFingerState {
        guard size.width > 0, size.height > 0 else {
            return CurlFingerState(progress: 0, tilt: 0)
        }
        let normY = min(max((point.y - size.height / 2) / (size.height / 2), -1), 1)
        let tilt = Float(direction == .forward ? -normY : normY) * maxTilt
        let ca = CGFloat(cos(tilt))
        let sa = CGFloat(sin(tilt))
        let extent = abs(size.width * ca) + abs(size.height * sa)
        let localDragX = translation.x * ca - translation.y * sa
        let drag = direction == .forward ? -localDragX : localDragX
        guard drag > 0, extent > 0 else {
            return CurlFingerState(progress: 0, tilt: tilt)
        }
        let radius = max(curlRadius, 1)
        let rolled = CGFloat.pi * radius
        let consumed: CGFloat
        if drag <= rolled {
            consumed = rollConsumed(drag: drag, radius: radius)
        } else {
            consumed = (drag + rolled) / 2
        }
        return CurlFingerState(progress: min(max(consumed / extent, 0), 1), tilt: tilt)
    }

    /// 自由边还在卷轴上（D ≤ πR）时，解 `u - R·sin(u/R) = D`（u 为折痕到自由边的材料长度）。
    private static func rollConsumed(drag: CGFloat, radius: CGFloat) -> CGFloat {
        var low: CGFloat = 0
        var high: CGFloat = .pi * radius
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if mid - radius * sin(mid / radius) < drag {
                low = mid
            } else {
                high = mid
            }
        }
        return (low + high) / 2
    }
}

/// 重新进入阅读时的入场翻页计划：几张纸错开起翻、同时在卷，最后落到当前页。
struct EntranceRifflePlan: Equatable {
    struct Sheet: Equatable {
        let fromPage: Int
        let toPage: Int
        /// 相对入场开始的延迟。
        let delay: TimeInterval
        /// 这一张从 0 卷到 1 的时长。
        let duration: TimeInterval
    }

    /// 顺序即翻动顺序：`sheets[0]` 最先翻（最上层），最后一张落定后露出 `basePage`。
    let sheets: [Sheet]
    /// 所有纸页翻完后露出的目标页。
    let basePage: Int

    var totalDuration: TimeInterval {
        sheets.map { $0.delay + $0.duration }.max() ?? 0
    }

    /// 某一时刻第几张纸的翻动进度（0...1，ease-out 减速）。
    func progress(at time: TimeInterval, sheetAt index: Int) -> CGFloat {
        guard sheets.indices.contains(index) else { return 0 }
        let sheet = sheets[index]
        let local = (time - sheet.delay) / max(sheet.duration, 0.001)
        let t = min(max(local, 0), 1)
        return CGFloat(1 - pow(1 - t, 3))
    }

    /// 最多同时扇动几张纸。
    static let maxSheets = 3
    /// 每张纸卷完的时长。
    static let sheetDuration: TimeInterval = 0.32
    /// 相邻两张错开的延迟：别太密，才看得出扇形。
    static let stagger: TimeInterval = 0.09

    /// 从当前页往前取最多 3 页扇形连翻；当前就在首页时不需要过渡。
    static func plan(target: Int) -> EntranceRifflePlan? {
        guard target > 0 else { return nil }
        let count = min(maxSheets, target)
        let start = target - count
        let sheets = (0..<count).map { index in
            Sheet(
                fromPage: start + index,
                toPage: start + index + 1,
                delay: Double(index) * stagger,
                duration: sheetDuration
            )
        }
        return EntranceRifflePlan(sheets: sheets, basePage: target)
    }
}
