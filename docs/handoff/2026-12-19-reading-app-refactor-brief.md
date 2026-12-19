# Tomeet 阅读类 App 重构任务说明书（交给 Claude Code 执行）

生成时间：2026-12-19
目标工程：`/Users/yifeilu/Developer/Tomeet`（iOS 原生 SwiftUI + SwiftData，iPhone first）
执行者：Claude Code
硬性前置：必须先完整阅读并遵守本仓库根目录的 `CLAUDE.md`（Think Before Coding / Simplicity First / Surgical Changes / Goal-Driven Execution、工具调用预算、构建与测试脚本、架构不变量、设计系统门禁、AI 后端现状、多 session 共享模拟器约定）。

本文件同时是「重构后的功能规格 + 模块边界契约 + apple-design 设计审视要求」。请把它当作验收依据。

---

## 0. 用户诉求（原始需求，逐条不可遗漏）

围绕以下核心功能重新梳理并实现这个阅读类 App：

1. 支持用户上传电子书并在应用内阅读，同时提供公版电子书资源供直接阅读。
2. 支持 AI 问书：用户可绑定自己的大模型提供商和 API key，基于书籍内容进行问答。
3. 支持根据个人喜好快速发现、筛选和推荐书籍。
4. 记录并统计用户读过的书，包括阅读进度、评分和读后感。
5. 设计类似韩国阅读类 App 的成长激励系统：将已读书籍的高度、评分和读后感与成就结合，随着阅读高度提升解锁不同动物。
6. 提供「尺子」可视化功能：把用户读过的书按横向摆放形成高度尺，直观展示累计阅读量。
7. 用 apple-design 的 skill 审视设计规范；本任务整体交给 Claude Code 完成。

交付总要求：**模块边界清晰、功能描述完整、兼顾现有功能迁移与新功能扩展**。

---

## 1. 现有工程盘点（迁移基线，勿重复造轮子）

已确认存在的能力，必须复用/迁移，禁止推倒重来：

### 数据层（SwiftData）
- `Models/Book.swift`：`id, title, author, coverImageName, format, addedDate, lastOpenedDate, readingProgress, isNew, isDownloaded, collection, sourceFileName, currentLocation, themes, catalogID, summary, audioFileName, listenPosition, audioAlignmentFileName`。
- 其他模型：`ReaderSettings`、`DailyReading`、`Annotation`、`ChatMessage`、`BookNarration`。
- `Data/ModelContainerFactory.swift`（唯一 schema 注册点）、`Data/SeedData.swift`、`Data/InitialLibraryLoader.swift`（`InitialLibrary.json` 目录）。
- `books/public_domain_books/` 下有公版 EPUB（`george-macdonald_if-i-had-a-father.epub` 等）随构建由 `Tomeet/Scripts/copy-books.sh` 拷进 bundle；`books/Copyrighte_books/原则.epub` 为受版权书样例（勿当作公版分发）。

### 阅读管线（核心资产，抽象与不变量必须保留）
- `Services/EPUBParser.swift` → `Models/Reader/BookDocument.swift` → `Services/ChapterPager.swift` → `Models/Reader/ReaderPageMap.swift` → `Models/Reader/ReaderSession.swift` → `Views/Reader/ReaderHostView.swift`。
- `Models/Reader/ReaderLocation.swift`：`"章节:字符偏移"` 编码。
- 不变量（CLAUDE.md 明确）：分页与渲染必须用同一套 metrics；`TextPage.text` 与 `Chapter.plainText` 必须逐字符一致。任何改动不得破坏 `ChapterPagerTests`、`PageSnapshotTests`、`ReaderIntegrationTests`、`FootnoteNavigationTests` 等。

### 导入 / 书籍源
- `Services/BookImporter.swift`、`Services/BookSourceResolver.swift`、`Services/BookDeletionService.swift`、`Services/ZIPExtractor.swift`、`Services/EPUBCoverExtractor.swift`、`Models/BookFormat.swift`、`Views/Shared/ImportBookModifier.swift`。已支持「导入书」与「bundle 公版书」两类来源。

### AI 问书（现状：BFF 代理，需扩展为用户自带 provider/key）
- `Services/ChatService.swift`：抽象协议 `ChatService.replyStream(to:contextBook:) -> AsyncThrowingStream<String, Error>`；`MockChatService` 占位实现。
- `Services/DeepSeekChatService.swift` + `bff/`：经自建 BFF（Go）代理 DeepSeek，`X-App-Token` 校验，`Secrets.swift`（gitignored）只放 app token，DeepSeek key 只在服务器。
- `Views/AI/`：`AIAssistantView`、`BookChatView`、`AIChatViewModel`、`SuggestedPrompts`。

### 设计系统（门禁）
- `Theme/`：`Theme.swift`、`Metrics.swift`（8pt 网格）、`TextRole.swift`、`IconRole.swift`、`AppFont.swift`。
- `Views/Shared/Components/`：`TButton/TCard/TBadge/TEmptyState/TPageHeader/ComponentGallery`。
- `TomeetTests/DesignSystemGuardTests.swift`：扫描 `Views/` 禁止硬编码字号/间距/圆角，豁免清单只能缩不能扩。
- 现状：`RootView.swift` 无底部 TabBar（Paper 式单屏），锁定浅色 `.preferredColorScheme(.light)`。

### 已有测试（Swift Testing，`import Testing`，非 XCTest）
约 45 个测试文件，覆盖解析、阅读、AI、设计系统、导入、统计等。**新增模块必须补测试，且既有测试全绿。**

### 文档与参考
- `docs/superpowers/specs/`、`docs/superpowers/plans/`、`docs/decisions/`：产品方向与设计决策，重构前快速扫一遍，避免与既有决策冲突。
- `refer/ios_apps/books/*.PNG`、`refer/style.md`：韩国阅读类 App 的视觉参考（成长系统/尺子/读书记录 Pokémon 式动物解锁的参考图在这里）。**实现成长系统与尺子前务必查看这些截图**。

---

## 2. 目标架构：模块边界（必须遵守）

以「功能竖向切片 + 清晰依赖方向」组织，避免上帝对象。建议目录（可微调，但边界语义必须保留）：

```
Tomeet/Tomeet/
  App/                      # TomeetApp、RootView、导航容器、AppEnvironment 依赖注入
  Domain/                   # 纯业务模型与协议，无 SwiftUI 依赖
    Book.swift (迁移)  ReadingRecord.swift  Rating.swift  Reflection.swift
    ReadingShelf.swift  GrowthProfile.swift  Achievement.swift  Animal.swift
    UserLLMProvider.swift  DiscoveryPreference.swift
    Protocols/ (ChatService, BookSource, ReadingMetricsProvider ...)
  Data/                     # SwiftData 持久化、seed、迁移（保留现有 Data/ 并扩展）
    ModelContainerFactory.swift (schema 版本化 + MigrationPlan)
    Repositories/ (BookRepository, ReadingRecordRepository, GrowthRepository ...)
    Seeds/ (InitialLibraryLoader, SeedData)
  Features/                 # 每个功能一个模块：View + ViewModel + 本模块 Service
    Library/                # 功能1：上传书 / 公版书列表 / 书籍详情
    Reader/                 # 功能1：分层阅读器（保持现有管线不动，仅加壳/入口）
    AIAsk/                  # 功能2：AI 问书 + provider/key 设置
    Discovery/              # 功能3：发现 / 筛选 / 推荐
    Journal/                # 功能4：读书记录 / 统计 / 评分 / 读后感
    Growth/                 # 功能5：成长高度 / 成就 / 动物解锁
    Ruler/                  # 功能6：尺子可视化（横排书脊 / 累计高度）
    Settings/               # 全局设置（provider/key、主题、数据）
  DesignSystem/             # 由现有 Theme/ + Components/ 迁入，门禁保持
  Services/                 # 跨模块基础设施：网络、Keychain、音频、导入
  Shared/                   # 跨模块纯工具
```

依赖方向：`App → Features → Domain ← Data`，`Features` 之间不互相 import（通过 Domain 协议或 App 层协调）；`DesignSystem` 被所有人依赖但不依赖任何 Feature。

**迁移原则**：现有 `Views/Home`、`Views/Library`、`Views/Reader`、`Views/AI`、`Views/Listen` 等按上表迁入对应 Feature；一次迁一个模块，每步跑 `./scripts/wt-build.sh` 保证编译；不改动阅读管线内部实现，只移动入口与包装。若迁移成本过高，可保留原路径但用 `// MARK: - Module: X` 标注边界并在 architecture 文档中说明——但优先真迁移。

---

## 3. 六大功能完整规格（验收标准）

### 功能 1：上传电子书 + 应用内阅读 + 公版书直达
- 上传：支持系统文件选择器 / 分享扩展导入 `.epub`（现有 `BookImporter` 已做）；导入后默认进入阅读器。
- 阅读：复用现有 page-curl 阅读器；保留字号/主题/目录/书签/高亮；位置持久化沿用 `ReaderLocation`。
- 公版书：`books/public_domain_books/` 已随 bundle 分发，Library 中应可筛选「公版 / 我的上传」，点击直达阅读，不需要网络。
- 验收：从冷启动 → 导入一本 EPUB → 读到第 2 章 → 杀进程重启 → 恢复到原位置；公版书列表可见且可读；相关既有测试全绿。

### 功能 2：AI 问书（用户绑定 provider + API key，基于书内容问答）
- 设置页：`UserLLMProvider` 模型，字段含 `名称`、`baseURL`、`API key`、`模型名`、`协议类型`（OpenAI 兼容 / 其他）。API key 必须存 Keychain（不可明文写 SwiftData/UserDefaults/日志）。
- 复用 `ChatService` 协议，新增一个实现（如 `UserProvidedLLMChatService`）：按选中 provider 构造请求，流式返回；`contextBook` 非空时把书内容作为上下文（可从 `BookDocument.plainText` 做分块，做轻量检索：取与问题最相关的若干 chunk，控制 token）。
- 保留现有 BFF/DeepSeek 路径作为默认或可选，用户切换到「自带 provider」后使用用户 key；两条路径都遵循 `ChatService` 协议，UI 不感知差异。
- 错误处理：key 无效 / 网络失败 / 超长上下文要有明确错误文案（遵循 HIG `writing.md`、`feedback.md`），不可静默失败。
- 验收：Mock 单测覆盖「带书上下文的 prompt 拼装」「流式拼回完整回复」「无 key 时给出明确提示」；既有 `AIChatViewModelTests`、`DeepSeekChatServiceTests` 全绿。

### 功能 3：发现 / 筛选 / 推荐（根据个人喜好）
- `DiscoveryPreference` 模型：偏好主题（复用 `Book.themes`）、作者、语言、最短长度/评分门槛。
- 发现页：按主题/评分/热度/最近阅读筛选本地书库 + 公版目录；支持搜索（标题/作者）。
- 推荐：纯本地、可解释的评分算法（偏好主题命中 + 高分 + 未读优先），输出「为你推荐」列表，并给出推荐理由文本（如「因为你喜欢主题 X」）。不引入网络推荐服务。
- 验收：`DiscoveryTests` 覆盖筛选条件组合、推荐排序、理由生成；结果稳定可复现（固定输入 → 固定输出）。

### 功能 4：阅读记录与统计（进度 / 评分 / 读后感）
- `ReadingRecord` 模型：关联 `Book`、`startedDate`、`lastReadDate`、`progress`（复用 Book.readingProgress 或独立）、`finishedDate`、`totalReadSeconds`（来自 `DailyReading`）。
- `Rating`：1–5 星，可为空；`Reflection`（读后感）：自由文本 + 创建时间 + 可多条。
- 统计页：已读/在读/想读计数、本周/本月阅读时长、连续打卡天数（基于 `DailyReading`）、完成率、评分分布。
- 与现有 `DailyReading`、`Annotation`、`Book.readingProgress` 打通，不重复计时。
- 验收：`JournalTests` 覆盖记录创建/更新、统计聚合（含边界：无数据、跨天、跨月）；既有 `DailyReadingTests`、`ReadingTimeTrackerTests` 全绿。

### 功能 5：成长激励系统（韩国阅读 App 式，高度 + 评分 + 读后感 → 成就 → 解锁动物）
- 视觉与交互参考 `refer/ios_apps/books/*.PNG`（先看清截图再动手）。
- `GrowthProfile`：由「累计阅读高度」驱动。高度计算：每本已读书贡献厚度（如按页数或固定 cm/本），可在设置里查看规则；评分与读后感作为加成/成就条件（如「为 3 本书写读后感」解锁某动物）。
- `Achievement` + `Animal`：成就定义表（本地资源），达标解锁动物；动物有名字、形象（SF Symbols 或内置素材，避免侵权）、解锁条件文案、解锁日期。
- 展示：成长主页显示当前高度、下一目标、已解锁动物墙、最近成就；解锁时有反馈（动效 + haptic，遵循 HIG `motion.md`、`playing-haptics.md`）。
- 边界：成长只读取 `ReadingRecord/Rating/Reflection`，不写它们；解锁状态持久化在 `GrowthRepository`。
- 验收：`GrowthTests` 覆盖高度累计、阈值跨越、成就判定、动物解锁幂等；解锁动画用现有 `#if DEBUG --ui-snapshot-*` 钩子或新增钩子，配合录屏验证（遵循 CLAUDE.md 的模拟器约定）。

### 功能 6：「尺子」可视化（横排书 → 高度尺）
- 独立 Feature/Ruler：把已读书按横向摆放（书脊宽度按厚度），形成一条可横向滚动的「高度尺」；顶部/侧边有刻度（cm 或「本数」），标出总高度与目标线。
- 与功能 5 共用同一个「厚度/高度」计算来源（放在 Domain 的纯函数，如 `ReadingMetrics.height(for:)`），禁止两处各算一套。
- 交互：点某本书弹出详情/跳转到 Journal；支持放大缩小或滚动到最新；适配 Dynamic Type 与横竖屏（`horizontalSizeClass`）。
- 验收：`RulerTests` 覆盖高度计算与排序一致；尺子页面有 accessibilityLabel（遵循 HIG `accessibility.md`）；不同字号下不裁切。

---

## 4. apple-design skill 设计审视（功能 7，必须执行并留痕）

Claude Code 必须加载并使用已安装的 `apple-design` skill（`~/.claude/skills/apple-design/SKILL.md`；以 skill 方式调用，不要只凭记忆），按其中 Review process 执行：

1. 确立 context：平台 iOS / 框架 SwiftUI / 类别 阅读+成长 / artifact = 现有源码 + `refer/` 截图 + 本次新增页面；说明能从代码验证什么、不能验证什么（如对比度需 hex，截图只能定性）。
2. Always load：`accessibility.md`、`layout.md`、`typography.md`、`color.md`、`designing-for-ios.md`。
3. 按页面 load：新增/改动涉及的 `tab-bars.md`（若引入 TabBar）、`sheets.md`、`modality.md`、`lists-and-tables.md`、`searching.md`/`search-fields.md`、`rating-indicators.md`、`charting-data.md`/`charts.md`、`settings.md`、`generative-ai.md`、`motion.md`、`playing-haptics.md`、`feedback.md`、`loading.md`、`icons.md`/`sf-symbols.md`、`privacy.md`（API key 存储）、`button` 相关。
4. 用 Apple 八原则（Purpose / Agency / Responsibility / Familiarity / Flexibility / Simplicity / Craft / Delight）做第一层过滤。
5. 输出文件：`docs/handoff/2026-12-19-design-review.md`。格式：每个发现写 `[严重度] 页面/组件 — 问题 — HIG 依据（文件 › 标题）— 具体改法（含 token/数值）`。至少覆盖：
   - 现有「无 TabBar 单屏 + 全 App 锁浅色」与新增 5 个功能入口的冲突：给出符合 `designing-for-ios.md`/`tab-bars.md`/`dark-mode.md` 的导航与外观方案（是加 TabBar、还是保留单屏用 sheet 分层，需给出取舍与推荐）。
   - 成长系统/动物解锁/尺子是否"Delight 变 decoration"的判定（`design-principles.md`）。
   - 评分控件是否用系统 `rating-indicators.md` 规范、44×44pt 点击区、Dynamic Type、对比度数值。
   - AI 问书的 key 输入/错误态是否符合 `privacy.md`、`text-fields.md`、`feedback.md`。
6. 审完把结论落实进实现：能改的改，不能改的（如锁浅色的历史决策）在评审文档里写明「为何不改 + 依据」，并列出需用户拍板的开放问题。

---

## 5. 数据迁移与兼容

- `ModelContainerFactory.swift` 是唯一 schema 注册点：用 SwiftData 版本化 schema + `MigrationPlan`，新增模型走轻量迁移；**必须写迁移测试**（用真实旧 schema 数据 → 迁移 → 断言新字段默认值与旧数据不丢）。
- 现有书籍的 `readingProgress / currentLocation / themes / catalogID / summary` 必须保留；新增字段给默认值，禁止要求用户重新导入书。
- 项目处于 `main` 分支、工作区干净。使用 feature 分支；按 CLAUDE.md 的提交节奏：「commit and push」= 本地 feature 分支 → 合并进 main → push → 删本地 feature 分支。本次先不要 push，等用户确认；在 final report 里给出建议的 commit 信息。
- 本机有多个 Claude session 共用模拟器：编译只用 `./scripts/wt-build.sh`；测试用 `./scripts/wt-test.sh` 或 `./scripts/run-one-test.sh '...'`；不要自己拼 `xcodebuild`、不要并发 boot 模拟器。

---

## 6. 执行顺序（Goal-Driven，逐步可验证）

1. **理解**：读 `CLAUDE.md`、`README.md`、`docs/decisions/`、`docs/superpowers/specs/`、看 `refer/ios_apps/books/*.PNG`。列出你对模块边界的假设和 3 个最大风险，写在 architecture 文档开头。
2. **设计审视先行**：加载 apple-design skill，产出 `2026-12-19-design-review.md`；据此定导航与外观方案（这是"抗变化"部分，先定再写逐页代码，符合 CLAUDE.md 第 24 行）。
3. **架构文档**：产出 `docs/handoff/2026-12-19-architecture.md`：模块边界图（文字/表格即可）、依赖关系、每个 feature 的 View/ViewModel/Service 清单、Domain 模型与协议签名、数据迁移方案、六功能到模块的映射表。
4. **Domain + Data 层**：新增/迁移模型与协议、版本化 schema + MigrationPlan、Repository；补单测；跑 `./scripts/wt-build.sh`。
5. **逐 Feature 实现**：按 功能1→4→5→6→2→3 顺序（先打通数据闭环，再接 AI 与推荐）。每个 feature 完成即跑相关测试 + build。
6. **设计门禁**：`DesignSystemGuardTests` 豁免清单只能缩短；所有新页面用 `.tText/.tIcon`、`Metrics.Spacing/Radius`、系统组件。
7. **收尾**：`./scripts/wt-build.sh` 全绿；跑相关测试；写 `docs/handoff/2026-12-19-summary.md`：改了哪些文件、模块边界、功能验收结果、设计评审落实项、未决问题、建议 commit message。

---

## 7. 汇报要求（final report 必须包含）

- 三个文档的绝对路径（design-review / architecture / summary）。
- 每个功能的落点文件 + 验收是否通过；失败项如实列出，不得声称完成。
- apple-design 审视发现的条数、严重度分布、已落实/未落实及原因。
- 测试命令与实际结果（编译 + 测试）。
- 需要用户拍板的开放问题清单（尤其：TabBar vs 单屏、浅色锁定是否放开、provider 协议范围）。
