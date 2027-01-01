import SwiftData
import SwiftUI

struct RootView: View {
    private enum RootTab: Hashable { case home, note, discover }

    @Environment(AudioPlayerService.self) private var audioPlayer
    @Environment(\.modelContext) private var modelContext
    @State private var selectedTab: RootTab = .home
    @State private var showLibrary = false
    @State private var showNowPlaying = false
    @State private var showSettings = false
    @State private var settingsRoute: SettingsRoute?
    @State private var bookOpening = BookOpening()

    var body: some View {
        // 三个主标签：读（Home）、看笔记（Note）、找下一本（Discover）。
        // 书架、成长、阅读统计、AI 设置全部收进 Settings。
        TabView(selection: $selectedTab) {
            HomeView(
                onOpenLibrary: { showLibrary = true },
                onOpenSettings: {
                    settingsRoute = nil
                    showSettings = true
                }
            )
            .onAppear { startupTrace("HomeView appeared") }
            .tabItem { Label("Home", systemImage: "book.closed.fill") }
            .tag(RootTab.home)

            NoteView()
                .onAppear { startupTrace("NoteView appeared") }
                .tabItem { Label("Note", systemImage: "note.text") }
                .tag(RootTab.note)

            DiscoverView()
                .onAppear { startupTrace("DiscoverView appeared") }
                .tabItem { Label("Discover", systemImage: "sparkles") }
                .tag(RootTab.discover)
        }
        // 打开一本书的动效要盖住整个界面（包括标签栏），所以呈现层挂在最外层。
        .environment(bookOpening)
        // 听书迷你条：safeAreaInset 钉在标签栏上方
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NowPlayingBar(onExpand: { showNowPlaying = true })
        }
        // 书架。`bookOpening` 要显式再注入一次 —— sheet 的内容是新的呈现树。
        .sheet(isPresented: $showLibrary) {
            NavigationStack {
                LibraryView(onClose: { showLibrary = false }) { book in
                    showLibrary = false
                    bookOpening.open(book, from: nil)
                }
            }
            .environment(bookOpening)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(initialRoute: settingsRoute) { book in
                showSettings = false
                bookOpening.open(book, from: nil)
            }
            .environment(bookOpening)
        }
        .animation(.easeInOut(duration: 0.25), value: audioPlayer.isNowPlayingBarVisible)
        .fullScreenCover(isPresented: $showNowPlaying) {
            if let book = audioPlayer.currentBook {
                ListenPlayerView(book: book)
            }
        }
        .onAppear {
            startupTrace("RootView onAppear")
            #if DEBUG
            // 录屏验证时直接拉起书架 —— 那些钩子都长在 LibraryView 上，
            // 不先把它打开，钩子根本不会跑。
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--ui-snapshot-peek")
                || args.contains("--ui-snapshot-open")
                || args.contains("--ui-snapshot-library")
                || args.contains("--ui-snapshot-search")
                || args.contains("--ui-snapshot-import") {
                showLibrary = true
            }
            if args.contains("--ui-snapshot-note") {
                selectedTab = .note
            } else if args.contains("--ui-snapshot-discover") {
                selectedTab = .discover
            }
            if args.contains("--ui-snapshot-settings") {
                showSettings = true
            }
            if let route = snapshotSettingsRoute(in: args) {
                settingsRoute = route
                showSettings = true
            }
            #endif
        }
        .tint(Theme.accent)
        .onOpenURL { open(url: $0) }
        .overlay {
            if let request = bookOpening.request {
                BookOpenTransition(request: request) { bookOpening.finish() }
            }
        }
    }

    /// 小组件卡片点击：`tomeet://note?kind=...&id=...`。
    /// 高亮定位到对应章节偏移后打开原书；读后感打开原书（无锚点）；找不到时退回 Note 页。
    private func open(url: URL) {
        switch WidgetNoteRouter.destination(for: url, in: modelContext) {
        case .none:
            return
        case .noteTab:
            showLibrary = false
            showSettings = false
            showNowPlaying = false
            selectedTab = .note
        case .openBook(let bookID, let location):
            let id = bookID
            let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
            guard let book = try? modelContext.fetch(descriptor).first else {
                selectedTab = .note
                return
            }
            if let location {
                book.currentLocation = location.encoded
                try? modelContext.save()
            }
            showLibrary = false
            showSettings = false
            showNowPlaying = false
            // 已有阅读器盖在最上层时先拆再开，让新的 ReaderViewModel 读到刚写入的位置。
            if bookOpening.request != nil {
                bookOpening.finish()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    bookOpening.open(book, from: nil)
                }
            } else {
                bookOpening.open(book, from: nil)
            }
        }
    }

    #if DEBUG
    /// 仅供截图验证：直接打开设置里的某个二级页面。
    private func snapshotSettingsRoute(in args: [String]) -> SettingsRoute? {
        let routes: [(String, SettingsRoute)] = [
            ("--ui-snapshot-growth", .growth),
            ("--ui-snapshot-ruler", .ruler),
            ("--ui-snapshot-stats", .stats),
            ("--ui-snapshot-providers", .providers),
            ("--ui-snapshot-ask", .askAI),
        ]
        return routes.first { args.contains($0.0) }?.1
    }
    #endif
}
