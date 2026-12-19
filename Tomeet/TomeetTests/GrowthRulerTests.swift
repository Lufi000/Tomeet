import CoreGraphics
import Foundation
import Testing
@testable import Tomeet

@Suite("Growth & Ruler")
struct GrowthRulerTests {

    // MARK: - 构造器

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400)
    }

    private func book(
        title: String = "书",
        pages: Int? = 300,
        progress: Double = 1,
        finishedDay: Int? = 1,
        rating: Int? = nil,
        reflection: Bool = false,
        engagementDay: Int? = nil,
        addedDay: Int = 1
    ) -> GrowthBookInput {
        GrowthBookInput(
            title: title,
            pageCount: pages,
            progress: progress,
            finishedDate: finishedDay.map(date),
            rating: rating,
            hasReflection: reflection,
            engagementDate: engagementDay.map(date),
            addedDate: date(addedDay)
        )
    }

    // MARK: - 高度

    @Test("厚度按页数换算并夹在 1.1–4.5 厘米")
    func thicknessClamps() {
        #expect(abs(ReadingMetrics.thicknessCM(for: book(pages: 300)) - 1.95) < 0.0001)
        #expect(ReadingMetrics.thicknessCM(for: book(pages: 10)) == 1.1)
        #expect(ReadingMetrics.thicknessCM(for: book(pages: 100_000)) == 4.5)
        #expect(ReadingMetrics.thicknessCM(for: book(pages: nil)) == 1.8)
    }

    @Test("只有读完的书贡献高度")
    func heightOnlyCountsFinished() {
        let finished = book(pages: 300)
        let reading = book(pages: 300, progress: 0.6, finishedDay: nil)

        #expect(ReadingMetrics.heightCM(for: finished) == ReadingMetrics.thicknessCM(for: finished))
        #expect(ReadingMetrics.heightCM(for: reading) == 0)
        #expect(abs(ReadingMetrics.totalHeightCM([finished, reading]) - 1.95) < 0.0001)
    }

    @Test("进度到 100% 即使没有完成日期也算读完")
    func progressHundredCountsAsFinished() {
        let book = book(progress: 1, finishedDay: nil)
        #expect(book.isFinished)
        #expect(ReadingMetrics.heightCM(for: book) == ReadingMetrics.thicknessCM(for: book))
    }

    // MARK: - 阈值与成就

    @Test("累计高度跨过 10 厘米时解锁瓢虫，日期取跨线的那一本")
    func heightThresholdCrossing() {
        let books = (1...6).map { (index: Int) in
            book(title: "第\(index)本", pages: 300, finishedDay: index)
        }
        let snapshot = GrowthEngine.snapshot(for: books)

        #expect(snapshot.totals.finishedBooks == 6)
        #expect(abs(snapshot.totals.heightCM - 11.7) < 0.0001)
        #expect(snapshot.unlocked.contains { $0.animal.id == "ant" })

        let ladybug = snapshot.unlocked.first { $0.animal.id == "ladybug" }
        #expect(ladybug != nil)
        // 5 本 = 9.75 厘米还没到 10；第 6 本才是跨线的那一本。
        #expect(ladybug?.unlockedDate == date(6))
    }

    @Test("读后感与评分各自驱动成就")
    func engagementAchievements() {
        let oneReflection = [book(reflection: true, engagementDay: 2)]
        #expect(GrowthEngine.snapshot(for: oneReflection).unlocked.contains { $0.animal.id == "bird" })

        let threeReflections = (1...3).map { index in
            book(reflection: true, engagementDay: index)
        }
        let reflectionSnapshot = GrowthEngine.snapshot(for: threeReflections)
        #expect(reflectionSnapshot.totals.reflections == 3)
        #expect(reflectionSnapshot.unlocked.contains { $0.animal.id == "fish" })

        let fiveRatings = (1...5).map { index in
            book(rating: 4, engagementDay: index)
        }
        #expect(GrowthEngine.snapshot(for: fiveRatings).unlocked.contains { $0.animal.id == "cat" })
    }

    @Test("同一份输入重复求值结果相同，动物不会重复解锁")
    func snapshotsAreIdempotent() {
        let books = (1...8).map { index in
            book(pages: 320, finishedDay: index, rating: 5, reflection: index <= 2, engagementDay: index)
        }
        let first = GrowthEngine.snapshot(for: books)
        let second = GrowthEngine.snapshot(for: books)

        #expect(first == second)
        #expect(Set(first.unlocked.map(\.animal.id)).count == first.unlocked.count)
    }

    @Test("下一目标是目录里第一个未解锁的动物")
    func nextGoalIsFirstLocked() {
        let snapshot = GrowthEngine.snapshot(for: [book()])

        #expect(snapshot.unlocked.map(\.animal.id) == ["ant"])
        #expect(snapshot.nextGoal?.animal.id == "ladybug")
        #expect(abs((snapshot.nextGoal?.progress ?? 0) - 0.195) < 0.0001)
        #expect(snapshot.nextGoal?.remainingText.contains("cm") == true)
    }

    @Test("空书架：高度为零、没有解锁、下一目标是蚂蚁")
    func emptyLibrary() {
        let snapshot = GrowthEngine.snapshot(for: [])

        #expect(snapshot.totals == GrowthTotals())
        #expect(snapshot.unlocked.isEmpty)
        #expect(snapshot.nextGoal?.animal.id == "ant")
        #expect(snapshot.recent.isEmpty)
    }

    @Test("超大页数与大量书籍不溢出")
    func hugeValues() {
        #expect(ReadingMetrics.thicknessCM(for: book(pages: 1_000_000)) == 4.5)

        let many = (1...2_000).map { index in
            book(pages: 1_000_000, finishedDay: index)
        }
        #expect(abs(ReadingMetrics.totalHeightCM(many) - 9_000) < 0.001)
        #expect(GrowthEngine.snapshot(for: many).totals.finishedBooks == 2_000)
    }

    // MARK: - 尺子

    @Test("尺子总宽与成长高度同源")
    func rulerWidthMatchesHeight() {
        let inputs = (1...4).map { (index: Int) in
            book(title: "第\(index)本", pages: 400, finishedDay: index)
        }
        let rulerBooks = inputs.map { input in
            RulerBook(
                title: input.title,
                thicknessCM: ReadingMetrics.thicknessCM(for: input),
                progress: 1,
                isFinished: true
            )
        }

        let expected = CGFloat(ReadingMetrics.totalHeightCM(inputs)) * RulerLayout.pointsPerCM
        let actual = RulerLayout.totalWidth(rulerBooks) - RulerLayout.leadingInset
        #expect(abs(actual - expected) < 0.5)

        let offsets = RulerLayout.offsets(rulerBooks)
        #expect(offsets == offsets.sorted())
        #expect(offsets.first == RulerLayout.leadingInset)
    }

    @Test("最薄的书脊仍满足 44pt 点击宽度")
    func rulerMinimumHitWidth() {
        let thinnest = RulerBook(
            title: "薄册子",
            thicknessCM: ReadingMetrics.minThicknessCM,
            progress: 1,
            isFinished: true
        )
        #expect(RulerLayout.spineWidth(thinnest) >= RulerLayout.minimumHitWidth)
        #expect(RulerLayout.minimumHitWidth == 44)
    }

    @Test("书脊有可朗读的标签")
    func rulerAccessibilityLabel() {
        let reading = RulerBook(
            title: "看不见的城市",
            thicknessCM: 2.2,
            progress: 0.62,
            isFinished: false
        )
        #expect(reading.accessibilityLabel.contains("看不见的城市"))
        #expect(reading.accessibilityLabel.contains("62%"))
        #expect(reading.accessibilityLabel.contains("centimeters"))

        let finished = RulerBook(title: "看不见的城市", thicknessCM: 2.2)
        #expect(finished.accessibilityLabel.contains("Finished"))
    }
}