import Foundation

/// 把选中的词/短语扩展到它所在的完整一句话（仅在本页文本内）。
///
/// 规则：
/// - 句末标点：中文 `。！？；`、英文 `.!?;` 与省略号 `…`，连续标点一并收进来；
/// - 句末标点后紧跟的收尾引号/括号一并带上（如 `。”`、`?"`）；
/// - 换行、空白只在选区首尾跳过，不当作断句点；没有标点时收束到本页边界；
/// - `3.14` 这类数字之间的 `.` 不算句末；
/// - 结果一定包含原选区。
enum ReaderSentenceRange {
    nonisolated private static let terminators: Set<unichar> = Set("。！？；.!?;…".utf16)
    nonisolated private static let closers: Set<unichar> = Set("”’\"'」』）)]}》〉】〕".utf16)

    static func expanded(_ selection: NSRange, in text: String) -> NSRange {
        let ns = text as NSString
        let length = ns.length
        guard length > 0, selection.location != NSNotFound else { return selection }
        let start = min(max(selection.location, 0), length)
        let end = min(max(selection.location + selection.length, start), length)
        guard end > start else { return NSRange(location: start, length: 0) }

        // 向前找到上一句的句末标点；找不到就以页首为界。
        var lower = start
        var hasPreviousTerminator = false
        while lower > 0 {
            if isTerminator(ns, at: lower - 1, length: length) {
                hasPreviousTerminator = true
                break
            }
            lower -= 1
        }
        if hasPreviousTerminator {
            // 只跳过紧贴在句末标点后的收尾引号/括号；隔了空白的引号是下一句的开引号。
            while lower < start, closers.contains(ns.character(at: lower)) {
                lower += 1
            }
        }
        while lower < start, isWhitespace(ns.character(at: lower)) {
            lower += 1
        }
        if lower > start { lower = start }

        // 向后找本句的句末标点：选区末尾已含标点（允许夹着收尾引号）就停在它，
        // 否则从选区末尾往后找第一个标点；整页都没有就收束到页尾。
        var terminatorIndex: Int?
        var cursor = end - 1
        while cursor >= start, closers.contains(ns.character(at: cursor)) {
            cursor -= 1
        }
        if cursor >= start, isTerminator(ns, at: cursor, length: length) {
            terminatorIndex = cursor
        } else {
            var index = end
            while index < length {
                if isTerminator(ns, at: index, length: length) {
                    terminatorIndex = index
                    break
                }
                index += 1
            }
        }
        var upper = terminatorIndex.map { $0 + 1 } ?? length
        while upper < length, isTerminator(ns, at: upper, length: length) {
            upper += 1
        }
        while upper < length, closers.contains(ns.character(at: upper)) {
            upper += 1
        }
        if upper < end { upper = end }
        while upper > end, isWhitespace(ns.character(at: upper - 1)) {
            upper -= 1
        }
        return NSRange(location: lower, length: upper - lower)
    }

    nonisolated private static func isTerminator(_ ns: NSString, at index: Int, length: Int) -> Bool {
        let ch = ns.character(at: index)
        guard terminators.contains(ch) else { return false }
        if ch == 0x2E { // "."：数字中间的小数点不是句末。
            let previousIsDigit = index > 0 && isDigit(ns.character(at: index - 1))
            let nextIsDigit = index + 1 < length && isDigit(ns.character(at: index + 1))
            if previousIsDigit && nextIsDigit { return false }
        }
        return true
    }

    nonisolated private static func isDigit(_ ch: unichar) -> Bool {
        ch >= 0x30 && ch <= 0x39
    }

    nonisolated private static func isWhitespace(_ ch: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(ch) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}
