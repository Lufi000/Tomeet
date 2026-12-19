# Architecture — Reading App Refactor (2026-12-19)

## Assumptions (resolved without asking, per the headless brief)

1. **Feature numbering** follows brief §3: 1 = library shelf filter, 2 = AI ask with a
   user-provided provider, 3 = discovery/recommendations, 4 = journal, 5 = growth/animal unlock,
   6 = ruler.
2. **Reference screenshots do not show animals or a ruler.** `refer/ios_apps/books/*.PNG` are a
   dark, generic reader (library grid, home, reader menus). Animal and ruler visuals therefore
   follow the brief's written mechanics, rendered with SF Symbols and the existing type/color
   tokens. No new raster assets were introduced.
3. **No `Book` schema change.** All new persistence is additive (new models only). This keeps the
   V1→V2 migration genuinely lightweight and makes the migration test meaningful: a V1 store on
   disk is opened by a V2 container with no property mapping.
4. **The tab bar returns.** Four peer destinations need a tab bar (`tab-bars.md`), so `RootView`
   gains a 4-tab `TabView`; Library remains a sheet from Home. This reverses the 2026-12-08
   "single screen, no tab bar" commit. Reverting is one file.
5. **Feature code lives under `Views/<Feature>/`**, not a new top-level `Features/`, so the
   existing `DesignSystemGuardTests` (root = `Tomeet/Tomeet/Views`) keeps scanning every new
   screen with no change to its exemptions. Pure logic lives in `Domain/`.
6. **AI provider = OpenAI-compatible chat-completions API.** The settings screen accepts a base
   URL, model name, and key. The built-in DeepSeek-via-BFF path stays the default and untouched.
7. **Growth height is derived, never stored.** `ReadingMetrics` computes it from reading records,
   so the ruler and the growth screen can never disagree.
8. **Reading time comes from `ReadingRecord`.** The existing `DailyReading` model is left intact
   and untouched; both flush paths (`ReaderView.flushReadingTime` and
   `AudioPlayerService.flushListeningTime`) write the same session into `ReadingRecord` and
   `DailyReading`. The journal/growth/ruler read the new table; `DailyReading` continues to feed
   the existing home goal ring.

## Top 3 risks

1. **SwiftData migration on a real user store.** A lightweight migration that compiles can still
   fail on an installed store if any model changed implicitly. Mitigated by not touching `Book`
   et al., by a test that opens a real V1 store with V2, and by keeping `ModelContainerFactory`'s
   existing `make(isStoredInMemoryOnly:)` signature.
2. **Replacing the root view breaks the DEBUG snapshot hooks** used by the animation-verification
   workflow. Mitigated by keeping `--ui-snapshot-*` handling in `RootView` and defaulting the tab
   selection to Home.
3. **A user-entered provider key is a new secret surface.** Mitigated by Keychain-only storage, a
   Keychain-account id in SwiftData, no logging of headers/bodies, and clearing the key on delete.

## Module boundaries

| Layer | Path | May depend on | Must not depend on |
| --- | --- | --- | --- |
| Domain | `Tomeet/Tomeet/Domain/` | Foundation, CoreGraphics | SwiftUI, SwiftData, UIKit |
| Data | `Tomeet/Tomeet/Data/` (+ `Models/`) | Domain, SwiftData, Foundation, Security | Views |
| Services | `Tomeet/Tomeet/Services/` | Domain, Foundation | Views (except injected UI-agnostic types) |
| Features | `Tomeet/Tomeet/Views/<Feature>/` | Domain, Data repositories, Theme | other Features |
| Design system | `Tomeet/Tomeet/Theme/` | SwiftUI | Domain, Data |

Dependency direction is one-way: **Views → Data → Domain**, and **Views → Domain** for pure
calculation. Domain has no upward imports; this is what lets the ruler and growth share
`ReadingMetrics` without either owning it.

```
Views (Home, Discover, Growth, Journal, Ruler, Settings, Reader…)
   │            │
   │            └──────────────► Domain (pure values + engines)
   ▼
Data (SwiftData models, repositories, Keychain, migration)
   │
   ▼
Domain
```

## Domain models

All in `Domain/`, `Sendable` value types where possible.

```swift
// ReadingMetrics.swift
struct ReadingStatistics: Equatable, Sendable {
    var totalSeconds: Int
    var todaySeconds: Int
    var streakDays: Int
    var booksStarted: Int
    var booksFinished: Int
    var booksInLibrary: Int = 0
    var dailySeconds: [Date: Int]        // start-of-day keys
    func seconds(from start: Date, to end: Date) -> Int   // half-open range
}

struct ReadingMetrics {
    static let minimumHeight: CGFloat = 24
    static let maximumHeight: CGFloat = 220
    /// Square-root scaling: the first hour is visible, the 100th hour doesn't dwarf the shelf.
    static func height(forSeconds seconds: Int, among all: [Int]) -> CGFloat
    static func height(for book: BookReadingTotal, among all: [BookReadingTotal]) -> CGFloat
}

struct BookReadingTotal: Identifiable, Equatable, Sendable {
    let id: UUID            // Book.id
    let title: String
    let author: String
    let seconds: Int
}

// Growth.swift
enum Animal: String, CaseIterable, Identifiable, Sendable {
    case sprout, snail, fox, owl, whale, elephant
    var displayName: String
    var symbolName: String
    var requiredMinutes: Int
    var summary: String
}

struct Achievement: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
    let symbolName: String
}

struct GrowthProfile: Equatable, Sendable {
    let totalMinutes: Int
    let booksFinished: Int
    let current: Animal?
    let next: Animal?
    let progressToNext: Double      // 0...1
    let achievements: [Achievement]
}

// Discovery.swift
struct DiscoveryPreference: Equatable, Sendable {
    var themes: Set<String>
    var includePublicDomain: Bool
    var includeUploads: Bool
    var maxMinutes: Int?            // nil = any
    var query: String
}

struct Recommendation: Identifiable, Equatable, Sendable {
    let bookID: UUID
    let reason: String
}

enum RecommendationEngine {
    static func recommend(candidates: [DiscoverableBook],
                          preference: DiscoveryPreference,
                          readTitles: [String],
                          limit: Int) -> [Recommendation]
}

// LLMProvider.swift
enum LLMProviderKind: String, Codable, Sendable { case builtIn, openAICompatible }

struct LLMProviderConfig: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var kind: LLMProviderKind
    var baseURL: String
    var model: String
    var keychainAccount: String     // never the key itself
}
```

Achievements are computed, not stored: `AchievementCatalog.all` plus a `GrowthProfile` evaluator.
Only animal unlocks are persisted (`AchievementUnlock`) so the unlock moment can fire once.

## Domain protocols

```swift
protocol ReadingHistoryProviding {
    func statistics(now: Date) throws -> ReadingStatistics
    func bookTotals() throws -> [BookReadingTotal]
    func reflections(limit: Int?) throws -> [ReflectionEntry]
    func saveReflection(_ draft: ReflectionDraft) throws
}

protocol ProviderConfiguring {
    func providers() throws -> [LLMProviderConfig]
    func saveProvider(_ config: LLMProviderConfig) throws
    func deleteProvider(id: UUID) throws
}

protocol SecretStoring {                 // Keychain
    func setSecret(_ secret: String, account: String) throws
    func secret(account: String) throws -> String?
    func deleteSecret(account: String) throws
}
```

`Data/` supplies `ReadingRepository`, `GrowthRepository`, `ProviderRepository`,
`KeychainStore`. Tests can substitute in-memory fakes for the pure engines; the repositories are
thin enough to test against an in-memory container.

## Data and migration

Current store: `Schema([Book, ReaderSettings, DailyReading, Bookmark, Highlight])`.

New models (all additive):

| Model | Fields | Purpose |
| --- | --- | --- |
| `ReadingRecord` | `id, date, seconds, bookID, bookTitle` | per-session reading time; journal + growth + ruler |
| `Reflection` | `id, date, bookID, rating (Int?), note` | journal entries |
| `UserLLMProvider` | `id, name, kindRaw, baseURL, model, keychainAccount, createdAt` | provider config; **no key** |
| `DiscoveryPreferenceRecord` | `id, themes [String], includePublicDomain, includeUploads, maxMinutes` | persisted filters |
| `AchievementUnlock` | `id, achievementID, unlockedAt, seenAt` | one-time unlock moment |

Versioned schema:

```swift
enum TomeetSchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Book.self, ReaderSettings.self, DailyReading.self, Bookmark.self, Highlight.self]
    }
}

enum TomeetSchemaV2: VersionedSchema {
    static var versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        TomeetSchemaV1.models + [ReadingRecord.self, Reflection.self,
                                 UserLLMProvider.self, DiscoveryPreferenceRecord.self,
                                 AchievementUnlock.self]
    }
}

enum TomeetMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [TomeetSchemaV1.self, TomeetSchemaV2.self] }
    static var stages: [MigrationStage] { [.lightweight(fromVersion: TomeetSchemaV1.self,
                                                        toVersion: TomeetSchemaV2.self)] }
}
```

`ModelContainerFactory.make(isStoredInMemoryOnly:)` keeps its signature and passes the migration
plan; a `make(at: URL)` overload is added for the migration test.

Migration test (`TomeetTests/MigrationTests.swift`): write a V1 container to a temp file, insert a
`Book`, a `DailyReading` and a `Highlight`, release it; reopen the same URL through the V2 factory;
assert the book's fields, the daily record and the highlight survive, then insert a
`ReadingRecord` and a `Reflection` and fetch them back.

## Six features → modules

| # | Feature | UI | Logic | Persistence |
| --- | --- | --- | --- | --- |
| 1 | Library shelf filter (public domain / uploads) | `Views/Library/LibraryView.swift` (existing, modified) | `Domain/ShelfFilter.swift` | none (derived from `Book.sourceFileName` / `catalogID`) |
| 2 | AI ask with user provider | `Views/Settings/ProviderSettingsView.swift`, `Views/AI/*` (existing, injected) | `Domain/LLMProvider.swift`, `Domain/PromptAssembly.swift` | `UserLLMProvider` + Keychain |
| 3 | Discovery | `Views/Discover/DiscoverView.swift` | `Domain/Discovery.swift` (`RecommendationEngine`) | `DiscoveryPreferenceRecord` |
| 4 | Journal | `Views/Journal/JournalView.swift` (sheet in same file) | `Domain/ReadingMetrics`, `Domain/Protocols` | `ReadingRecord`, `Reflection` |
| 5 | Growth | `Views/Growth/GrowthView.swift` | `Domain/GrowthProfile` | `AchievementUnlock` |
| 6 | Ruler | `Views/Ruler/ReadingRulerView.swift` | `Domain/ReadingMetrics` (shared with 5) | none |

The ruler is reachable from Growth, not a fifth tab: it is a lens on the same data, and the brief
lists it as a view of growth rather than a peer destination.