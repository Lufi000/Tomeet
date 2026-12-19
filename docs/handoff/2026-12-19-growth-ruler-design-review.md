# 成长激励 × 阅读尺子 — 设计评审

- 日期：2026-12-19
- 分支：`feature/growth-ruler-2026-12-19`（独立 worktree，未合并、未推送）
- 评审对象（全部为新增文件）：
  - `Tomeet/Tomeet/Features/Growth/Domain/ReadingMetrics.swift`
  - `Tomeet/Tomeet/Features/Growth/Domain/GrowthEngine.swift`
  - `Tomeet/Tomeet/Features/Growth/GrowthHomeView.swift`
  - `Tomeet/Tomeet/Features/Ruler/RulerLayout.swift`
  - `Tomeet/Tomeet/Features/Ruler/RulerView.swift`
  - `Tomeet/TomeetTests/GrowthRulerTests.swift`
- 方法：以 `apple-design` skill 的 Review 模式审查。实际打开的 HIG 页：`accessibility.md`、`layout.md`、`typography.md`、`color.md`、`designing-for-ios.md`、`design-principles.md`、`motion.md`、`playing-haptics.md`、`feedback.md`、`sf-symbols.md`、`charts.md`、`charting-data.md`、`rating-indicators.md`。
- 限制：这是**代码级评审**，没有截图和真机走查；对比度由 `Theme` 的十六进制值计算，不靠目测；Dynamic Type、横竖屏、VoiceOver 均未在设备上逐档实测，相关结论按代码推断。凡属主观判断、没有对应 HIG 条目的，文中标注「判断」。

---

## 结论

**总体评级：Critical issues。** 页面结构成立：一个数字、一个目标、一面动物墙、一把尺子，信息层级清楚，且动物与尺子都由真实阅读数据驱动，不是装饰。签名元素是**书脊尺子**——它把「累计高度」从一个数字变成可触摸、可横向浏览的实体隐喻，这是这页最值得保留的东西。

但有两处必须在上线前修掉的无障碍问题：小号文字用了 3.95:1 的 `inkSecondary`；放大文字到辅助功能字号时，尺子直接不再渲染书名。其余问题集中在尺子的初始滚动位置、书脊边界对比度、动物墙在最大字号下的截断，以及一次解锁多只动物时只庆祝一只。

### Delight 还是 decoration？

判定：**当前是 Delight，但离 decoration 只差两步。** 依据 `design-principles.md › Delight`——"Don't mistake delight for decoration."（7 词）

- 算 Delight 的部分：每只动物绑定一个可核对的事实（读完 1 本、累计 10cm、写 1 篇读后感、给 5 本书评分）；解锁会改变真实文案（“未解锁 + 条件” → “已解锁”）；尺子的每一厘米对应页数与厚度，不是装饰性排线。庆祝只在**离散的解锁事件**发生一次，不是每次进页面都播。
- 会滑向 decoration 的三个口子：① 为「打开次数」「连续点击」这类虚荣指标继续加动物；② 给动物加稀有度、抽卡、彩带、徽章堆叠；③ 保留「最近解锁」这种与动物墙、目标卡重复的展示层。守住前两条，删掉第三条（见 M3），它就还是 Delight。

---

## Critical

- **[Critical] GrowthHomeView › 头部 — “累计阅读高度”和“厘米”使用 `.tText(.secondary)`，实际色为 `Theme.inkSecondary`（black@0.5），白底 3.95:1，低于 15pt 文字所需的 4.5:1 — HIG：`accessibility.md › Vision`（≤17pt 4.5:1）与 `color.md › Inclusive color`（对比度不足会让文字与背景混在一起）— 改法：两处改为 `.tText(.secondary, color: Theme.ink)`，`Theme.ink`（#7A6E72）白底 4.88:1；字号、字重、字距不变。落点 `GrowthHomeView.swift:65`、`:71`。**

- **[Critical] RulerView › 书脊 — `dynamicTypeSize.isAccessibilitySize` 时整个书名分支被跳过（`RulerView.swift:159`），放大文字的弱视用户只看到一排无字的沙色块，无法辨认哪根书脊是哪本书 — HIG：`typography.md › Supporting Dynamic Type`（"Make sure your app's layout adapts to all font sizes."，10 词）与 `accessibility.md › Vision`（支持把文字放大至少 200%）— 改法：AX 字号时在尺子**下方**追加纵向书单，每行一个 `Button`，`Text(book.title).tText(.body)` + `Text("书脊厚 \(…) 厘米").tText(.meta, color: Theme.ink)`，`.frame(minHeight: 44)`，点击仍走现有 `selected = book`；尺子本身保留无字色块作为空间概览。不要用“把信息删掉”来换布局稳定。**

---

## Improvements

- **[High] RulerView › 书脊边界 — `Theme.sand`(#DAC9B9) 对 `Theme.canvas`(#FFFFFF) 只有 1.61:1，现有 `Theme.inkFaint` 描边叠在沙色上约 #AEA194，对沙色 1.57:1；相邻书脊实际上靠一条低于 3:1 的分界线区分 — HIG：`accessibility.md › Vision`（非文字界面元素 3:1）与 `color.md › Inclusive color`（不要只靠相近色区分）— 改法：描边从 `Theme.inkFaint` 改为 `Theme.ink`、`lineWidth: 1`；`Theme.ink` 对沙色 3.03:1、对白 4.88:1。填充保持 `Theme.sand`，不额外加深，避免画面变脏。**

- **[High] RulerView › 初始滚动位置 — `.defaultScrollAnchor(.trailing)`（`RulerView.swift:76`）在内容宽度小于视口时把内容整体贴右：空书架时 `contentWidth = Spacing.hero × 2 = 160pt`，只有 1–2 本书时也不足一屏，用户首先看到的是右侧留白，0 刻度与空态文案被推到右边 — HIG：`designing-for-ios.md › Best practices`（适配方向与尺寸变化）与 `design-principles.md › Familiarity`（沿用人们熟悉的尺子方向）— 改法：默认改 `.defaultScrollAnchor(.leading)`，让 0 在左、书按时间从左往右长；若坚持“最新优先”，则给 `contentWidth` 设最小值为容器宽度（`containerRelativeFrame` 或 GeometryReader），再保留 trailing。推荐前者，改一行，且更符合尺子隐喻。**

- **[High] GrowthHomeView › 动物墙 — 网格最小列宽写死 `Spacing.hero`(80pt)，不随 Dynamic Type 放大；同时条件文案 `.lineLimit(2)`（`GrowthHomeView.swift:129`、`:153`），在 AX3–AX5 下“累计阅读 100 厘米”会被截断，解锁条件反而看不见 — HIG：`layout.md › Adaptability`（按可用空间适配）与 `typography.md › Supporting Dynamic Type`（所有字号下保持可读与层级）— 改法：`@ScaledMetric(relativeTo: .body) private var cellMinWidth: CGFloat = Spacing.hero` 用于 `GridItem(.adaptive(minimum: cellMinWidth))`；删除 `.lineLimit(2)` 或改 `.fixedSize(horizontal: false, vertical: true)`，AX 字号下自然降为单列。**

- **[Medium] GrowthHomeView › 解锁庆祝 — `onChange` 里只取 `added.first` 播 bounce，却把全部 `added` 并进 `celebrated`（`GrowthHomeView.swift:50–56`）；一次新增两只动物（例如第一本很厚的书同时触发“读完 1 本”和“累计 10cm”）时，第二只永远不会庆祝 — HIG：`motion.md › Best practices`（反馈要精确对应发生的事）— 改法：`@State private var celebrating: Set<String> = []`，`celebrating.formUnion(added)`，每格用 `.symbolEffect(.bounce, value: celebrating.contains(animal.id))`；`success` 触感仍只发一次，不连发。**

- **[Medium] GrowthHomeView › 头部 — 厘米数用 `.pageTitle`（largeTitle bold），与“厘米”放在同一 `HStack`；AX5 下 34pt 会放大到约 70pt，`12345.6 厘米` 在 327pt 内容宽里放不下且不会换行，存在横向裁切风险（数值为按 Dynamic Type 规格的估算，未真机实测）— HIG：`layout.md › Adaptability` — 改法：用 `ViewThatFits(in: .horizontal)`，首选现有 `HStack`，退化时改为 `VStack(alignment: .leading)`：第一行数字，第二行“厘米”；或把数字与单位合成一个 `Text` 允许自然换行。不要用 `minimumScaleFactor` 缩小，那与 Dynamic Type 的意图相反。**

- **[Medium] GrowthHomeView › 最近解锁 — “最近解锁”列表与动物墙、下一个目标卡重复表达同一批事实，只多了日期；它是整页最该删的一块 — HIG：`design-principles.md › Simplicity`（每个元素都要挣得位置）与 `Delight`（delight 不是装饰）— 改法：删除 `recentSection`；把日期并入动物格第二行：已解锁显示“已解锁 · 12月19日”，未解锁显示条件。页面从四块降到三块，信息不丢。`GrowthSnapshot.recent` 可保留给别的入口，或一并删除。**

- **[Low] RulerView › 长书架 — `HStack` 一次性构建所有书脊；测试里已有 2000 本的边界用例，视图层会创建 2000 个 `Button`（判断，无对应 HIG 页）— 改法：`LazyHStack(alignment: .bottom, spacing: 0)`；刻度和目标线仍按 `RulerLayout` 的绝对坐标定位，不依赖子视图。真实用户很难到 2000 本，但 300–500 本时懒加载仍有收益。**

- **[Low] RulerBookDetail › 未读完分支 — `RulerView` 已过滤 `isFinished`，详情里的“已读 N%”分支永远不可达；sheet 只有下滑关闭，没有显式关闭按钮（判断）— 改法：要么删掉未读完分支，要么允许尺子展示在读的书；若保留 medium detent，补一个 `TButton("关闭", style: .secondary)` 或 toolbar 关闭，降低首次使用者的退出成本。**

---

## 对比度底稿

由 `Theme` 的十六进制值计算（WCAG 相对亮度），不是目测：

| 前景 | 背景 | 比值 | 用途 | 判定 |
| --- | --- | --- | --- | --- |
| `Theme.ink` #7A6E72 | canvas #FFFFFF | **4.88:1** | 正文、meta、刻度、目标文案 | 通过 4.5:1 |
| `Theme.ink` | card #FFF9F3 | **≈4.67:1** | 目标卡内文字 | 通过 4.5:1 |
| `Theme.inkSecondary` black@0.5 | #FFFFFF | **3.95:1** | 15pt 副标题（当前两处） | **不通过 4.5:1** |
| `Theme.inkTertiary` black@0.3 | #FFFFFF | **2.10:1** | `hint` 角色 | 仅装饰/禁用 |
| `Theme.accent` #6F8145 | #FFFFFF | **≈4.28:1** | 目标线、进度填充（非文字） | 通过 3:1 |
| `Theme.solidInk` #000000 | sand #DAC9B9 | **≈13.0:1** | 书脊竖排书名 | 通过 |
| `Theme.ink` | sand #DAC9B9 | **3.03:1** | 建议的新描边 | 通过非文字 3:1 |
| `Theme.sand` | canvas #FFFFFF | **1.61:1** | 书脊填充与画布 | **不通过 3:1** |
| `Theme.inkFaint` 叠在 sand 上 #AEA194 | sand #DAC9B9 | **1.57:1** | 现有描边 | **不通过 3:1** |

结论：书脊内部的竖排书名（solidInk on sand）没有问题；问题在**书脊与画布、书脊与书脊之间**的边界。把描边换成 `Theme.ink` 即可，不需要改填充。

---

## 逐项验收

| 要求 | 结果 | 证据 / 缺口 |
| --- | --- | --- |
| 44×44pt 点击区 | 通过 | 最薄 1.1cm × 40pt/cm = 44pt；`rulerMinimumHitWidth` 测试锁定 |
| Dynamic Type | **部分通过** | 书脊高度用 `@ScaledMetric`；但 AX 字号下书名被隐藏（Critical），动物墙列宽写死 80pt（High） |
| 对比度 | **部分通过** | 绝大多数文字用 `Theme.ink`；头部两处 3.95:1（Critical），书脊边界 1.57–1.61:1（High） |
| VoiceOver label | 通过（未实机） | 每个书脊“书名 + 状态 + 厚度”；刻度 `.accessibilityHidden(true)`；目标线有独立 label；动物格合并 label；头部数字合并 label |
| 横竖屏 / 常规宽度 | 部分通过（未实机） | regular 宽度书脊 ×1.25；`layout.md › Size classes` 要求按 size class 而非设备/方向判断，代码符合；未截图验证 |
| 空数据 | 通过（有布局瑕疵） | 成长页有引导文案；尺子有“读完一本书…”文案，但 trailing anchor 把它推到右侧（High） |
| 超大值 | 通过（Domain） | 页数 clamp 4.5cm；2000 本累计 9000cm 测试通过；视图层 HStack 有性能风险（Low） |
| 成就条件含评分/读后感 | 通过 | `.reflections(1/3)`、`.ratings(5)`，测试覆盖 |
| 动物形象版权 | 通过 | 8 个全部 SF Symbols（ant/ladybug/bird/tortoise/hare/fish/lizard/cat），无第三方插画 |
| 解锁幂等 | 通过（Domain） | `GrowthEngine.snapshot` 纯函数，重复求值相等；视图层“多只同时解锁”有庆祝遗漏（Medium） |

---

## 给主会话的集成点

### 0. 先解决两个类型名冲突（否则合并后无法编译）

主 checkout 已有：

- `Tomeet/Tomeet/Domain/ReadingMetrics.swift` 里的 `enum ReadingMetrics`（按**秒数**算高度）
- `Tomeet/Tomeet/Domain/Growth.swift` 里的 `enum Animal`（按**分钟数**解锁）

本分支新增的 `ReadingMetrics` 与 `Animal` 会与它们重名。合并前二选一：

- **推荐**：以本分支的「读完书的厚度」为唯一高度来源；把主 checkout 的 `ReadingMetrics.height(forSeconds:among:)` 改名为 `TimeGrowthMetrics.height(...)`，并把 `GrowthProfile` 的调用点改过去；删除或改名主 checkout 的 `Animal`（它的 `sprout/snail/...` 与本目录的 `ant/ladybug/...` 不能共存）。
- 或者：本分支机械改名 `ReadingMetrics → ShelfMetrics`、`Animal → GrowthAnimal`（5 个文件，测试同步改）。两套高度语义并存会直接违反“成长页与尺子同源”，不建议。

### 1. Book / Reflection → GrowthBookInput 适配层

`Book` 目前没有 `pageCount`，也没有 `finishedDate`；读后感在独立的 `Reflection` 表里。建议新增 `Tomeet/Tomeet/Data/GrowthAdapter.swift`：

```swift
import Foundation

enum GrowthAdapter {
    static func inputs(books: [Book], reflections: [Reflection]) -> [GrowthBookInput] {
        let latest = Dictionary(grouping: reflections, by: \.bookID)
            .mapValues { $0.max { $0.date < $1.date } }

        return books.map { book in
            let reflection = latest[book.id]
            return GrowthBookInput(
                id: book.id,
                title: book.title,
                pageCount: nil, // 见第 3 节；有页数后填真实值
                progress: book.readingProgress,
                finishedDate: book.readingProgress >= 1 ? book.lastOpenedDate : nil,
                rating: reflection?.rating,
                hasReflection: reflection != nil,
                engagementDate: reflection?.date,
                addedDate: book.addedDate
            )
        }
    }

    /// 尺子只摆读完的书，按完成时间从旧到新（左 → 右）。
    static func rulerBooks(from inputs: [GrowthBookInput]) -> [RulerBook] {
        inputs
            .filter(\.isFinished)
            .sorted { ($0.finishedDate ?? $0.addedDate) < ($1.finishedDate ?? $1.addedDate) }
            .map {
                RulerBook(
                    id: $0.id,
                    title: $0.title,
                    thicknessCM: ReadingMetrics.thicknessCM(for: $0),
                    progress: $0.progress,
                    isFinished: true
                )
            }
    }

    /// 只有下一个目标本身是“厘米”时才画目标线；读后感/评分目标不画。
    static func nextHeightGoalCM(for inputs: [GrowthBookInput]) -> Double? {
        guard let rule = GrowthEngine.snapshot(for: inputs).nextGoal?.animal.rule,
              case .height(let cm) = rule else { return nil }
        return cm
    }
}
```

### 2. 入口接线（RootView / 首页）

`RootView` 的结构由主会话掌握，这里只给调用形状，避免直接改你的文件：

```swift
@Query(sort: \Book.addedDate) private var books: [Book]
@Query(sort: \Reflection.date) private var reflections: [Reflection]

private var growthInputs: [GrowthBookInput] {
    GrowthAdapter.inputs(books: books, reflections: reflections)
}

// 成长页
GrowthHomeView(books: growthInputs) {
    // 进入尺子：push 或 sheet
    showRuler = true
}

// 尺子
RulerView(
    books: GrowthAdapter.rulerBooks(from: growthInputs),
    nextGoalCM: GrowthAdapter.nextHeightGoalCM(for: growthInputs),
    onOpenBook: { rulerBook in
        // 用 rulerBook.id 找到 Book，再走现有的 reader 路由
    }
)
```

### 3. 页数从哪来（决定尺子是否“真实厚度”）

现在 `pageCount: nil` 会统一落到 `defaultThicknessCM = 1.8cm`，尺子能跑，但每本一样厚，物理隐喻会打折。两个选项：

- **推荐**：给 `Book` 加 `var pageCount: Int?`，在导入/首次解析 EPUB 时写入 `BookDocument.plainText.count / 1_800`（约 1800 字符/页），或分页完成后写 `ReaderPageMap.totalPages`。这是主会话的模型改动。
- 暂不改模型：保持 1.8cm 默认值，但在交付说明里明确“厚度暂为占位”，不要对外宣称“按真实厚度”。

### 4. schema / 持久化

本实现**不需要新增 SwiftData 模型**：`GrowthEngine.snapshot` 是纯函数，`celebrated` 只是 `@State`。若希望“解锁动画跨启动只播一次”，再接主 checkout 已有的 `AchievementUnlock`（`seenAt`）即可；本分支不依赖它，也不应再建第二张解锁表。

---

## 构建与测试记录

- 原始 `./scripts/wt-build.sh` 失败，原因不是代码：本机 Swift 宏插件经 `sandbox-exec` 启动时报 `sandbox_apply: Operation not permitted`，`SwiftDataMacros` 返回 malformed response，级联出大量视图错误。最小 SwiftData `@Model` 文件也能复现。
- 绕过方式：手动 `xcodebuild build-for-testing` 加 `OTHER_SWIFT_FLAGS='-disable-sandbox'`，结果 `** TEST BUILD SUCCEEDED **`、`macro-errors=0`，5 个新增源文件与测试 target 均参与编译。
- 模拟器测试：主会话当时占用 iPhone 17 Pro 模拟器（`xcodebuild test -id=9AFB03EE-…`），按约定**未抢占**，因此没有跑 `wt-test.sh` / `run-one-test.sh`。
- 纯 Domain 验证：在 `/tmp/growth-domain-check` 临时 SwiftPM 包中复制 `Metrics`、`ReadingMetrics`、`GrowthEngine`、`RulerLayout` 与测试文件，`swift test --disable-sandbox` 结果 **12 tests / 1 suite 全部通过（0.008s）**。覆盖厚度 clamp、只计读完、100% 进度、10cm 跨线日期、读后感/评分成就、幂等、下一目标、空书架、2000 本超大值、尺子宽高同源、44pt 最小宽度、VoiceOver 文案。
- 未覆盖：SwiftUI 视图渲染、真实 Dynamic Type 档位、横竖屏、VoiceOver 实机顺序。这些需要模拟器空闲后补跑。