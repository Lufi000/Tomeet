import SwiftUI
import UIKit

/// Ask AI 回复的轻量 Markdown 分块解析。
///
/// 只负责把模型最常输出的结构拆出来（代码块、标题、列表、引用、表格、分隔线、段落），
/// 行内粗体/斜体/链接/行内代码交给系统 `AttributedString`。流式输出时未闭合的代码围栏
/// 也会按代码块渲染，不会把半截代码闪回成段落。
enum AskAIMarkdown {
    struct ListItem: Equatable {
        let marker: String
        let text: String
        let level: Int
    }

    enum Block: Equatable {
        case paragraph(String)
        case heading(String)
        case code(language: String?, code: String)
        case list(ordered: Bool, items: [ListItem])
        case quote(String)
        case table(headers: [String], rows: [[String]])
        case divider
    }

    static func parse(_ source: String) -> [Block] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [Block] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            if let fence = openingFence(trimmed) {
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if isClosingFence(candidate, fence: fence) {
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                while codeLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                    codeLines.removeLast()
                }
                blocks.append(.code(language: fence.language, code: codeLines.joined(separator: "\n")))
                continue
            }

            if let text = headingText(trimmed) {
                blocks.append(.heading(text))
                index += 1
                continue
            }

            if isDivider(trimmed) {
                blocks.append(.divider)
                index += 1
                continue
            }

            if isTableStart(lines, at: index) {
                blocks.append(parseTable(lines, at: &index))
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = candidate.dropFirst()
                    if content.first == " " { content = content.dropFirst() }
                    quoteLines.append(String(content))
                    index += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                continue
            }

            if let firstMarker = listMarker(from: line) {
                var ordered = firstMarker.ordered
                var items: [ListItem] = []
                while index < lines.count {
                    let candidate = lines[index]
                    let trimmedCandidate = candidate.trimmingCharacters(in: .whitespaces)
                    if trimmedCandidate.isEmpty { break }
                    if let marker = listMarker(from: candidate), marker.ordered == ordered {
                        items.append(ListItem(marker: marker.marker, text: marker.text, level: marker.level))
                        index += 1
                        continue
                    }
                    if !items.isEmpty, !startsBlock(lines, at: index) {
                        let last = items.removeLast()
                        items.append(ListItem(
                            marker: last.marker,
                            text: last.text + "\n" + trimmedCandidate,
                            level: last.level
                        ))
                        index += 1
                        continue
                    }
                    break
                }
                if items.isEmpty {
                    ordered = firstMarker.ordered
                    items.append(ListItem(marker: firstMarker.marker, text: firstMarker.text, level: firstMarker.level))
                    index += 1
                }
                blocks.append(.list(ordered: ordered, items: items))
                continue
            }

            var paragraphLines: [String] = []
            let start = index
            while index < lines.count {
                let candidate = lines[index]
                if candidate.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if index != start, startsBlock(lines, at: index) { break }
                paragraphLines.append(candidate)
                index += 1
            }
            let paragraph = paragraphLines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph))
            } else {
                index += 1
            }
        }

        return blocks
    }

    /// 行内 Markdown（保留换行），解析失败时回退纯文本。
    static func inline(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
    }

    /// 停止 / 断开时模型可能停在半个 Markdown 标记上（例如最后一行只剩 `###` 或 `**`）。
    /// 去掉末尾纯标记行，避免半截回复把原始语法直接暴露给读者。
    static func trimIncompleteTrailingMarkup(_ source: String) -> String {
        var lines = source.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        while let last = lines.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, isMarkupOnlyLine(trimmed) else { break }
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isMarkupOnlyLine(_ line: String) -> Bool {
        let markers: Set<Character> = ["#", "*", "-", "_", ">", "`", "~", "|", ":"]
        return line.allSatisfy { markers.contains($0) }
    }

    // MARK: - 代码围栏

    private struct Fence {
        let character: Character
        let length: Int
        let language: String?
    }

    private static func openingFence(_ trimmed: String) -> Fence? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for character in trimmed {
            guard character == first else { break }
            count += 1
        }
        guard count >= 3 else { return nil }
        let info = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        let language = info.split(whereSeparator: { $0.isWhitespace }).first.map { String($0) }
        return Fence(character: first, length: count, language: language?.isEmpty == true ? nil : language)
    }

    private static func isClosingFence(_ trimmed: String, fence: Fence) -> Bool {
        guard trimmed.first == fence.character else { return false }
        var count = 0
        for character in trimmed {
            guard character == fence.character else { break }
            count += 1
        }
        guard count >= fence.length else { return false }
        return String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: - 结构行

    private static func headingText(_ trimmed: String) -> String? {
        guard trimmed.first == "#" else { return nil }
        var count = 0
        for character in trimmed {
            guard character == "#" else { break }
            count += 1
        }
        guard (1...6).contains(count) else { return nil }
        let rest = trimmed.dropFirst(count)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let text = String(rest).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first,
              first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    // MARK: - 列表

    private struct Marker {
        let ordered: Bool
        let marker: String
        let text: String
        let level: Int
    }

    private static func listMarker(from line: String) -> Marker? {
        let leading = line.prefix { $0 == " " || $0 == "\t" }
        let indent = leading.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let content = line.dropFirst(leading.count)
        guard let first = content.first else { return nil }

        if first == "-" || first == "*" || first == "+" {
            let after = content.dropFirst()
            guard let space = after.first, space == " " || space == "\t" else { return nil }
            let text = String(after.dropFirst()).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return Marker(ordered: false, marker: "•", text: text, level: min(indent / 2, 2))
        }

        var digitEnd = content.startIndex
        while digitEnd < content.endIndex, content[digitEnd].isNumber {
            digitEnd = content.index(after: digitEnd)
        }
        guard digitEnd > content.startIndex, digitEnd < content.endIndex else { return nil }
        let punctuation = content[digitEnd]
        guard punctuation == "." || punctuation == ")" else { return nil }
        let afterPunctuation = content.index(after: digitEnd)
        guard afterPunctuation < content.endIndex else { return nil }
        let space = content[afterPunctuation]
        guard space == " " || space == "\t" else { return nil }
        let text = String(content[content.index(after: afterPunctuation)...])
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let marker = String(content[content.startIndex...digitEnd])
        return Marker(ordered: true, marker: marker, text: text, level: min(indent / 2, 2))
    }

    // MARK: - 表格

    private static let escapedPipe: Character = "\u{1}"

    private static func isTableStart(_ lines: [String], at index: Int) -> Bool {
        guard index + 1 < lines.count else { return false }
        let headerLine = lines[index].trimmingCharacters(in: .whitespaces)
        let separatorLine = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard headerLine.contains("|"), separatorLine.contains("-") else { return false }
        let headers = tableCells(headerLine)
        let separator = tableCells(separatorLine)
        guard !headers.isEmpty, headers.count == separator.count else { return false }
        return separator.allSatisfy(isTableSeparatorCell)
    }

    private static func isTableSeparatorCell(_ cell: String) -> Bool {
        var value = cell.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix(":") { value.removeFirst() }
        if value.hasSuffix(":") { value.removeLast() }
        guard value.count >= 2 else { return false }
        return value.allSatisfy { $0 == "-" }
    }

    private static func tableCells(_ line: String) -> [String] {
        var value = line.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\|", with: String(escapedPipe))
        if value.hasPrefix("|") { value.removeFirst() }
        if value.hasSuffix("|") { value.removeLast() }
        return value.split(separator: "|", omittingEmptySubsequences: false).map { cell in
            String(cell)
                .replacingOccurrences(of: String(escapedPipe), with: "|")
                .trimmingCharacters(in: .whitespaces)
        }
    }

    private static func parseTable(_ lines: [String], at index: inout Int) -> Block {
        let headers = tableCells(lines[index])
        var rows: [[String]] = []
        index += 2
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.contains("|"), openingFence(line) == nil else { break }
            let cells = tableCells(line)
            if cells.count >= headers.count {
                rows.append(Array(cells.prefix(headers.count)))
            } else {
                rows.append(cells + Array(repeating: "", count: headers.count - cells.count))
            }
            index += 1
        }
        return .table(headers: headers, rows: rows)
    }

    private static func startsBlock(_ lines: [String], at index: Int) -> Bool {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if openingFence(trimmed) != nil { return true }
        if headingText(trimmed) != nil { return true }
        if isDivider(trimmed) { return true }
        if trimmed.hasPrefix(">") { return true }
        if listMarker(from: line) != nil { return true }
        return isTableStart(lines, at: index)
    }
}

// MARK: - Rendering

struct AskAIMarkdownView: View {
    let markdown: String
    var textColor: Color = Theme.ink

    init(markdown: String, textColor: Color = Theme.ink) {
        self.markdown = markdown
        self.textColor = textColor
    }

    private var blocks: [AskAIMarkdown.Block] {
        AskAIMarkdown.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(blocks.indices, id: \.self) { index in
                blockView(blocks[index])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(Theme.accent)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: AskAIMarkdown.Block) -> some View {
        switch block {
        case .paragraph(let text):
            inlineText(text)
                .tText(.body, color: textColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .heading(let text):
            inlineText(text)
                .tText(.cellTitle, color: textColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .code(let language, let code):
            AskAICodeBlockView(language: language, code: code)
        case .list(_, let items):
            AskAIListBlockView(items: items, textColor: textColor)
        case .quote(let text):
            inlineText(text)
                .tText(.body, color: Theme.inkSecondary)
                .padding(.leading, Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.separator)
                        .frame(width: Spacing.halfStep)
                }
        case .table(let headers, let rows):
            AskAITableBlockView(headers: headers, rows: rows)
        case .divider:
            Divider()
        }
    }

    private func inlineText(_ source: String) -> Text {
        Text(AskAIMarkdown.inline(source))
    }
}

extension AskAIMarkdownView: Equatable {
    /// 用 `.equatable()` 包一层：流式输出时只有正在增长的那条回复重解析，
    /// 历史消息的 Markdown 分块与排版结果直接复用。
    static func == (lhs: AskAIMarkdownView, rhs: AskAIMarkdownView) -> Bool {
        lhs.markdown == rhs.markdown && lhs.textColor == rhs.textColor
    }
}

private struct AskAIListBlockView: View {
    let items: [AskAIMarkdown.ListItem]
    let textColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(items.indices, id: \.self) { index in
                row(items[index])
            }
        }
    }

    private func row(_ item: AskAIMarkdown.ListItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text(item.marker)
                .tText(.body, color: Theme.inkSecondary)
                .monospacedDigit()
            Text(AskAIMarkdown.inline(item.text))
                .tText(.body, color: textColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, leadingPadding(for: item.level))
    }

    private func leadingPadding(for level: Int) -> CGFloat {
        switch level {
        case 0: return 0
        case 1: return Spacing.sm
        default: return Spacing.md
        }
    }
}

private struct AskAITableBlockView: View {
    let headers: [String]
    let rows: [[String]]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var overflows = false

    /// ≤3 列且非超大字号时按容器宽度均分，不横向滚动；列多或辅助字号时改为定宽横向滚动。
    private var usesHorizontalScroll: Bool {
        headers.count > 3 || dynamicTypeSize.isAccessibilitySize
    }

    private var fixedColumnWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? Spacing.hero * 3 : Spacing.hero * 2
    }

    var body: some View {
        if usesHorizontalScroll {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    row(headers, isHeader: true, rowIndex: nil, columnWidth: fixedColumnWidth)
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        row(rows[rowIndex], isHeader: false, rowIndex: rowIndex, columnWidth: fixedColumnWidth)
                    }
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.width > geometry.containerSize.width + 1
            } action: { _, newValue in
                overflows = newValue
            }
            .overlay(alignment: .trailing) {
                if overflows {
                    LinearGradient(
                        colors: [Theme.card.opacity(0), Theme.card],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: Spacing.sm)
                    .allowsHitTesting(false)
                }
            }
            .tCard(radius: Radius.md)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                row(headers, isHeader: true, rowIndex: nil, columnWidth: nil)
                ForEach(rows.indices, id: \.self) { rowIndex in
                    row(rows[rowIndex], isHeader: false, rowIndex: rowIndex, columnWidth: nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .tCard(radius: Radius.md)
        }
    }

    /// 整行作为背景 / 分隔线的宿主：同行单元格高度不一致时，底色与下划线仍然齐平。
    private func row(
        _ cells: [String],
        isHeader: Bool,
        rowIndex: Int?,
        columnWidth: CGFloat?
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(cells.indices, id: \.self) { index in
                cell(cells[index], isHeader: isHeader, columnWidth: columnWidth)
            }
        }
        .frame(maxWidth: columnWidth == nil ? .infinity : nil, alignment: .leading)
        .background(rowBackground(isHeader: isHeader, rowIndex: rowIndex))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private func rowBackground(isHeader: Bool, rowIndex: Int?) -> Color {
        if isHeader { return Theme.fill }
        guard let rowIndex else { return Color.clear }
        return rowIndex.isMultiple(of: 2) ? Color.clear : Theme.fill.opacity(0.45)
    }

    @ViewBuilder
    private func cell(_ text: String, isHeader: Bool, columnWidth: CGFloat?) -> some View {
        let label = Text(AskAIMarkdown.inline(text))
            .tText(isHeader ? TextRole.button : TextRole.secondary, color: Theme.ink)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xs)
            .frame(
                maxWidth: columnWidth == nil ? .infinity : nil,
                alignment: .topLeading
            )
        if let columnWidth {
            label.frame(width: columnWidth, alignment: .topLeading)
        } else {
            label
        }
    }
}

private struct AskAICodeBlockView: View {
    let language: String?
    let code: String
    @State private var overflows = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.xs) {
                Text(languageName)
                    .tText(.meta)
                    .lineLimit(1)
                Spacer(minLength: 0)
                AskAICopyButton(text: code, title: "Copy code", icon: "doc.on.doc")
            }
            .padding(.leading, Spacing.sm)
            .padding(.trailing, Spacing.xs)
            Divider()
            ScrollView(.horizontal) {
                Text(code)
                    .font(.app(.footnote, design: .monospaced))
                    .foregroundStyle(Theme.ink)
                    .padding(Spacing.sm)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.width > geometry.containerSize.width + 1
            } action: { _, newValue in
                overflows = newValue
            }
            .overlay(alignment: .trailing) {
                if overflows {
                    LinearGradient(
                        colors: [Theme.fill.opacity(0), Theme.fill],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: Spacing.sm)
                    .allowsHitTesting(false)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Theme.fill)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var languageName: String {
        guard let language, !language.isEmpty else {
            return String(localized: "Code")
        }
        return language
    }
}

/// 复制按钮：仅图标，复制成功后短暂变成对勾并给一次成功触觉反馈。
struct AskAICopyButton: View {
    let text: String
    let title: LocalizedStringKey
    let icon: String

    @State private var didCopy = false
    @State private var resetTask: Task<Void, Never>?

    private var label: LocalizedStringKey {
        didCopy ? LocalizedStringKey("Copied") : title
    }

    var body: some View {
        Button(action: copy) {
            Image(systemName: didCopy ? "checkmark" : icon)
                .tIcon(IconRole.control, weight: .semibold)
                .foregroundStyle(didCopy ? Theme.accent : Theme.inkSecondary)
                .frame(
                    width: ReadingStats.minimumHitTarget,
                    height: ReadingStats.minimumHitTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
        .sensoryFeedback(.success, trigger: didCopy) { _, newValue in newValue }
        .onDisappear { resetTask?.cancel() }
    }

    private func copy() {
        UIPasteboard.general.string = text
        didCopy = true
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            didCopy = false
        }
    }
}
