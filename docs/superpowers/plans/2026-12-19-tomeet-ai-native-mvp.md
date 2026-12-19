# Tomeet AI-Native Membership MVP Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a TestFlight-buildable Tomeet that turns the existing EPUB reader into a direction → path → notes membership product, with one signed-off Finance path, time-based weekly unlocks, and two note entrances (in-app highlights + pasted WeChat notes).

**Architecture:** Path content ships as a bundled `Paths.json`, decoded into pure `PathCatalog` values and validated at load. A new `PathEnrollment` SwiftData model pins the path version and completed book keys at join time; a pure `PathSchedule` derives unlocks from elapsed weeks. Path UI is a new tab that joins, shows the weekly sequence, and opens per-book guides; notes are an aggregate read over the existing `Highlight` and `Reflection` tables, not a new note table. WeChat text is normalized and written into `Reflection` with `source = .wechat` and an optional `pathBookKey`.

**Tech Stack:** SwiftUI, SwiftData (versioned schema V3, lightweight migration), Swift Testing, bundled JSON resources. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-19-tomeet-ai-native-design.md`

## Global Constraints

- No accounts, no cloud sync, no server calls for path content or notes in this MVP. Everything is local.
- Path content is bundled JSON. Once a path version ships, never edit its content in place; publish a new `version`.
- Unlock is by elapsed time, not reading progress: first book on join day, one more book every 7 days.
- Membership is a free TestFlight trial: every path and book is unlocked; there is no IAP in this MVP.
- Only the Finance path is signed off for launch. The catalog structure supports more directions; do not invent Psychology content.
- Notes come from exactly two tables: `Highlight` (in-app EPUB) and `Reflection` (written / WeChat-pasted). Do not add a parallel `Note` model or table.
- SwiftData: add new models and fields only in `TomeetSchemaV3`; never modify `TomeetSchemaV1` or `V2`. Use lightweight migration stages only.
- UI copy follows existing app chrome in English (`Home`, `Discover`); path scaffolding copy in `Paths.json` is Chinese, matching the design doc.
- All new views must use `Theme`, `Spacing`, `Radius`, `.tText(...)`, `.tIcon(...)`, `.tCard()`, `TPageHeader`, `TEmptyState`. No numeric padding, spacing, corner radius, or font sizes in `Tomeet/Tomeet/Views/`; `DesignSystemGuardTests` must pass without growing its exemption list.
- Tests use Swift Testing (`import Testing`), never XCTest.
- Build with `./scripts/wt-build.sh`; run tests with `./scripts/run-one-test.sh` or `./scripts/wt-test.sh`. Never invoke `xcodebuild` directly and never boot a simulator manually.
- New files under `Tomeet/Tomeet/` are auto-included by the Xcode synchronized group; do not edit `project.pbxproj`.
- Commit at the end of every task with the exact message shown.

## Review Focus

1. **`Paths.json` missing or malformed** (bad merge, resource not copied): the Paths tab must show an error/empty state and the rest of the app must keep working. Pinned by `PathCatalogTests.decodeReportsMalformedJSON` in Task 1 and `PathView`'s error state in Task 6.
2. **Rejoining the same path, or relaunching after reinstall** (no accounts): joining twice must reuse one enrollment and keep completed books; it must not create duplicate rows or reset progress. Pinned by `PathRepositoryTests.rejoiningSamePathKeepsProgress` in Task 5.
3. **Week boundaries, DST, and a clock moved backwards**: unlocked count must stay between 1 and `books.count`, never negative, and a 7-day week must count as seven calendar days even across DST. Pinned by `PathScheduleTests` in Task 4.
4. **A WeChat note for a book the user did not import** (external reading): the note must attach to the path book and appear once, not vanish and not split into one group per paste. Pinned by `WeChatNoteImporterTests.pathBookDraftCarriesKey` and `NoteAggregatorTests` in Tasks 8 and 10.
5. **Same title, different author** (wrong edition): the matcher must not silently attach a path guide to the wrong book; it should return nil and the UI should offer import. Pinned by `PathBookMatcherTests.sameTitleDifferentAuthorDoesNotMatch` in Task 7.

---

## File Structure

**New domain**
- `Tomeet/Tomeet/Domain/PathCatalog.swift` — catalog/path/book value types, roles, validation.
- `Tomeet/Tomeet/Domain/PathSchedule.swift` — pure time-unlock math.
- `Tomeet/Tomeet/Domain/Note.swift` — `NoteSource`, `NoteEntry`, `NoteBookGroup`, `NoteAggregator`.
- `Tomeet/Tomeet/Domain/WeChatNoteImporter.swift` — text normalization, note targets, draft construction.

**New data**
- `Tomeet/Tomeet/Data/Paths.json` — bundled Finance path content.
- `Tomeet/Tomeet/Data/PathCatalogLoader.swift` — decode + validate the bundled file.
- `Tomeet/Tomeet/Data/PathRepository.swift` — enroll, read enrollment, mark book completed.
- `Tomeet/Tomeet/Models/PathEnrollment.swift` — pinned path membership row.

**New services**
- `Tomeet/Tomeet/Services/PathBookMatcher.swift` — map a path book to a library `Book`.

**New views**
- `Tomeet/Tomeet/Views/Path/PathView.swift` — Paths tab: directions, path cards, all-notes link.
- `Tomeet/Tomeet/Views/Path/PathDetailView.swift` — one path: week state, book sequence, join, notes link.
- `Tomeet/Tomeet/Views/Path/PathBookDetailView.swift` — guide copy, open/import, mark read.
- `Tomeet/Tomeet/Views/Path/NotesView.swift` — notes grouped by book, optional path filter.
- `Tomeet/Tomeet/Views/Path/WeChatImportView.swift` — paste and save a WeChat note.

**Modified**
- `Tomeet/Tomeet/Models/ReadingData.swift` — `Reflection.sourceRaw`, `Reflection.pathBookKey`.
- `Tomeet/Tomeet/Data/TomeetSchema.swift` — `TomeetSchemaV3`, V2→V3 stage.
- `Tomeet/Tomeet/Data/ModelContainerFactory.swift` — open V3.
- `Tomeet/Tomeet/Data/ReadingRepository.swift` — `notes()`, persist draft source/path key.
- `Tomeet/Tomeet/Domain/Protocols.swift` — `ReflectionDraft.source`, `.pathBookKey`.
- `Tomeet/Tomeet/RootView.swift` — add Paths tab.
- `Tomeet/Tomeet/Info.plist` — fix `ITSAppUsesNonExemptEncryption`.
- `Tomeet/TomeetTests/MigrationTests.swift` — V1→V3 assertions.
- `Tomeet/TomeetTests/RepositoryTests.swift` — persist WeChat source test.

**New tests**
- `Tomeet/TomeetTests/PathCatalogTests.swift`
- `Tomeet/TomeetTests/BundledPathContentTests.swift`
- `Tomeet/TomeetTests/PathScheduleTests.swift`
- `Tomeet/TomeetTests/PathRepositoryTests.swift`
- `Tomeet/TomeetTests/PathBookMatcherTests.swift`
- `Tomeet/TomeetTests/NoteAggregatorTests.swift`
- `Tomeet/TomeetTests/WeChatNoteImporterTests.swift`

**Docs**
- `docs/handoff/testflight-checklist.md`

---

## Task 1: Path Catalog Values and Loader

**Files:**
- Create: `Tomeet/Tomeet/Domain/PathCatalog.swift`
- Create: `Tomeet/Tomeet/Data/PathCatalogLoader.swift`
- Test: `Tomeet/TomeetTests/PathCatalogTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `PathCatalog`, `DirectionDefinition`, `PathDefinition`, `PathBookDefinition`, `PathBookRole`
  - `PathCatalog.validated() throws -> PathCatalog`
  - `PathCatalogValidationError`, `PathCatalogValidationError.Kind`
  - `PathCatalogLoader.load(_ bundle: Bundle = .main) throws -> PathCatalog`
  - `PathCatalogLoader.decode(_ data: Data) throws -> PathCatalog`
  - `PathCatalogLoader.LoadError` with `.missingResource` / `.malformedJSON`

- [ ] **Step 1: Write the failing tests**

Create `Tomeet/TomeetTests/PathCatalogTests.swift`:

```swift
import Foundation
import Testing
@testable import Tomeet

@Suite("Path catalog")
struct PathCatalogTests {
    private func makeCatalog(weeks: Int = 2, bookCount: Int = 2, bookKey: String = "book-1") -> PathCatalog {
        PathCatalog(
            catalogVersion: "test-1",
            directions: [
                DirectionDefinition(
                    id: "finance",
                    title: "Finance",
                    subtitle: "Money",
                    paths: [
                        PathDefinition(
                            id: "finance-basics",
                            directionID: "finance",
                            title: "Finance Basics",
                            promise: "Four weeks",
                            weeks: weeks,
                            version: 1,
                            books: (1...bookCount).map { index in
                                PathBookDefinition(
                                    key: index == 1 ? bookKey : "book-\(index)",
                                    catalogID: nil,
                                    title: "Book \(index)",
                                    author: "Author",
                                    role: .foundation,
                                    whyNow: "Because",
                                    preQuestions: ["Question"],
                                    keyChapters: ["All"],
                                    postCheck: ["Check"],
                                    bridgeFromPrev: nil,
                                    bridgeToNext: nil
                                )
                            }
                        )
                    ]
                )
            ]
        )
    }

    @Test func validCatalogPasses() throws {
        let catalog = try makeCatalog().validated()
        #expect(catalog.directions.count == 1)
    }

    @Test func weeksMustEqualBookCount() {
        #expect(throws: PathCatalogValidationError.self) {
            try makeCatalog(weeks: 4, bookCount: 2).validated()
        }
    }

    @Test func duplicateBookKeyIsRejected() {
        #expect(throws: PathCatalogValidationError.self) {
            try makeCatalog(bookCount: 2, bookKey: "book-2").validated()
        }
    }

    @Test func emptyWhyNowIsRejected() {
        var catalog = makeCatalog()
        let path = catalog.directions[0].paths[0]
        let broken = PathBookDefinition(
            key: path.books[0].key,
            catalogID: nil,
            title: path.books[0].title,
            author: path.books[0].author,
            role: path.books[0].role,
            whyNow: "  ",
            preQuestions: path.books[0].preQuestions,
            keyChapters: path.books[0].keyChapters,
            postCheck: path.books[0].postCheck,
            bridgeFromPrev: nil,
            bridgeToNext: nil
        )
        catalog = PathCatalog(
            catalogVersion: catalog.catalogVersion,
            directions: [
                DirectionDefinition(
                    id: "finance",
                    title: "Finance",
                    subtitle: "Money",
                    paths: [
                        PathDefinition(
                            id: path.id,
                            directionID: path.directionID,
                            title: path.title,
                            promise: path.promise,
                            weeks: 1,
                            version: path.version,
                            books: [broken]
                        )
                    ]
                )
            ]
        )
        #expect(throws: PathCatalogValidationError.self) {
            try catalog.validated()
        }
    }

    @Test func decodeReportsMalformedJSON() {
        let broken = Data("{\"catalogVersion\":".utf8)
        #expect(throws: PathCatalogLoader.LoadError.self) {
            try PathCatalogLoader.decode(broken)
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathCatalogTests/validCatalogPasses'`

Expected: compile failure, `cannot find 'PathCatalog' in scope`.

- [ ] **Step 3: Implement the catalog types**

Create `Tomeet/Tomeet/Domain/PathCatalog.swift`:

```swift
import Foundation

struct PathCatalog: Decodable, Equatable, Sendable {
    let catalogVersion: String
    let directions: [DirectionDefinition]

    func validated() throws -> PathCatalog {
        guard !directions.isEmpty else {
            throw PathCatalogValidationError(kind: .emptyDirections)
        }
        var directionIDs = Set<String>()
        var pathIDs = Set<String>()
        for direction in directions {
            guard directionIDs.insert(direction.id).inserted else {
                throw PathCatalogValidationError(kind: .duplicateDirectionID(direction.id))
            }
            for path in direction.paths {
                guard pathIDs.insert(path.id).inserted else {
                    throw PathCatalogValidationError(kind: .duplicatePathID(path.id))
                }
                guard path.directionID == direction.id else {
                    throw PathCatalogValidationError(
                        kind: .directionMismatch(pathID: path.id, directionID: path.directionID)
                    )
                }
                guard path.weeks == path.books.count else {
                    throw PathCatalogValidationError(
                        kind: .pathWeekMismatch(pathID: path.id, weeks: path.weeks, bookCount: path.books.count)
                    )
                }
                var bookKeys = Set<String>()
                for book in path.books {
                    guard bookKeys.insert(book.key).inserted else {
                        throw PathCatalogValidationError(kind: .duplicateBookKey(pathID: path.id, key: book.key))
                    }
                    let fields = [
                        ("key", book.key),
                        ("title", book.title),
                        ("author", book.author),
                        ("whyNow", book.whyNow),
                    ]
                    for (field, value) in fields
                    where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        throw PathCatalogValidationError(
                            kind: .emptyBookField(pathID: path.id, key: book.key, field: field)
                        )
                    }
                    guard !book.preQuestions.isEmpty, !book.postCheck.isEmpty else {
                        throw PathCatalogValidationError(
                            kind: .emptyBookField(pathID: path.id, key: book.key, field: "questions")
                        )
                    }
                }
            }
        }
        return self
    }
}

struct DirectionDefinition: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let paths: [PathDefinition]
}

struct PathDefinition: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let directionID: String
    let title: String
    let promise: String
    let weeks: Int
    let version: Int
    let books: [PathBookDefinition]
}

enum PathBookRole: String, Decodable, CaseIterable, Sendable {
    case foundation
    case expand
    case counterExample
    case closing

    var displayName: String {
        switch self {
        case .foundation: "Foundation"
        case .expand: "Expand"
        case .counterExample: "Counterexample"
        case .closing: "Closing"
        }
    }
}

struct PathBookDefinition: Decodable, Equatable, Identifiable, Sendable {
    var id: String { key }

    let key: String
    let catalogID: String?
    let title: String
    let author: String
    let role: PathBookRole
    let whyNow: String
    let preQuestions: [String]
    let keyChapters: [String]
    let postCheck: [String]
    let bridgeFromPrev: String?
    let bridgeToNext: String?
}

struct PathCatalogValidationError: Error, Equatable {
    enum Kind: Equatable {
        case emptyDirections
        case duplicateDirectionID(String)
        case duplicatePathID(String)
        case directionMismatch(pathID: String, directionID: String)
        case pathWeekMismatch(pathID: String, weeks: Int, bookCount: Int)
        case duplicateBookKey(pathID: String, key: String)
        case emptyBookField(pathID: String, key: String, field: String)
    }

    let kind: Kind
}
```

- [ ] **Step 4: Implement the loader**

Create `Tomeet/Tomeet/Data/PathCatalogLoader.swift`:

```swift
import Foundation

enum PathCatalogLoader {
    enum LoadError: Error, Equatable {
        case missingResource
        case malformedJSON
    }

    static func load(_ bundle: Bundle = .main) throws -> PathCatalog {
        guard let url = bundle.url(forResource: "Paths", withExtension: "json") else {
            throw LoadError.missingResource
        }
        return try decode(try Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> PathCatalog {
        let catalog: PathCatalog
        do {
            catalog = try JSONDecoder().decode(PathCatalog.self, from: data)
        } catch {
            throw LoadError.malformedJSON
        }
        return try catalog.validated()
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathCatalogTests'`

Expected: PASS for all tests in `PathCatalogTests`.

- [ ] **Step 6: Commit**

```bash
git add Tomeet/Tomeet/Domain/PathCatalog.swift Tomeet/Tomeet/Data/PathCatalogLoader.swift Tomeet/TomeetTests/PathCatalogTests.swift
git commit -m "$(cat <<'EOF'
feat(path): add path catalog values and validated loader

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Bundled Finance Path Content

**Files:**
- Create: `Tomeet/Tomeet/Data/Paths.json`
- Test: `Tomeet/TomeetTests/BundledPathContentTests.swift`

**Interfaces:**
- Consumes: `PathCatalogLoader.load()`, `PathBookRole`.
- Produces: the bundled `Paths.json` resource, `catalog.directions[0].id == "finance"`, path id `finance-basics`, version `1`, four books.

- [ ] **Step 1: Write the failing content test**

Create `Tomeet/TomeetTests/BundledPathContentTests.swift`:

```swift
import Foundation
import Testing
@testable import Tomeet

@Suite("Bundled path content")
struct BundledPathContentTests {
    @Test func financePathHasFourWeeklyBooksAndScaffolding() throws {
        let catalog = try PathCatalogLoader.load()
        let direction = try #require(catalog.directions.first { $0.id == "finance" })
        let path = try #require(direction.paths.first { $0.id == "finance-basics" })

        #expect(path.version == 1)
        #expect(path.weeks == 4)
        #expect(path.books.count == 4)
        #expect(Set(path.books.map(\.role)) == Set(PathBookRole.allCases))

        for book in path.books {
            #expect(!book.title.isEmpty)
            #expect(!book.author.isEmpty)
            #expect(!book.whyNow.isEmpty)
            #expect(book.preQuestions.count >= 2)
            #expect(!book.postCheck.isEmpty)
            #expect(!book.keyChapters.isEmpty)
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./scripts/run-one-test.sh 'TomeetTests/BundledPathContentTests/financePathHasFourWeeklyBooksAndScaffolding'`

Expected: FAIL with `LoadError.missingResource`.

- [ ] **Step 3: Create `Tomeet/Tomeet/Data/Paths.json`**

This copy is provisional; the content team can revise it, but must bump `version` after release.

```json
{
  "catalogVersion": "2026-12-19.1",
  "directions": [
    {
      "id": "finance",
      "title": "Finance",
      "subtitle": "从会存钱到拿得住",
      "paths": [
        {
          "id": "finance-basics",
          "directionID": "finance",
          "title": "财经入门：四周建立自己的投资原则",
          "promise": "四周读完四本书，把「存钱、理解风险、留安全边际、拿住组合」变成一套自己的规则。",
          "weeks": 4,
          "version": 1,
          "books": [
            {
              "key": "finance-01-kid",
              "catalogID": null,
              "title": "小狗钱钱",
              "author": "博多·舍费尔",
              "role": "foundation",
              "whyNow": "先不碰股票，先分清「需要」和「想要」。这本用故事把储蓄、目标和「金鹅」讲清楚，是后面三本的地基。",
              "preQuestions": [
                "你现在的钱分成几份？",
                "哪一笔支出让你真正更自由？",
                "如果只能保留一个账户，你留哪个？"
              ],
              "keyChapters": ["全书"],
              "postCheck": [
                "你的日常、梦想、金鹅三笔钱各占多少？",
                "哪一条消费你决定停掉？",
                "下周你要自动存下多少？"
              ],
              "bridgeFromPrev": null,
              "bridgeToNext": "有了储蓄，下一本把「钱怎么增值」放回真实世界。"
            },
            {
              "key": "finance-02-psychology",
              "catalogID": null,
              "title": "金钱心理学",
              "author": "摩根·豪泽尔",
              "role": "expand",
              "whyNow": "投资结果不只由公式决定，也由行为和运气决定。先看见自己的偏差，再谈收益。",
              "preQuestions": [
                "你见过谁在市场里做出「不理性」的选择？",
                "你能承受多大的回撤？",
                "你的投资期限真的是十年吗？"
              ],
              "keyChapters": ["全书"],
              "postCheck": [
                "哪一条行为偏差最像你？",
                "你的风险承受力被哪件事高估了？",
                "你愿意为「睡得着」放弃多少收益？"
              ],
              "bridgeFromPrev": "储蓄是起点，但市场会用情绪考验它。",
              "bridgeToNext": "理解了行为，下一本用一套清单约束自己。"
            },
            {
              "key": "finance-03-intelligent-investor",
              "catalogID": null,
              "title": "聪明的投资者",
              "author": "本杰明·格雷厄姆",
              "role": "counterExample",
              "whyNow": "用「市场先生」和「安全边际」给前面的乐观叙事踩刹车。这本负责让你在下跌时不至于失控。",
              "preQuestions": [
                "价格下跌时，你看到的是风险还是折扣？",
                "你买入前写下了什么理由？",
                "你能接受五年不涨吗？"
              ],
              "keyChapters": ["第 8 章", "第 20 章"],
              "postCheck": [
                "你的「安全边际」具体是多少？",
                "你会在什么条件下卖出？",
                "你如何区分投资与投机？"
              ],
              "bridgeFromPrev": "行为偏差需要规则来兜底。",
              "bridgeToNext": "最后一本把规则落到可执行的组合与长期计划。"
            },
            {
              "key": "finance-04-random-walk",
              "catalogID": null,
              "title": "漫步华尔街",
              "author": "伯顿·马尔基尔",
              "role": "closing",
              "whyNow": "把前面的原则收束成普通人可执行的长期方案：低成本、分散、少动。",
              "preQuestions": [
                "你付了多少费用给「专业管理」？",
                "你相信能长期战胜市场吗？",
                "你的组合里有几成是重复风险？"
              ],
              "keyChapters": ["全书"],
              "postCheck": [
                "你的长期组合准备怎么配？",
                "你打算多久复盘一次？",
                "哪一条原则你愿意写下来贴在桌上？"
              ],
              "bridgeFromPrev": "有了安全边际，最后一本回答「具体买什么、怎么拿住」。",
              "bridgeToNext": null
            }
          ]
        }
      ]
    }
  ]
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `./scripts/run-one-test.sh 'TomeetTests/BundledPathContentTests/financePathHasFourWeeklyBooksAndScaffolding'`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Tomeet/Tomeet/Data/Paths.json Tomeet/TomeetTests/BundledPathContentTests.swift
git commit -m "$(cat <<'EOF'
feat(path): bundle the first finance path

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: V3 Schema, Note Source, and Path Enrollment

**Files:**
- Create: `Tomeet/Tomeet/Domain/Note.swift`
- Create: `Tomeet/Tomeet/Models/PathEnrollment.swift`
- Modify: `Tomeet/Tomeet/Models/ReadingData.swift:37-54`
- Modify: `Tomeet/Tomeet/Data/TomeetSchema.swift`
- Modify: `Tomeet/Tomeet/Data/ModelContainerFactory.swift`
- Test: `Tomeet/TomeetTests/MigrationTests.swift`

**Interfaces:**
- Consumes: existing `Book`, `Highlight`, `Reflection`.
- Produces:
  - `enum NoteSource: String, CaseIterable, Sendable { case highlight, reflection, wechat }`
  - `Reflection.source: NoteSource` (computed over `sourceRaw`)
  - `Reflection.pathBookKey: String?`
  - `PathEnrollment(pathID:pathVersion:directionID:joinedAt:completedBookKeys:)`
  - `TomeetSchemaV3`, V3 factory and migration plan.

- [ ] **Step 1: Add `NoteSource`**

Create `Tomeet/Tomeet/Domain/Note.swift`:

```swift
import Foundation

enum NoteSource: String, CaseIterable, Sendable {
    case highlight
    case reflection
    case wechat

    var displayName: String {
        switch self {
        case .highlight: "Highlight"
        case .reflection: "Reflection"
        case .wechat: "WeChat"
        }
    }
}
```

- [ ] **Step 2: Add the new Reflection fields**

In `Tomeet/Tomeet/Models/ReadingData.swift`, add to `Reflection`:

```swift
    /// 旧行迁移时默认成普通手账；微信导入写 `.wechat`。
    var sourceRaw: String = "reflection"
    /// 微信导入的笔记可能还没有对应的 `Book` 行，用路径里的书 key 归组。
    var pathBookKey: String?
```

Change the initializer to:

```swift
    init(
        date: Date,
        bookID: UUID,
        bookTitle: String,
        rating: Int?,
        note: String,
        source: NoteSource = .reflection,
        pathBookKey: String? = nil,
        id: UUID = UUID()
    ) {
        self.id = id
        self.date = date
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.rating = rating
        self.note = note
        self.sourceRaw = source.rawValue
        self.pathBookKey = pathBookKey
    }

    var source: NoteSource {
        get { NoteSource(rawValue: sourceRaw) ?? .reflection }
        set { sourceRaw = newValue.rawValue }
    }
```

- [ ] **Step 3: Add the enrollment model**

Create `Tomeet/Tomeet/Models/PathEnrollment.swift`:

```swift
import Foundation
import SwiftData

/// 加入一条路径时钉住版本；之后内容升级也不改这一行。
@Model
final class PathEnrollment {
    @Attribute(.unique) var pathID: String
    var pathVersion: Int
    var directionID: String
    var joinedAt: Date
    var completedBookKeys: [String]

    init(
        pathID: String,
        pathVersion: Int,
        directionID: String,
        joinedAt: Date = .now,
        completedBookKeys: [String] = []
    ) {
        self.pathID = pathID
        self.pathVersion = pathVersion
        self.directionID = directionID
        self.joinedAt = joinedAt
        self.completedBookKeys = completedBookKeys
    }
}
```

- [ ] **Step 4: Add V3 to the schema and factory**

In `Tomeet/Tomeet/Data/TomeetSchema.swift`, add below `TomeetSchemaV2`:

```swift
/// V3：路径会员 + 笔记来源。旧模型只做加法，lightweight 迁移。
enum TomeetSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    static var models: [any PersistentModel.Type] {
        TomeetSchemaV2.models + [PathEnrollment.self]
    }
}
```

Change the plan to:

```swift
enum TomeetMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [TomeetSchemaV1.self, TomeetSchemaV2.self, TomeetSchemaV3.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: TomeetSchemaV1.self, toVersion: TomeetSchemaV2.self),
            .lightweight(fromVersion: TomeetSchemaV2.self, toVersion: TomeetSchemaV3.self),
        ]
    }
}
```

In `Tomeet/Tomeet/Data/ModelContainerFactory.swift`, replace `TomeetSchemaV2` with `TomeetSchemaV3` in `make(isStoredInMemoryOnly:)` and `make(at:)`. Leave `makeV1(at:)` unchanged.

- [ ] **Step 5: Update the migration tests**

In `Tomeet/TomeetTests/MigrationTests.swift`:

Rename `v1StoreOpensUnderV2AndKeepsData` to `v1StoreOpensUnderV3AndKeepsData`. Keep all V1 data assertions, then add after the existing assertions:

```swift
        let oldBook = try #require(try context.fetch(FetchDescriptor<Book>()).first)
        let reflection = Reflection(
            date: .now,
            bookID: oldBook.id,
            bookTitle: oldBook.title,
            rating: nil,
            note: "老数据"
        )
        context.insert(reflection)
        try context.save()

        #expect(reflection.source == .reflection)
        #expect(reflection.pathBookKey == nil)
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).isEmpty)
```

Replace `v2ModelsAreAllRegistered` with:

```swift
    @Test func v3ModelsAreAllRegistered() {
        #expect(TomeetSchemaV3.models.count == TomeetSchemaV2.models.count + 1)
        #expect(TomeetMigrationPlan.schemas.count == 3)
        #expect(TomeetMigrationPlan.stages.count == 2)
    }
```

- [ ] **Step 6: Run the migration tests**

Run: `./scripts/run-one-test.sh 'TomeetTests/MigrationTests/v1StoreOpensUnderV3AndKeepsData'`

Expected: PASS. Then run `./scripts/run-one-test.sh 'TomeetTests/MigrationTests/v3ModelsAreAllRegistered'`.

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add Tomeet/Tomeet/Domain/Note.swift Tomeet/Tomeet/Models/PathEnrollment.swift Tomeet/Tomeet/Models/ReadingData.swift Tomeet/Tomeet/Data/TomeetSchema.swift Tomeet/Tomeet/Data/ModelContainerFactory.swift Tomeet/TomeetTests/MigrationTests.swift
git commit -m "$(cat <<'EOF'
feat(data): add path enrollment and note source in V3

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Time-Based Unlock Schedule

**Files:**
- Create: `Tomeet/Tomeet/Domain/PathSchedule.swift`
- Test: `Tomeet/TomeetTests/PathScheduleTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `PathSchedule(bookCount: Int, joinedAt: Date, calendar: Calendar = .current)`
  - `unlockedBookCount(now: Date) -> Int`
  - `isUnlocked(bookAt index: Int, now: Date) -> Bool`
  - `unlockDate(forBookAt index: Int) -> Date`
  - `currentWeek(now: Date) -> Int`

- [ ] **Step 1: Write the failing tests**

Create `Tomeet/TomeetTests/PathScheduleTests.swift`:

```swift
import Foundation
import Testing
@testable import Tomeet

@Suite("Path schedule")
struct PathScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    @Test func joinDayUnlocksOnlyTheFirstBook() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)

        #expect(schedule.unlockedBookCount(now: joined) == 1)
        #expect(schedule.isUnlocked(bookAt: 0, now: joined))
        #expect(!schedule.isUnlocked(bookAt: 1, now: joined))
        #expect(schedule.currentWeek(now: joined) == 1)
    }

    @Test func oneMoreBookPerCompletedWeek() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)

        #expect(schedule.unlockedBookCount(now: calendar.date(byAdding: .day, value: 7, to: joined)!) == 2)
        #expect(schedule.unlockedBookCount(now: calendar.date(byAdding: .day, value: 21, to: joined)!) == 4)
        #expect(schedule.unlockedBookCount(now: calendar.date(byAdding: .day, value: 90, to: joined)!) == 4)
    }

    @Test func clockMovedBackwardsNeverLocksTheFirstBook() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)
        let earlier = calendar.date(byAdding: .day, value: -30, to: joined)!

        #expect(schedule.unlockedBookCount(now: earlier) == 1)
    }

    @Test func sevenCalendarDaysCountAsOneWeekAcrossDST() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let joined = pacific.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: pacific)
        let weekLater = pacific.date(byAdding: .day, value: 7, to: joined)!

        #expect(schedule.unlockedBookCount(now: weekLater) == 2)
    }

    @Test func unlockDateMatchesTheWeekBoundary() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)

        #expect(schedule.unlockDate(forBookAt: 0) == joined)
        #expect(schedule.unlockDate(forBookAt: 2) == calendar.date(byAdding: .day, value: 14, to: joined)!)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathScheduleTests/joinDayUnlocksOnlyTheFirstBook'`

Expected: compile failure, `cannot find 'PathSchedule' in scope`.

- [ ] **Step 3: Implement `PathSchedule`**

Create `Tomeet/Tomeet/Domain/PathSchedule.swift`:

```swift
import Foundation

/// 解锁只看「加入后过了几个七天」，与阅读进度无关。
struct PathSchedule: Equatable, Sendable {
    let bookCount: Int
    let joinedAt: Date
    let calendar: Calendar

    init(bookCount: Int, joinedAt: Date, calendar: Calendar = .current) {
        self.bookCount = bookCount
        self.joinedAt = joinedAt
        self.calendar = calendar
    }

    func unlockedBookCount(now: Date) -> Int {
        guard bookCount > 0 else { return 0 }
        let joinedDay = calendar.startOfDay(for: joinedAt)
        let nowDay = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: joinedDay, to: nowDay).day ?? 0
        let weeks = max(days, 0) / 7
        return min(bookCount, 1 + weeks)
    }

    func isUnlocked(bookAt index: Int, now: Date) -> Bool {
        index >= 0 && index < unlockedBookCount(now: now)
    }

    func currentWeek(now: Date) -> Int {
        unlockedBookCount(now: now)
    }

    func unlockDate(forBookAt index: Int) -> Date {
        calendar.date(byAdding: .day, value: max(index, 0) * 7, to: joinedAt) ?? joinedAt
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathScheduleTests'`

Expected: PASS for all five tests.

- [ ] **Step 5: Commit**

```bash
git add Tomeet/Tomeet/Domain/PathSchedule.swift Tomeet/TomeetTests/PathScheduleTests.swift
git commit -m "$(cat <<'EOF'
feat(path): unlock one book per elapsed week

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Path Repository

**Files:**
- Create: `Tomeet/Tomeet/Data/PathRepository.swift`
- Test: `Tomeet/TomeetTests/PathRepositoryTests.swift`

**Interfaces:**
- Consumes: `PathEnrollment`, `PathDefinition`, `ModelContainerFactory.make(isStoredInMemoryOnly:)`.
- Produces:
  - `PathRepository(context: ModelContext, calendar: Calendar = .current)`
  - `enrollment(pathID: String) throws -> PathEnrollment?`
  - `activeEnrollment() throws -> PathEnrollment?`
  - `enroll(path: PathDefinition, now: Date = .now) throws -> PathEnrollment`
  - `markBookCompleted(_ bookKey: String, in enrollment: PathEnrollment) throws`

- [ ] **Step 1: Write the failing tests**

Create `Tomeet/TomeetTests/PathRepositoryTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Tomeet

enum PathFixture {
    static func path(version: Int = 1, bookCount: Int = 4) -> PathDefinition {
        PathDefinition(
            id: "finance-basics",
            directionID: "finance",
            title: "Finance Basics",
            promise: "Four weeks",
            weeks: bookCount,
            version: version,
            books: (1...bookCount).map { index in
                PathBookDefinition(
                    key: "book-\(index)",
                    catalogID: nil,
                    title: "Book \(index)",
                    author: "Author",
                    role: .foundation,
                    whyNow: "Because",
                    preQuestions: ["Question"],
                    keyChapters: ["All"],
                    postCheck: ["Check"],
                    bridgeFromPrev: nil,
                    bridgeToNext: nil
                )
            }
        )
    }
}

@Suite("Path repository")
@MainActor
struct PathRepositoryTests {
    private func makeContext() throws -> ModelContext {
        try ModelContainerFactory.make(isStoredInMemoryOnly: true).mainContext
    }

    @Test func joiningCreatesOneEnrollmentPinnedToThePathVersion() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)
        let joinedAt = Date(timeIntervalSince1970: 1_700_000_000)

        let enrollment = try repo.enroll(path: PathFixture.path(), now: joinedAt)

        #expect(enrollment.pathID == "finance-basics")
        #expect(enrollment.pathVersion == 1)
        #expect(enrollment.directionID == "finance")
        #expect(enrollment.joinedAt == joinedAt)
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).count == 1)
    }

    @Test func rejoiningSamePathKeepsProgress() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)

        let first = try repo.enroll(path: PathFixture.path())
        try repo.markBookCompleted("book-1", in: first)
        let second = try repo.enroll(path: PathFixture.path(version: 2))

        #expect(second.persistentModelID == first.persistentModelID)
        #expect(second.pathVersion == 1)
        #expect(second.completedBookKeys == ["book-1"])
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).count == 1)
    }

    @Test func markBookCompletedIsIdempotent() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)
        let enrollment = try repo.enroll(path: PathFixture.path())

        try repo.markBookCompleted("book-2", in: enrollment)
        try repo.markBookCompleted("book-2", in: enrollment)

        #expect(enrollment.completedBookKeys == ["book-2"])
    }

    @Test func activeEnrollmentIsTheMostRecentJoin() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)
        let older = try repo.enroll(path: PathFixture.path(), now: Date(timeIntervalSince1970: 1_000))
        let newer = try repo.enroll(
            path: PathDefinition(
                id: "psychology-basics",
                directionID: "psychology",
                title: "Psychology Basics",
                promise: "Four weeks",
                weeks: 1,
                version: 1,
                books: Array(PathFixture.path(bookCount: 1).books)
            ),
            now: Date(timeIntervalSince1970: 2_000)
        )

        #expect(try repo.activeEnrollment()?.persistentModelID == newer.persistentModelID)
        #expect(try repo.enrollment(pathID: "psychology-basics")?.persistentModelID == newer.persistentModelID)
        #expect(older.pathID == "finance-basics")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathRepositoryTests/joiningCreatesOneEnrollmentPinnedToThePathVersion'`

Expected: compile failure, `cannot find 'PathRepository' in scope`.

- [ ] **Step 3: Implement `PathRepository`**

Create `Tomeet/Tomeet/Data/PathRepository.swift`:

```swift
import Foundation
import SwiftData

@MainActor
final class PathRepository {
    private let context: ModelContext
    private let calendar: Calendar

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    func enrollment(pathID: String) throws -> PathEnrollment? {
        let all = try context.fetch(FetchDescriptor<PathEnrollment>())
        return all.first { $0.pathID == pathID }
    }

    func activeEnrollment() throws -> PathEnrollment? {
        let all = try context.fetch(FetchDescriptor<PathEnrollment>())
        return all.max { $0.joinedAt < $1.joinedAt }
    }

    func enroll(path: PathDefinition, now: Date = .now) throws -> PathEnrollment {
        if let existing = try enrollment(pathID: path.id) {
            return existing
        }
        let created = PathEnrollment(
            pathID: path.id,
            pathVersion: path.version,
            directionID: path.directionID,
            joinedAt: now
        )
        context.insert(created)
        try context.save()
        return created
    }

    func markBookCompleted(_ bookKey: String, in enrollment: PathEnrollment) throws {
        guard !enrollment.completedBookKeys.contains(bookKey) else { return }
        enrollment.completedBookKeys.append(bookKey)
        try context.save()
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathRepositoryTests'`

Expected: PASS for all four tests.

- [ ] **Step 5: Commit**

```bash
git add Tomeet/Tomeet/Data/PathRepository.swift Tomeet/TomeetTests/PathRepositoryTests.swift
git commit -m "$(cat <<'EOF'
feat(path): add enrollment repository with pinned versions

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Paths Tab and Path Detail

**Files:**
- Create: `Tomeet/Tomeet/Views/Path/PathView.swift`
- Create: `Tomeet/Tomeet/Views/Path/PathDetailView.swift`
- Modify: `Tomeet/Tomeet/RootView.swift:13-28`

**Interfaces:**
- Consumes: `PathCatalogLoader`, `PathCatalog`, `PathDefinition`, `PathRepository`, `PathSchedule`, `TPageHeader`, `TEmptyState`, `Theme`, `Spacing`, `Radius`.
- Produces: `PathView`, `PathDetailView(path:enrollment:)`.

- [ ] **Step 1: Implement `PathView`**

Create `Tomeet/Tomeet/Views/Path/PathView.swift`. Responsibilities:
- `NavigationStack` + `ScrollView`.
- Load `PathCatalogLoader.load()` in `.task`; on success store `[DirectionDefinition]`; on throw show `TEmptyState(illustration: "EmptyStateReading", title: "Paths are unavailable", message: "Update the app and try again.")`.
- `TPageHeader("Paths", subtitle: "Read a sequence, not a pile.")`.
- Trial badge: `Label("Free trial · every path unlocked", systemImage: "gift")` with `.tText(.meta)` and `.tCard()`.
- For each direction: section title + subtitle, then a card per path. Card shows path title, promise, `"\(path.weeks) weeks · \(path.books.count) books"`, and a status line: `"Not joined"`, `"Week \(schedule.currentWeek(now: .now)) of \(path.books.count)"`, or `"Completed"`.
- Load enrollments once in `.task` via `PathRepository(context:)` and `activeEnrollment()`, keyed by `pathID`; a small `@State private var enrollments: [String: PathEnrollment] = [:]`.
- Each card is a closure-based `NavigationLink { PathDetailView(path: path, enrollment: enrollments[path.id]) } label: { card }`. Do not use value-based navigation; `PathDefinition` is not `Hashable`.
- Do not add the all-notes link in this task; Task 9 adds it after `NotesView` exists.

- [ ] **Step 2: Implement `PathDetailView`**

Create `Tomeet/Tomeet/Views/Path/PathDetailView.swift`. Signature:

```swift
struct PathDetailView: View {
    let path: PathDefinition
    let enrollment: PathEnrollment?
}
```

Responsibilities:
- `@Environment(\.modelContext) private var context`
- `@State private var currentEnrollment: PathEnrollment?` seeded from `enrollment` in `.task`.
- `TPageHeader(path.title, subtitle: path.promise)`.
- If joined: `"Week \(schedule.currentWeek(now: .now)) of \(path.books.count)"` and `"\(completed) of \(path.books.count) read"`.
- If not joined: a prominent `Button("Join this path")` calling `try PathRepository(context: context).enroll(path: path)`, storing the result in `currentEnrollment`, and showing an alert on failure.
- Book rows in order. For each index/book:
  - index number, `book.title`, `book.author`, `book.role.displayName`.
  - lock state from `PathSchedule(bookCount: path.books.count, joinedAt: currentEnrollment?.joinedAt ?? .now)`; if not joined, show `"Join to unlock"`; if locked, show `"Unlocks \(schedule.unlockDate(forBookAt: index).formatted(date: .abbreviated, time: .omitted))"`.
  - completed checkmark if `currentEnrollment?.completedBookKeys.contains(book.key) == true`.
  - Render each row through `private func bookRow(_ book: PathBookDefinition, index: Int) -> some View`; do not wrap it in navigation in this task — Task 7 adds the link once `PathBookDetailView` exists.
- Use `.tText(.sectionTitle)` for title, `.tText(.secondary)` for author, `.tText(.meta)` for state, `Spacing` and `.tCard()`.

- [ ] **Step 3: Add the Paths tab**

In `Tomeet/Tomeet/RootView.swift`, add between Discover and Growth:

```swift
            PathView()
                .tabItem { Label("Paths", systemImage: "map") }
```

Update the comment above `TabView` from four things to five, naming Paths as "follow a curated sequence".

- [ ] **Step 4: Build and run the design guard**

Run: `./scripts/wt-build.sh`

Expected: exit 0, build succeeded.

Run: `./scripts/run-one-test.sh 'TomeetTests/DesignSystemGuardTests/viewsContainNoDesignSystemViolations'`

Expected: PASS. If it reports a violation in a new file, replace the numeric value with the matching `Spacing`/`Radius` token or `.tText(...)` role; do not add exemptions.

- [ ] **Step 5: Commit**

```bash
git add Tomeet/Tomeet/Views/Path/PathView.swift Tomeet/Tomeet/Views/Path/PathDetailView.swift Tomeet/Tomeet/RootView.swift
git commit -m "$(cat <<'EOF'
feat(path): add paths tab and weekly path detail

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Book Matching and Path Book Guide

**Files:**
- Create: `Tomeet/Tomeet/Services/PathBookMatcher.swift`
- Create: `Tomeet/Tomeet/Views/Path/PathBookDetailView.swift`
- Modify: `Tomeet/Tomeet/Views/Path/PathDetailView.swift` (add navigation)
- Test: `Tomeet/TomeetTests/PathBookMatcherTests.swift`

**Interfaces:**
- Consumes: `PathBookDefinition`, `Book`, `BookImporter.normalize`, `PathSchedule`, `PathRepository`, `bookOpening`, `bookImportPresentation(isPresented:)`.
- Produces:
  - `PathBookMatcher.book(for definition: PathBookDefinition, in books: [Book]) -> Book?`
  - `PathBookDetailView(path:pathBook:enrollment:)`

- [ ] **Step 1: Write the failing matcher tests**

Create `Tomeet/TomeetTests/PathBookMatcherTests.swift`:

```swift
import Foundation
import Testing
@testable import Tomeet

@Suite("Path book matcher")
struct PathBookMatcherTests {
    private func definition(catalogID: String? = nil, title: String = "Money", author: String = "Morgan") -> PathBookDefinition {
        PathBookDefinition(
            key: "money-01",
            catalogID: catalogID,
            title: title,
            author: author,
            role: .foundation,
            whyNow: "Because",
            preQuestions: ["Question"],
            keyChapters: ["All"],
            postCheck: ["Check"],
            bridgeFromPrev: nil,
            bridgeToNext: nil
        )
    }

    @Test func catalogIDWinsEvenWhenTitleDiffers() {
        let book = Book(title: "Different Title", author: "Someone", format: .epub, catalogID: "catalog-1")
        let match = PathBookMatcher.book(for: definition(catalogID: "catalog-1"), in: [book])
        #expect(match?.id == book.id)
    }

    @Test func titleAndAuthorMatchNormalizesWhitespaceAndCase() {
        let book = Book(title: "  money ", author: "MORGAN", format: .epub)
        let match = PathBookMatcher.book(for: definition(), in: [book])
        #expect(match?.id == book.id)
    }

    @Test func sameTitleDifferentAuthorDoesNotMatch() {
        let book = Book(title: "Money", author: "Someone Else", format: .epub)
        #expect(PathBookMatcher.book(for: definition(), in: [book]) == nil)
    }

    @Test func noMatchReturnsNil() {
        let book = Book(title: "Other", author: "Author", format: .epub)
        #expect(PathBookMatcher.book(for: definition(), in: [book]) == nil)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathBookMatcherTests/catalogIDWinsEvenWhenTitleDiffers'`

Expected: compile failure, `cannot find 'PathBookMatcher' in scope`.

- [ ] **Step 3: Implement `PathBookMatcher`**

Create `Tomeet/Tomeet/Services/PathBookMatcher.swift`:

```swift
import Foundation

enum PathBookMatcher {
    static func book(for definition: PathBookDefinition, in books: [Book]) -> Book? {
        if let catalogID = definition.catalogID,
           let match = books.first(where: { $0.catalogID == catalogID }) {
            return match
        }
        let title = BookImporter.normalize(definition.title)
        let author = BookImporter.normalize(definition.author)
        return books.first { book in
            guard BookImporter.normalize(book.title) == title else { return false }
            let bookAuthor = BookImporter.normalize(book.author)
            return author.isEmpty || bookAuthor.isEmpty || bookAuthor == author
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `./scripts/run-one-test.sh 'TomeetTests/PathBookMatcherTests'`

Expected: PASS for all four tests.

- [ ] **Step 5: Implement `PathBookDetailView`**

Create `Tomeet/Tomeet/Views/Path/PathBookDetailView.swift`:

```swift
struct PathBookDetailView: View {
    let path: PathDefinition
    let pathBook: PathBookDefinition
    let enrollment: PathEnrollment?
}
```

Responsibilities:
- `@Environment(\.modelContext) private var context`
- `@Environment(BookOpening.self) private var bookOpening`
- `@Query private var books: [Book]`
- `@State private var showsImport = false`
- `@State private var saveFailed = false`
- `@State private var currentEnrollment: PathEnrollment?` seeded from `enrollment`.
- Resolve `matchedBook = PathBookMatcher.book(for: pathBook, in: books)`.
- Unlock state:
  ```swift
  private var schedule: PathSchedule {
      PathSchedule(
          bookCount: path.books.count,
          joinedAt: currentEnrollment?.joinedAt ?? .now
      )
  }
  private var bookIndex: Int { path.books.firstIndex { $0.key == pathBook.key } ?? 0 }
  private var isUnlocked: Bool {
      currentEnrollment != nil && schedule.isUnlocked(bookAt: bookIndex, now: .now)
  }
  private var isCompleted: Bool {
      currentEnrollment?.completedBookKeys.contains(pathBook.key) == true
  }
  ```
- Guide sections in `ScrollView`: title/author/role; "Why this book" (`whyNow`); "Before you read" (bulleted `preQuestions`); "Key chapters" (`keyChapters` joined with `" · "`); "After you read" (bulleted `postCheck`); "From the previous book" (`bridgeFromPrev` if non-nil); "Next" (`bridgeToNext` if non-nil).
- Actions:
  - If `matchedBook` exists: `Button("Open in Tomeet") { bookOpening.open(matchedBook, from: nil) }`.
  - Else: `Button("Import EPUB") { showsImport = true }` and `.bookImportPresentation(isPresented: $showsImport)`.
  - If joined and unlocked and not completed: `Button("Mark as read")` calling `try PathRepository(context:).markBookCompleted(pathBook.key, in: enrollment)`, then set `currentEnrollment = enrollment` and `saveFailed` on throw. (Mutating the model object updates the view; assigning the same reference triggers a redraw.)
  - If locked and joined: `Text("Unlocks \(schedule.unlockDate(forBookAt: bookIndex).formatted(date: .abbreviated, time: .omitted))")`.
  - If not joined: `Text("Join this path to track your progress.")`.
- Use `TPageHeader(pathBook.title, subtitle: pathBook.author)`, `.tText` roles, `Spacing`, `.tCard()`, `Theme`.
- Show `.alert("Couldn't save", isPresented: $saveFailed)`.

- [ ] **Step 6: Wire navigation from `PathDetailView`**

Replace the non-navigating row with:

```swift
NavigationLink {
    PathBookDetailView(path: path, pathBook: book, enrollment: currentEnrollment)
} label: {
    bookRow(book, index: index)
}
.buttonStyle(.plain)
```

`bookRow(_:index:)` already exists from Task 6; only change where it is rendered.

- [ ] **Step 7: Build and run the design guard**

Run: `./scripts/wt-build.sh`

Expected: exit 0.

Run: `./scripts/run-one-test.sh 'TomeetTests/DesignSystemGuardTests/viewsContainNoDesignSystemViolations'`

Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add Tomeet/Tomeet/Services/PathBookMatcher.swift Tomeet/Tomeet/Views/Path/PathBookDetailView.swift Tomeet/Tomeet/Views/Path/PathDetailView.swift Tomeet/TomeetTests/PathBookMatcherTests.swift
git commit -m "$(cat <<'EOF'
feat(path): add per-book guides and library matching

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 8: Note Aggregation Over Highlights and Reflections

**Files:**
- Modify: `Tomeet/Tomeet/Domain/Note.swift`
- Modify: `Tomeet/Tomeet/Data/ReadingRepository.swift`
- Test: `Tomeet/TomeetTests/NoteAggregatorTests.swift`

**Interfaces:**
- Consumes: `Highlight`, `Reflection`, `Book`, `PathDefinition`, `PathBookMatcher`, `BookImporter.normalize`.
- Produces:
  - `NoteEntry(id:bookID:bookTitle:pathBookKey:date:source:quote:thought:)`
  - `NoteBookGroup(id:bookTitle:entries:)`
  - `NoteAggregator.entries(highlights:reflections:books:) -> [NoteEntry]`
  - `NoteAggregator.filter(_:for:books:) -> [NoteEntry]`
  - `NoteAggregator.groupedByBook(_:) -> [NoteBookGroup]`
  - `ReadingRepository.notes() throws -> [NoteEntry]`

- [ ] **Step 1: Write the failing tests**

Create `Tomeet/TomeetTests/NoteAggregatorTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Tomeet

@Suite("Note aggregation")
@MainActor
struct NoteAggregatorTests {
    private func makeContext() throws -> ModelContext {
        try ModelContainerFactory.make(isStoredInMemoryOnly: true).mainContext
    }

    @Test func highlightsAndWrittenNotesBecomeEntriesAndRatingOnlyReflectionsAreSkipped() {
        let bookID = UUID()
        let book = Book(id: bookID, title: "Money", author: "Morgan", format: .epub)
        let highlight = Highlight(
            bookID: bookID,
            chapterIndex: 0,
            charOffset: 0,
            length: 5,
            text: "quote",
            note: "thought",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let ratingOnly = Reflection(
            date: Date(timeIntervalSince1970: 2_000),
            bookID: bookID,
            bookTitle: "Money",
            rating: 4,
            note: "   "
        )
        let written = Reflection(
            date: Date(timeIntervalSince1970: 3_000),
            bookID: bookID,
            bookTitle: "Money",
            rating: nil,
            note: "idea"
        )

        let entries = NoteAggregator.entries(
            highlights: [highlight],
            reflections: [ratingOnly, written],
            books: [book]
        )

        #expect(entries.count == 2)
        #expect(entries[0].source == .reflection)
        #expect(entries[0].thought == "idea")
        #expect(entries[1].source == .highlight)
        #expect(entries[1].quote == "quote")
        #expect(entries[1].thought == "thought")
    }

    @Test func externalPathNotesGroupOnceByPathBookKey() {
        let first = Reflection(
            date: Date(timeIntervalSince1970: 1_000),
            bookID: UUID(),
            bookTitle: "金钱心理学",
            rating: nil,
            note: "第一次粘贴",
            source: .wechat,
            pathBookKey: "finance-02-psychology"
        )
        let second = Reflection(
            date: Date(timeIntervalSince1970: 2_000),
            bookID: UUID(),
            bookTitle: "金钱心理学",
            rating: nil,
            note: "第二次粘贴",
            source: .wechat,
            pathBookKey: "finance-02-psychology"
        )

        let entries = NoteAggregator.entries(highlights: [], reflections: [first, second], books: [])
        let groups = NoteAggregator.groupedByBook(entries)

        #expect(groups.count == 1)
        #expect(groups[0].bookTitle == "金钱心理学")
        #expect(groups[0].entries.count == 2)
    }

    @Test func pathFilterMatchesPathKeyMatchedBookAndTitleFallback() throws {
        let path = PathFixture.path(bookCount: 2)
        let matchedBook = Book(title: "Book 1", author: "Author", format: .epub)
        let entries = [
            NoteEntry(
                id: "path",
                bookID: UUID(),
                bookTitle: "金钱心理学",
                pathBookKey: "book-2",
                date: .now,
                source: .wechat,
                quote: nil,
                thought: "from path key"
            ),
            NoteEntry(
                id: "matched",
                bookID: matchedBook.id,
                bookTitle: matchedBook.title,
                pathBookKey: nil,
                date: .now,
                source: .highlight,
                quote: "quote",
                thought: nil
            ),
            NoteEntry(
                id: "title",
                bookID: UUID(),
                bookTitle: "Book 2",
                pathBookKey: nil,
                date: .now,
                source: .reflection,
                quote: nil,
                thought: "title fallback"
            ),
            NoteEntry(
                id: "unrelated",
                bookID: UUID(),
                bookTitle: "Unrelated",
                pathBookKey: nil,
                date: .now,
                source: .reflection,
                quote: nil,
                thought: "not in path"
            ),
        ]

        let filtered = NoteAggregator.filter(entries, for: path, books: [matchedBook])

        #expect(Set(filtered.map(\.id)) == Set(["path", "matched", "title"]))
    }

    @Test func repositoryReturnsNotesNewestFirst() throws {
        let context = try makeContext()
        let book = Book(title: "Money", author: "Morgan", format: .epub)
        context.insert(book)
        context.insert(
            Highlight(
                bookID: book.id,
                chapterIndex: 0,
                charOffset: 0,
                length: 5,
                text: "older",
                createdAt: Date(timeIntervalSince1970: 1_000)
            )
        )
        context.insert(
            Reflection(
                date: Date(timeIntervalSince1970: 2_000),
                bookID: book.id,
                bookTitle: book.title,
                rating: nil,
                note: "newer"
            )
        )
        try context.save()

        let notes = try ReadingRepository(context: context).notes()

        #expect(notes.map(\.thought) == ["newer", nil])
        #expect(notes.map(\.quote) == [nil, "older"])
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `./scripts/run-one-test.sh 'TomeetTests/NoteAggregatorTests'`

Expected: compile failure, `cannot find 'NoteAggregator' in scope`.

- [ ] **Step 3: Implement note aggregation**

Append to `Tomeet/Tomeet/Domain/Note.swift`:

```swift
struct NoteEntry: Identifiable, Equatable, Sendable {
    let id: String
    let bookID: UUID
    let bookTitle: String
    let pathBookKey: String?
    let date: Date
    let source: NoteSource
    let quote: String?
    let thought: String?
}

struct NoteBookGroup: Identifiable, Equatable, Sendable {
    let id: String
    let bookTitle: String
    let entries: [NoteEntry]
}

enum NoteAggregator {
    static func entries(
        highlights: [Highlight],
        reflections: [Reflection],
        books: [Book]
    ) -> [NoteEntry] {
        let titles = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0.title) })
        let highlightEntries = highlights.map { highlight in
            NoteEntry(
                id: "highlight-\(highlight.id.uuidString)",
                bookID: highlight.bookID,
                bookTitle: titles[highlight.bookID] ?? "Unknown book",
                pathBookKey: nil,
                date: highlight.createdAt,
                source: .highlight,
                quote: highlight.text,
                thought: nilIfBlank(highlight.note)
            )
        }
        let reflectionEntries = reflections
            .filter { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { reflection in
                NoteEntry(
                    id: "reflection-\(reflection.id.uuidString)",
                    bookID: reflection.bookID,
                    bookTitle: reflection.bookTitle,
                    pathBookKey: reflection.pathBookKey,
                    date: reflection.date,
                    source: reflection.source,
                    quote: nil,
                    thought: reflection.note
                )
            }
        return (highlightEntries + reflectionEntries).sorted { $0.date > $1.date }
    }

    static func filter(_ entries: [NoteEntry], for path: PathDefinition, books: [Book]) -> [NoteEntry] {
        let pathKeys = Set(path.books.map(\.key))
        let matchedBookIDs = Set(
            path.books.compactMap { PathBookMatcher.book(for: $0, in: books)?.id }
        )
        let normalizedTitles = Set(path.books.map { BookImporter.normalize($0.title) })
        return entries.filter { entry in
            if let key = entry.pathBookKey {
                return pathKeys.contains(key)
            }
            if matchedBookIDs.contains(entry.bookID) {
                return true
            }
            return normalizedTitles.contains(BookImporter.normalize(entry.bookTitle))
        }
    }

    static func groupedByBook(_ entries: [NoteEntry]) -> [NoteBookGroup] {
        var order: [String] = []
        var grouped: [String: [NoteEntry]] = [:]
        for entry in entries {
            let key = entry.pathBookKey.map { "path:\($0)" } ?? "book:\(entry.bookID.uuidString)"
            if grouped[key] == nil {
                order.append(key)
            }
            grouped[key, default: []].append(entry)
        }
        return order.compactMap { key in
            guard let entries = grouped[key], let first = entries.first else { return nil }
            return NoteBookGroup(id: key, bookTitle: first.bookTitle, entries: entries)
        }
    }

    private static func nilIfBlank(_ value: String?) -> String? {
        guard let value,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}
```

- [ ] **Step 4: Add `ReadingRepository.notes()`**

In `Tomeet/Tomeet/Data/ReadingRepository.swift`, add:

```swift
    func notes() throws -> [NoteEntry] {
        let highlights = try context.fetch(
            FetchDescriptor<Highlight>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )
        let reflections = try context.fetch(
            FetchDescriptor<Reflection>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        )
        let books = try context.fetch(FetchDescriptor<Book>())
        return NoteAggregator.entries(highlights: highlights, reflections: reflections, books: books)
    }
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `./scripts/run-one-test.sh 'TomeetTests/NoteAggregatorTests'`

Expected: PASS for all four tests.

- [ ] **Step 6: Commit**

```bash
git add Tomeet/Tomeet/Domain/Note.swift Tomeet/Tomeet/Data/ReadingRepository.swift Tomeet/TomeetTests/NoteAggregatorTests.swift
git commit -m "$(cat <<'EOF'
feat(notes): aggregate highlights and reflections by book

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 9: Notes Screen and Path Filter Links

**Files:**
- Create: `Tomeet/Tomeet/Views/Path/NotesView.swift`
- Modify: `Tomeet/Tomeet/Views/Path/PathView.swift` (all-notes link)
- Modify: `Tomeet/Tomeet/Views/Path/PathDetailView.swift` (path-notes link)

**Interfaces:**
- Consumes: `ReadingRepository.notes()`, `NoteAggregator.filter`, `NoteAggregator.groupedByBook`, `NoteEntry`, `NoteBookGroup`, `PathDefinition`, `TEmptyState`, `TPageHeader`.
- Produces: `NotesView(path: PathDefinition?)`.

- [ ] **Step 1: Implement `NotesView`**

Create `Tomeet/Tomeet/Views/Path/NotesView.swift`:

```swift
struct NotesView: View {
    let path: PathDefinition?

    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @State private var groups: [NoteBookGroup] = []
    @State private var loadFailed = false
}
```

Responsibilities:
- Body: `ScrollView` with `TPageHeader(path == nil ? "Notes" : "Notes · \(path!.title)", subtitle: "Your own words, grouped by book.")`.
- If `groups.isEmpty`: `TEmptyState(illustration: "EmptyStateReading", title: "No notes yet", message: "Highlight a passage while reading, or write a reflection in Journal.")`.
- Else `ForEach(groups)` with a section card per book: book title as `.tText(.sectionTitle)`, then each entry:
  - source badge text `entry.source.displayName` as `.tText(.meta)`.
  - date `entry.date.formatted(date: .abbreviated, time: .omitted)`.
  - if `entry.quote`: `Text(entry.quote).tText(.body)` with a leading quotation mark or `Theme.inkSecondary`.
  - if `entry.thought`: `Text(entry.thought).tText(.secondary)`.
- `.task { load() }`, `.onChange(of: books.count) { load() }`.
- `private func load()`:
  ```swift
  do {
      let notes = try ReadingRepository(context: context).notes()
      let filtered = path.map { NoteAggregator.filter(notes, for: $0, books: books) } ?? notes
      groups = NoteAggregator.groupedByBook(filtered)
      loadFailed = false
  } catch {
      groups = []
      loadFailed = true
  }
  ```
- If `loadFailed`, show an alert or inline `.tText(.meta)` message; keep it simple with `.alert("Couldn't load notes", isPresented: $loadFailed) { Button("OK", role: .cancel) {} }`.
- Use `Spacing`, `Radius`, `.tCard()`, `.tText(...)` only; no numeric design values.

- [ ] **Step 2: Add the all-notes link in `PathView`**

At the bottom of the `ScrollView`:

```swift
NavigationLink("All notes") {
    NotesView(path: nil)
}
.tText(.button)
.padding(.horizontal, Spacing.md)
.padding(.bottom, Spacing.xl)
```

- [ ] **Step 3: Add the path-notes link in `PathDetailView`**

Below the week/progress header:

```swift
NavigationLink("Notes from this path") {
    NotesView(path: path)
}
.tText(.button)
```

- [ ] **Step 4: Build and run the design guard**

Run: `./scripts/wt-build.sh`

Expected: exit 0.

Run: `./scripts/run-one-test.sh 'TomeetTests/DesignSystemGuardTests/viewsContainNoDesignSystemViolations'`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Tomeet/Tomeet/Views/Path/NotesView.swift Tomeet/Tomeet/Views/Path/PathView.swift Tomeet/Tomeet/Views/Path/PathDetailView.swift
git commit -m "$(cat <<'EOF'
feat(notes): add notes screen with path filtering

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 10: WeChat Text Import

**Files:**
- Create: `Tomeet/Tomeet/Domain/WeChatNoteImporter.swift`
- Create: `Tomeet/Tomeet/Views/Path/WeChatImportView.swift`
- Modify: `Tomeet/Tomeet/Domain/Protocols.swift:3-9`
- Modify: `Tomeet/Tomeet/Data/ReadingRepository.swift` (persist source/path key)
- Modify: `Tomeet/Tomeet/Views/Path/NotesView.swift` (import entry)
- Test: `Tomeet/TomeetTests/WeChatNoteImporterTests.swift`
- Test: `Tomeet/TomeetTests/RepositoryTests.swift` (one persistence test)

**Interfaces:**
- Consumes: `NoteSource`, `PathDefinition`, `PathBookMatcher`, `ReflectionDraft`, `ReadingRepository`.
- Produces:
  - `WeChatNoteImporter.normalize(_ raw: String) -> String?`
  - `WeChatNoteImporter.targets(path: PathDefinition?, books: [Book]) -> [WeChatNoteTarget]`
  - `WeChatNoteTarget` with `.pathBook(key:title:)` / `.libraryBook(id:title:)`, `id`, `title`, `draft(note:date:) -> ReflectionDraft`
  - `ReflectionDraft.source`, `ReflectionDraft.pathBookKey`
  - `WeChatImportView(path:onSaved:)`

- [ ] **Step 1: Write the failing importer tests**

Create `Tomeet/TomeetTests/WeChatNoteImporterTests.swift`:

```swift
import Foundation
import Testing
@testable import Tomeet

@Suite("WeChat note importer")
struct WeChatNoteImporterTests {
    @Test func normalizeTrimsAndRejectsBlankText() {
        #expect(WeChatNoteImporter.normalize("  \n ") == nil)
        #expect(WeChatNoteImporter.normalize("  第一句\n\n\n第二句  ") == "第一句\n\n第二句")
        #expect(WeChatNoteImporter.normalize("a\r\nb\rc") == "a\nb\nc")
    }

    @Test func targetsPutPathBooksFirstAndDeDuplicateMatchedLibraryBooks() {
        let path = PathFixture.path(bookCount: 2)
        let matched = Book(title: "Book 1", author: "Author", format: .epub)
        let other = Book(title: "Other", author: "Someone", format: .epub)

        let targets = WeChatNoteImporter.targets(path: path, books: [matched, other])

        #expect(targets.count == 3)
        #expect(targets[0].title == "Book 1")
        #expect(targets[1].title == "Book 2")
        #expect(targets[2].title == "Other")
    }

    @Test func pathBookDraftCarriesKeyAndLibraryDraftDoesNot() {
        let date = Date(timeIntervalSince1970: 1_000)
        let pathDraft = WeChatNoteTarget
            .pathBook(key: "book-1", title: "Book 1")
            .draft(note: "idea", date: date)
        let libraryID = UUID()
        let libraryDraft = WeChatNoteTarget
            .libraryBook(id: libraryID, title: "Other")
            .draft(note: "idea", date: date)

        #expect(pathDraft.source == .wechat)
        #expect(pathDraft.pathBookKey == "book-1")
        #expect(pathDraft.bookTitle == "Book 1")
        #expect(libraryDraft.pathBookKey == nil)
        #expect(libraryDraft.bookID == libraryID)
    }

    @Test func targetsWithoutPathOnlyIncludeLibraryBooks() {
        let book = Book(title: "Other", author: "Someone", format: .epub)
        let targets = WeChatNoteImporter.targets(path: nil, books: [book])
        #expect(targets.count == 1)
        #expect(targets[0].title == "Other")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `./scripts/run-one-test.sh 'TomeetTests/WeChatNoteImporterTests/normalizeTrimsAndRejectsBlankText'`

Expected: compile failure, `cannot find 'WeChatNoteImporter' in scope`.

- [ ] **Step 3: Implement the importer and targets**

Create `Tomeet/Tomeet/Domain/WeChatNoteImporter.swift`:

```swift
import Foundation

enum WeChatNoteTarget: Hashable, Identifiable, Sendable {
    case pathBook(key: String, title: String)
    case libraryBook(id: UUID, title: String)

    var id: String {
        switch self {
        case let .pathBook(key, _): "path:\(key)"
        case let .libraryBook(id, _): "book:\(id.uuidString)"
        }
    }

    var title: String {
        switch self {
        case let .pathBook(_, title): title
        case let .libraryBook(_, title): title
        }
    }

    func draft(note: String, date: Date) -> ReflectionDraft {
        switch self {
        case let .pathBook(key, title):
            ReflectionDraft(
                bookID: UUID(),
                bookTitle: title,
                rating: nil,
                note: note,
                date: date,
                source: .wechat,
                pathBookKey: key
            )
        case let .libraryBook(id, title):
            ReflectionDraft(
                bookID: id,
                bookTitle: title,
                rating: nil,
                note: note,
                date: date,
                source: .wechat
            )
        }
    }
}

enum WeChatNoteImporter {
    static func normalize(_ raw: String) -> String? {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var collapsed: [String] = []
        for line in lines {
            if line.isEmpty, collapsed.last?.isEmpty == true {
                continue
            }
            collapsed.append(line)
        }
        let normalized = collapsed
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    static func targets(path: PathDefinition?, books: [Book]) -> [WeChatNoteTarget] {
        var targets: [WeChatNoteTarget] = []
        let matchedIDs = Set(
            path?.books.compactMap { PathBookMatcher.book(for: $0, in: books)?.id } ?? []
        )
        if let path {
            targets += path.books.map { .pathBook(key: $0.key, title: $0.title) }
        }
        targets += books
            .filter { !matchedIDs.contains($0.id) }
            .map { .libraryBook(id: $0.id, title: $0.title) }
        return targets
    }
}
```

- [ ] **Step 4: Extend `ReflectionDraft`**

In `Tomeet/Tomeet/Domain/Protocols.swift`, change `ReflectionDraft` to:

```swift
struct ReflectionDraft: Equatable, Sendable {
    var bookID: UUID
    var bookTitle: String
    var rating: Int?
    var note: String
    var date: Date
    var source: NoteSource = .reflection
    var pathBookKey: String? = nil
}
```

- [ ] **Step 5: Persist the new fields**

In `ReadingRepository.saveReflection`, include `source: draft.source` and `pathBookKey: draft.pathBookKey` in the `Reflection(...)` initializer. (The initializer already defaults them, so this is a two-argument addition.)

- [ ] **Step 6: Add the persistence test**

In `Tomeet/TomeetTests/RepositoryTests.swift`, add to `ReadingRepositoryTests`:

```swift
    @Test func wechatDraftKeepsSourceAndPathBookKey() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repo = ReadingRepository(context: context)
        let bookID = UUID()

        try repo.saveReflection(
            ReflectionDraft(
                bookID: bookID,
                bookTitle: "金钱心理学",
                rating: nil,
                note: "从微信读书粘过来",
                date: .now,
                source: .wechat,
                pathBookKey: "finance-02-psychology"
            )
        )

        let saved = try #require(try context.fetch(FetchDescriptor<Reflection>()).first)
        #expect(saved.source == .wechat)
        #expect(saved.pathBookKey == "finance-02-psychology")
    }
```

- [ ] **Step 7: Run importer and repository tests**

Run: `./scripts/run-one-test.sh 'TomeetTests/WeChatNoteImporterTests'`

Expected: PASS for all four tests.

Run: `./scripts/run-one-test.sh 'TomeetTests/ReadingRepositoryTests/wechatDraftKeepsSourceAndPathBookKey'`

Expected: PASS.

- [ ] **Step 8: Implement `WeChatImportView`**

Create `Tomeet/Tomeet/Views/Path/WeChatImportView.swift`:

```swift
struct WeChatImportView: View {
    let path: PathDefinition?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @State private var selectedTargetID: String?
    @State private var text = ""
    @State private var saveFailed = false
}
```

Responsibilities:
- Compute `targets = WeChatNoteImporter.targets(path: path, books: books)` in a computed property.
- `canSave`: a target is selected and `WeChatNoteImporter.normalize(text) != nil`.
- Body: `NavigationStack` wrapping a `ScrollView` with a `VStack` (do not use `Form`; it ignores the design tokens):
  - `Picker("Book", selection: $selectedTargetID)` over `targets` with `.tag(Optional(target.id))`, label `target.title`.
  - `TextEditor(text: $text)` with `.frame(minHeight: Spacing.hero)`; placeholder text `"Paste the note you copied from WeChat Reading."` shown when `text.isEmpty`.
  - If `targets.isEmpty`: `TEmptyState(illustration: "EmptyStateReading", title: "No books yet", message: "Join a path or import a book first.")`.
  - `.navigationTitle("Import from WeChat")`, toolbar Cancel (dismiss) and Save (disabled unless `canSave`).
- `.task { selectedTargetID = targets.first?.id }` so Save is reachable without touching the picker.
- Save:
  ```swift
  guard let selectedTargetID,
        let target = targets.first(where: { $0.id == selectedTargetID }),
        let normalized = WeChatNoteImporter.normalize(text) else { return }
  do {
      try ReadingRepository(context: context).saveReflection(target.draft(note: normalized, date: .now))
      onSaved()
      dismiss()
  } catch {
      saveFailed = true
  }
  ```
- `.alert("Couldn't save", isPresented: $saveFailed) { Button("OK", role: .cancel) {} }`.
- Use `.tText`, `Spacing`, `Theme`; no raw design numbers.

- [ ] **Step 9: Add the entry point in `NotesView`**

Add `@State private var showsImport = false` and a toolbar:

```swift
.toolbar {
    Button("Import from WeChat") { showsImport = true }
}
.sheet(isPresented: $showsImport) {
    WeChatImportView(path: path) { load() }
}
```

- [ ] **Step 10: Build and run the design guard**

Run: `./scripts/wt-build.sh`

Expected: exit 0.

Run: `./scripts/run-one-test.sh 'TomeetTests/DesignSystemGuardTests/viewsContainNoDesignSystemViolations'`

Expected: PASS.

- [ ] **Step 11: Commit**

```bash
git add Tomeet/Tomeet/Domain/WeChatNoteImporter.swift Tomeet/Tomeet/Views/Path/WeChatImportView.swift Tomeet/Tomeet/Views/Path/NotesView.swift Tomeet/Tomeet/Domain/Protocols.swift Tomeet/Tomeet/Data/ReadingRepository.swift Tomeet/TomeetTests/WeChatNoteImporterTests.swift Tomeet/TomeetTests/RepositoryTests.swift
git commit -m "$(cat <<'EOF'
feat(notes): import pasted WeChat notes into reflections

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 11: TestFlight Configuration

**Files:**
- Modify: `Tomeet/Tomeet/Info.plist`
- Create: `docs/handoff/testflight-checklist.md`

**Interfaces:**
- Consumes: existing app bundle; no code.
- Produces: correct `ITSAppUsesNonExemptEncryption = false`; an ops checklist for the 4-week free trial.

- [ ] **Step 1: Fix the encryption key**

In `Tomeet/Tomeet/Info.plist`, replace the misspelled key line (it currently uses a non-breaking hyphen):

```xml
	<key>App Uses Non‑Exempt Encryption</key>
```

with:

```xml
	<key>ITSAppUsesNonExemptEncryption</key>
```

Leave the value `<false/>` unchanged. Do not add any other key.

- [ ] **Step 2: Verify the plist**

Run: `plutil -extract ITSAppUsesNonExemptEncryption raw Tomeet/Tomeet/Info.plist`

Expected output: `false`

Run: `plutil -lint Tomeet/Tomeet/Info.plist`

Expected output: `Tomeet/Tomeet/Info.plist: OK`

- [ ] **Step 3: Write the TestFlight checklist**

Create `docs/handoff/testflight-checklist.md` with these sections (short bullets, no invented dates):

```markdown
# TestFlight Checklist — 4-Week Free Trial

## Before upload
- [ ] `./scripts/wt-build.sh` passes.
- [ ] `./scripts/wt-test.sh` passes.
- [ ] `Paths.json` decodes (`BundledPathContentTests`).
- [ ] Info.plist has `ITSAppUsesNonExemptEncryption = false`.
- [ ] Version and build number bumped in Xcode.

## Upload
- [ ] Archive with the `Tomeet` scheme, generic iOS device destination.
- [ ] Upload to App Store Connect.
- [ ] Add the 10–20 trial testers to an internal or external TestFlight group.
- [ ] Fill in Test Information: what the trial is, how to give feedback.

## Trial operation
- [ ] Tell testers the trial is free and every path is unlocked.
- [ ] Ask testers to join the Finance path on day one so the weekly unlock starts.
- [ ] Feedback channel: the agreed WeChat group; ask for one note per week.
- [ ] At the end of week 4, ask only: “Would you continue if this became paid?”
- [ ] Do not add IAP during the trial.

## Known limits
- No accounts: reinstalling loses notes and enrollment.
- WeChat Reading has no public API; notes are pasted manually.
- Only the Finance path is signed off; other directions are placeholders in the catalog structure.
```

- [ ] **Step 4: Commit**

```bash
git add Tomeet/Tomeet/Info.plist docs/handoff/testflight-checklist.md
git commit -m "$(cat <<'EOF'
chore(release): fix encryption plist key and add TestFlight checklist

Co-Authored-By: Claude Code <noreply@anthropic.com>
EOF
)"
```

---

## Task 12: End-to-End Verification

**Files:**
- No source changes expected.

**Interfaces:**
- Consumes: everything above.
- Produces: a passing build, all relevant tests, and a manual walkthrough of the MVP loop.

- [ ] **Step 1: Build**

Run: `./scripts/wt-build.sh`

Expected: exit 0, build succeeded.

- [ ] **Step 2: Run the targeted suites**

Run each, expecting PASS:

```bash
./scripts/run-one-test.sh 'TomeetTests/PathCatalogTests'
./scripts/run-one-test.sh 'TomeetTests/BundledPathContentTests'
./scripts/run-one-test.sh 'TomeetTests/MigrationTests'
./scripts/run-one-test.sh 'TomeetTests/PathScheduleTests'
./scripts/run-one-test.sh 'TomeetTests/PathRepositoryTests'
./scripts/run-one-test.sh 'TomeetTests/PathBookMatcherTests'
./scripts/run-one-test.sh 'TomeetTests/NoteAggregatorTests'
./scripts/run-one-test.sh 'TomeetTests/WeChatNoteImporterTests'
./scripts/run-one-test.sh 'TomeetTests/ReadingRepositoryTests'
./scripts/run-one-test.sh 'TomeetTests/DesignSystemGuardTests'
```

- [ ] **Step 3: Run the full suite once**

Run: `./scripts/wt-test.sh`

Expected: all tests pass. This is the only full run; do not repeat it while iterating.

- [ ] **Step 4: Manual walkthrough in the simulator**

Use Xcode's Run on the shared simulator only when no test run is active. Verify, in order:

1. The Paths tab opens and shows the Finance path and the trial badge.
2. Joining changes the status to `Week 1 of 4` and unlocks only the first book.
3. The first book guide shows why-now, pre-questions, key chapters, post-check, and bridge copy.
4. Importing an EPUB for a path book makes `Open in Tomeet` appear; opening it reaches the reader.
5. Highlighting text in the reader and writing a note produces two entries in Notes, grouped under the book.
6. `Mark as read` moves the path progress count.
7. Importing a WeChat note for a path book shows it once under that book; pasting a second note adds to the same group.
8. The Paths-filtered notes screen shows only notes from the path.
9. Airplane mode does not affect any of the above.

- [ ] **Step 5: Report**

Record the exact commands run and their results in the task close-out. If any check fails, fix it before claiming completion; do not mark the task done with a failing test.

---

## Self-Review Notes

- **Spec coverage:** §3 object model → Tasks 1/2/3/5; path version pinning → Tasks 3/5; weekly time unlock → Task 4; Path page and guide → Tasks 6/7; EPUB highlight note entry → existing reader + Task 8; WeChat text entry → Task 10; notes aggregation by book and path → Tasks 8/9; trial membership → Task 6 badge + Task 11; TestFlight → Task 11; multi-direction structure → Tasks 1/2/6; self-reported external completion → Task 7 "Mark as read"; V3 note source → Task 3; no accounts/cloud → Global Constraints.
- **Deferred by the spec, intentionally not built:** photo OCR and voice ASR (MVP uses only in-app highlights + pasted WeChat text), the Psychology path content, in-app feedback form (trial feedback is the WeChat group), paid IAP, path-completion ceremony.
- **Type consistency:** `PathBookDefinition.key` is the stable identity used by `PathEnrollment.completedBookKeys` and `NoteEntry.pathBookKey`; `PathDefinition.id` is the enrollment key; `NoteSource.wechat` is the only non-default source written in this plan.
- **Test gaps that are acceptable:** SwiftUI layout and navigation are covered by the design guard and the manual walkthrough, not unit tests; the WeChat paste size is unbounded but `TextEditor` scrolls and the note is stored as text, so no truncation rule is invented.