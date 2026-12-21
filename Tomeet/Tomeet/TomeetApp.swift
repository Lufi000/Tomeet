import SwiftUI
import SwiftData
import Foundation

/// 临时启动诊断：写到 Caches/startup-trace.log，排查真机白屏停在哪一步。
func startupTrace(_ message: String) {
    #if DEBUG
    let url = URL.cachesDirectory.appending(path: "startup-trace.log")
    let line = "[\(Date())] \(message)\n"
    guard let data = line.data(using: .utf8) else { return }
    if FileManager.default.fileExists(atPath: url.path) {
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        }
    } else {
        try? data.write(to: url)
    }
    #endif
}

@main
struct TomeetApp: App {
    let modelContainer: ModelContainer
    let audioPlayer: AudioPlayerService
    let readingTracker: ReadingTimeTracker

    init() {
        startupTrace("TomeetApp.init begin argv=\(ProcessInfo.processInfo.arguments)")
        do {
            modelContainer = try ModelContainerFactory.make(isStoredInMemoryOnly: false)
            startupTrace("ModelContainer ready")
            // 先清理旧 catalog/导入后书源已丢失的书籍，再 seed，避免残留空记录挡住新书写入。
            try SeedData.cleanupStaleBooks(in: modelContainer.mainContext)
            startupTrace("cleanupStaleBooks done")
            // 首次启动幂等写入 seed（mvp.md §0.1 / §2.3）
            try SeedData.seedIfNeeded(in: modelContainer.mainContext)
            startupTrace("seedIfNeeded done")
            WidgetNoteMirror.syncIfPersistent(in: modelContainer.mainContext)
        } catch {
            startupTrace("container/seed failed: \(error)")
            fatalError("Could not create ModelContainer: \(error)")
        }
        readingTracker = ReadingTimeTracker()
        // 听书播放服务：AVPlayer + 系统音频胶水，经 environment 注入全局可用
        audioPlayer = AudioPlayerService(
            player: AVPlayerAudioPlayer(),
            nowPlaying: SystemAudioController(),
            readingTracker: readingTracker,
            modelContext: modelContainer.mainContext
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                #if DEBUG
                .overlay {
                    if WidgetSnapshotSupport.isRequested {
                        WidgetSnapshotHost()
                    }
                }
                #endif
        }
        .modelContainer(modelContainer)
        .environment(audioPlayer)
        .environment(readingTracker)
    }
}
