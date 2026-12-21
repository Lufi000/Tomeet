# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

1. Think Before Coding（编码前先思考）：明确陈述假设；不确定时先问；存在多种理解时列出选项让用户选，而非默默猜测；发现更简单方案时主动提出

2. Simplicity First（简约至上）：只写解决当前问题的最少代码；不做单次使用的抽象；不加未被要求的“灵活性”；不为不可能发生的场景做错误处理。

3. Surgical Changes（精准手术）：只改必须改的部分；不“顺手”重构或格式化无关代码；匹配现有风格；每一行改动都应能追溯到用户的原始需求。

4. Goal-Driven Execution（目标驱动执行）：将任务转化为可验证的目标。例如，把“修复 bug”改成“先写一个能复现该 bug 的测试，再让它通过”。

## 工作方式

2026-10-08 复盘过一条任务：人类只说了 2 句话，我跑了 94 次工具调用、25 分钟，其中约 56% 的 Bash 是重复劳动。下面是针对这些具体浪费的约定，目标 **~15 次工具调用/回合**：

- **一次解析，反复使用。** 路径、UDID、派生变量在任务开头解析一次并复用，不要每条命令都重新 `ls | head -1` 取同一个路径。同一条命令要写第二遍 → 停下来，参数化它。
- **先插桩，再扫参。** 结果出乎意料时，写一个能一次打印**全部**相关事实的诊断脚本；不要用「换个参数再跑一遍」逼近答案。
- **不轮询。** 进程 / 构建状态查一次，然后等通知，不要反复 `ps | grep`。
- **子 agent 带闸。** 只派窄问题 + 明确的停止条件，禁止「研究一下」这类开放式任务。**自己 ≤5 次工具调用能做完的，不派。**
- **进度闸。** 连续约 20 次工具调用还没有人类回合时，停下来汇报一次，让人有机会纠偏。
- **提交节奏。** 说 commit 就**直接执行**：先跑**相关**的验证，不要先跑一遍全量回归 —— 全量在这台机器上要几分钟且常被多 session 争抢拖垮，相关的那几条够用；全量留给你想跑的时候跑。**验证通过后**提交到本地 feature 分支 → **合并进 `main` 再 push 到 `origin/main`** → 删掉本地 feature 分支，远程不留单独的 feature 分支。**验证没通过就不要提交/合并/推送**，先修到通过。**例外**：改动本身属于「改了才知道对不对」的类型（迁移、并发、解析器）时仍先验证，但要说一声在跑，别默默等几分钟。
- **设计 / 架构工作先分两类并分别标价。**「抗变化」（token、组件层、门禁 —— 大改时只改这几处）vs「会被推翻」（逐页迁移、快照基线）。定迁移/重构范围前，先确认视觉方向是否已定。

## 开发命令

工程 `Tomeet/Tomeet.xcodeproj`，scheme `Tomeet`，DerivedData 固定在仓库内 `.deriveddata/`。测试是 Swift Testing（`import Testing`），没有 XCTest。App 面向 iPhone（iOS 26.2）。

- `./scripts/wt-build.sh` —— 只编译（含测试 target），走 generic destination，**完全不碰模拟器**。改了代码想确认编过就用它。
- `./scripts/wt-test.sh` —— 跑测试。脚本里写死了 simulator UDID（可用 `TOMEET_SIM_UDID` 覆盖）；这台机器上默认 UDID 可能已失效，先 `xcrun simctl list devices available` 找可用设备再传 `TOMEET_SIM_UDID=<udid> ./scripts/wt-test.sh`。
- `./scripts/run-one-test.sh 'TomeetTests/ChapterPagerTests/tinyContainerDoesNotHang'` —— 只跑一个测试并报耗时，也可传 suite 过滤（`'TomeetTests/PageCurlPlanTests'`），日志在 `/tmp/wt-one-test.log`；同样支持 `TOMEET_SIM_UDID`。
- `./scripts/check-real-book.sh [epub]` —— 拿真书验解析器。解析器只依赖 Foundation，用 `swiftc` 直接编，几秒出结论，不用等 xcodebuild。
- `python3 scripts/check-localization.py` —— 本地化门禁（也作为 Xcode build phase「Localization Guard」在构建时跑）：检查新增文案是否进 catalog、五种语言是否都有译文、格式符是否一致。`--list` 列出所有 key。
- `./scripts/link-worktree-assets.sh` —— 新 worktree 里先跑这个。`Secrets.swift` 和 `books/**/*.epub` 都被 gitignore，缺了会以「Cannot find 'Secrets' in scope」这种看不出根因的方式挂掉。
- **真机构建/安装**：`xcodebuild build -scheme Tomeet -project Tomeet/Tomeet.xcodeproj -configuration Debug -destination 'platform=iOS,id=<真机 udid>' -derivedDataPath .deriveddata -allowProvisioningUpdates`，产物在 `.deriveddata/Build/Products/Debug-iphoneos/Tomeet.app`；用 `xcrun devicectl list devices` 找设备，`xcrun devicectl device install app --device <id> <path.app>` 安装，`xcrun devicectl device process launch --device <id> --terminate-existing com.ivy.Tomeet [launch args]` 启动（可带下面的 `--ui-snapshot-*` 参数）。
- 若 `xcodebuild` 报 `swift-plugin-server` / `sandbox_apply` 之类宏沙箱错误，追加 `OTHER_SWIFT_FLAGS='-disable-sandbox'`（本机 SwiftData/Observation 宏的已知环境问题）。

**本机同时有多个 Claude session 在跑同一工程，模拟器是共享资源。** 并发 boot 会把 CoreSimulator 搞僵；覆盖安装同一个 bundle id 会强杀正在跑的测试宿主，报成 `Test crashed with signal kill`，看着像代码 bug。所以确认能编过用 `wt-build.sh`，跑测试走 `wt-test.sh` 的独立设备，别自己拼 `xcodebuild`。

要眼见为实地验动画 / 转场 / 手势（单测测不了那类），用 `verifying-simulator-animations` skill —— App 里已有一批 `#if DEBUG` 的 `--ui-snapshot-*` launch argument（`--ui-snapshot-reader`、`--ui-snapshot-open`、`--ui-snapshot-close`、`--ui-snapshot-curl`、`--ui-snapshot-resume`、`--ui-snapshot-footnote`、`--ui-snapshot-theme=...` 等，定义散在 `RootView` / `HomeView` / `LibraryView` / `ReaderView` / `ReaderHostView`），配合 `xcrun simctl io <udid> recordVideo` 录屏并逐帧看；不要用 `osascript` 点窗口抢用户前台焦点。模拟器录屏的帧时间戳不可靠，判断时长看真实墙钟或日志，不要按帧数反推。

## 架构

Tomeet 是 iPhone 上的 AI 阅读 App（SwiftUI + SwiftData）：读（仿真卷页阅读器）、听（AI 讲书音频）、问（和书对话），对话沉淀为笔记与知识。根视图是三个主标签 `Home / Note / Discover`，书架是从 Home 升起的 sheet，成长/阅读尺/统计/AI 设置收进 Settings。

### 数据（SwiftData）

- `TomeetSchema` 有 V1/V2 两个版本化 schema，V1 是已发布库的冻结快照（含 `TomeetSchemaV1.Book` 快照类型，**不要改**）；新增模型/字段一律进 V2，走 Core Data 轻量迁移（不用 staged migration plan —— 真机 iOS 27 上会启动卡死）。V2 共 10 个模型：原有 `Book`、`ReaderSettings`、`DailyReading`、`Bookmark`、`Highlight`，加上 `ReadingRecord`、`Reflection`、`UserLLMProvider`、`DiscoveryPreferenceRecord`、`AchievementUnlock`。
- `ModelContainerFactory` 是唯一入口（`make(isStoredInMemoryOnly:)` / 迁移测试用 `make(at:)`、`makeV1(at:)`）。启动时 `TomeetApp` 先 `SeedData.cleanupStaleBooks` 再 `SeedData.seedIfNeeded`（`InitialLibrary.json` 目录元数据 + 公版书）。
- 书籍正文不进数据库：构建期 `Tomeet/Scripts/copy-books.sh` 把 `books/public_domain_books/*.epub` 解压进 bundle 的 `Books/<文件名>/`，`Book.sourceFileName` 是线索，由 `BookSourceResolver` 解析成 URL；封面由 `EPUBCoverExtractor` / `BookCoverView` 读取。
- 阅读时长：`ReadingTimeTracker` 汇总会话，`ReaderView` / `AudioPlayerService` 同时写 `DailyReading`（首页目标环）和 `ReadingRecord`（成长/阅读尺/统计读它）；成长高度由 `ReadingMetrics` 派生不落库。

### 阅读器

分层流水线：`EPUBParser` → `BookDocument`（章节、`plainText`、脚注锚点/注文、插图）→ `ChapterPager`（TextKit 分页）→ `ReaderPageMap`（全局页 ↔ 章节/章内页的纯映射）→ `ReaderSession` → `ReaderViewModel`（加载/状态机/位置持久化）→ `ReaderHostView`（SwiftUI 桥 + `Coordinator` 页面缓存/快照）。

- **`ReaderSessionCache`**：内存 LRU（最多 3 本）缓存解析+分页结果，key 含 book id 与排版参数（**不含主题**：主题只按角色重上墨色）。同 key 加载合并成一次后台任务；`HomeView` 出现时预热最近在读的书；命中时 `loadBook` 同步就绪，不再翻空白纸页等 loading。
- **卷页引擎**（`Views/Reader/PageCurl/`）：
  - `PageCurlRenderer`：内联 MSL 运行时编译的 Metal 渲染器。2D 网格绕圆柱折痕卷曲（可倾斜 `tilt`），正面/背面分趟绘制，每张纸有投在下面几层上的阴影 pass；支持多张纸同时扇动（入场连翻）。快照纹理用 `layer.render(in:)`（同步，不用 `drawHierarchy`）。
  - `ReaderPagerController`：翻页容器 + 状态机。静止时显示真实 `ReaderPageVC`（`UITextView`，选字/高亮/脚注/点击都照旧），动画期间在其上盖 `MTKView`。负责：封面卷开、解析未完成时的 blank 纸页循环翻动（翻页即 loading）、入场扇形连翻 → 落到当前页、手动跟手拖动（`PageTurnMotion.fingerCurl`：折痕线穿过指尖，横向拖多少卷多少，指尖上下位置决定折痕倾角，松手按进度/速度翻过或弹回）、程序化相邻页跳转、合书反卷。
  - `BookCurlTransition` + `BookOpenTransition`：EPUB 开/合书与 pager 共用一套状态机（`lifting → openingCurl → reading → closingCurl → closingLift`）：封面从书架原位抬起 → 满屏封面页用同一卷页引擎卷开 → 接 loading 翻页/入场 → 落到当前页；合书反之（当前页反卷回封面 → 封面缩回书架）。非 EPUB（PDF/MOBI）与「减弱动效」仍走旧的三维翻转（`BookOpenGeometry`）。
- 两条最容易踩的不变量：
  - **分页端和渲染端必须用同一套度量。** `PaginationContext`（pageSize + 安全区内衬）由分页算好，渲染端照着摆，不让两端各自算 —— 否则换行宽度不一致，文字错位。
  - **`TextPage.text` 与 `Chapter.plainText` 逐字对应。** 高亮、书签、阅读位置的字符偏移全靠这个对应关系换算。章标题这类东西因此挂在 `PageHeader` 上，只占高度、不占字符，不能混进正文串。
- 位置用 `ReaderLocation`（`"章节:字符偏移"`）编码，与字号/设备无关，存在 `Book.currentLocation`。
- 阅读内交互：长按选词菜单（`Translate` + `Highlight` 调色板）、`FootnoteSheet` 注文面板（`BookDocument.noteText(for:)`）、`TranslationSheet` 划词翻译（`TranslationLanguage` / `TranslationPrompt`，经 `ProviderChatService` 走 BFF/模型）、主题/字体/边距设置（`ReaderSettings` / `ReaderTheme`，换主题不重新分页，只按 `.tomeetThemeRole` 重上色；换字号/边距/旋转会重建 session 并命中缓存或重分页）、阅读尺（`Features/Ruler`）。

### 本地化（有构建期门禁）

- 支持语言唯一来源是 `Tomeet/Localization/AppLanguage.supportedCodes`：`en`、`zh-Hans`、`zh-Hant`、`ja`、`ko`；字符串在 `Localizable.xcstrings`。App 内切换写 `AppleLanguages`，下次启动生效。
- 新增/修改任何用户可见文案：`String(localized:)` 或 SwiftUI 自动本地化的字面量都必须进 catalog，并补齐全部 5 种语言译文；格式符必须与 key 一致，需要复数时用 catalog 的 plural variations。
- 门禁：Xcode build phase「Localization Guard」运行 `scripts/check-localization.py`，测试 `LocalizationGuardTests` 同样会查。

### 设计系统（有测试门禁）

`Theme`（色）、`Metrics`（`Spacing` / `Radius` 刻度）、`TextRole` 与 `IconRole`（文字/图标的角色，经 `.tText(...)` / `.tIcon(...)` 套用）。

`DesignSystemGuardTests` 扫 `Tomeet/Tomeet/Views/` 拦魔法数字与字体违规（数字 padding/spacing/radius、裸字号、裸 hex、`Color.black/white`、`Spacing.x/2`、SF Symbol 挂 `.font(.app` 等），带一份待重画页面的豁免清单（目前为空，**只应缩短，不应增长**）。个别确实需要的例外在行尾写 `// design-system-exempt: <非空理由>`。

### AI 后端与 Provider

- App 不直连模型：默认请求打到自家 BFF（Go，源码在 `bff/`，`X-App-Token` 鉴权 + `X-Device-ID`），BFF 再带服务端 key 转发（DeepSeek）。App 侧只持 token —— `Secrets.swift`（gitignored，模板见 `Secrets.swift.template`）；模型 key 只在服务器上。
- 用户也可在 Settings 里配置 OpenAI-compatible provider：`UserLLMProvider`（`ProviderRepository`，key 只进 `KeychainStore`，记录里只存 `keychainAccount`）；`ProviderChatService.resolve(context:book:)` 统一选路，未配置/不可用时回落到内置 `DeepSeekChatService`。`PromptAssembly` 组装书籍元数据 + 当前阅读位置附近的正文摘录作为上下文；划词翻译 `TranslationPrompt` 复用同一条聊天通道。

### 其他功能模块

- `Views/Home`：Carousel + Continue Reading + 书架横排；`Views/Library`：筛选/导入/未读弹层；`Views/Note`：按书/路径聚合的高亮与感想；`Views/Discover`：偏好驱动的推荐（`Domain/Discovery`）；`Views/Settings`：成长、阅读尺、统计、AI provider、语言等入口；`Domain/GrowthEngine` + `Features/Ruler`：成长动物/成就与阅读尺（视觉方向与设计评审见 `docs/handoff/`、`docs/decisions/`）。
- 听书：`AudioPlayerService`（AVPlayer + 锁屏/系统音频控制）+ `NarrationLoader` + `Views/Listen`。
- 图标/空状态插画风格见 `.cursor/skills/tomeet-icons/SKILL.md`。
