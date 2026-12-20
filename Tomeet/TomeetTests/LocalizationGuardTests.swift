import Foundation
import Testing
@testable import Tomeet

/// Localization gate:
/// - `AppLanguage` and the String Catalog agree on supported languages.
/// - Every catalog key has a non-empty translation for every language.
/// - Every user-visible literal in app source exists in the String Catalog.
struct LocalizationGuardTests {
    private static let appRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // TomeetTests
        .deletingLastPathComponent()   // Tomeet (project dir)
        .appendingPathComponent("Tomeet", isDirectory: true)

    private static let catalogURL = appRoot
        .appendingPathComponent("Localization/Localizable.xcstrings")

    @Test func appLanguageMatchesSupportedCodes() {
        let concrete = AppLanguage.allCases.filter { $0 != .system }.map(\.rawValue)
        #expect(concrete == AppLanguage.supportedCodes)
        #expect(!AppLanguage.supportedCodes.contains(AppLanguage.system.rawValue))
    }

    @Test func catalogCoversSupportedLanguages() throws {
        let catalog = try Self.loadCatalog()
        #expect(catalog.sourceLanguage == "en")
        #expect(catalog.locales == Set(AppLanguage.supportedCodes),
                "catalog 语言 \(catalog.locales.sorted()) 与 AppLanguage.supportedCodes 不一致")
    }

    @Test func everyCatalogKeyIsTranslatedInEveryLanguage() throws {
        let catalog = try Self.loadCatalog()
        var issues: [String] = []
        for (key, entry) in catalog.strings {
            guard let localizations = entry["localizations"] as? [String: Any] else {
                issues.append("\(key): 缺少 localizations")
                continue
            }
            for code in AppLanguage.supportedCodes {
                guard let data = localizations[code] as? [String: Any] else {
                    issues.append("[未翻译] \(key): 缺少 \(code)")
                    continue
                }
                if let reason = Self.completenessIssue(data, locale: code) {
                    issues.append("[未翻译] \(key) (\(code)): \(reason)")
                }
            }
        }
        for issue in issues { Issue.record("\(issue)") }
        #expect(issues.isEmpty)
    }

    @Test func allSourceLocalizedStringsAreInCatalog() throws {
        let catalog = try Self.loadCatalog()
        let extracted = try LocalizationScanner.extract(root: Self.appRoot)
        #expect(extracted.count > 100, "只扫到 \(extracted.count) 条文案，路径推导或扫描器可能坏了")

        var missing: [String] = []
        var seen = Set<String>()
        for item in extracted where seen.insert(item.key).inserted {
            if catalog.strings[item.key] == nil {
                missing.append("\(item.file):\(item.line)  \(item.key.debugDescription)")
            }
        }
        for item in missing { Issue.record("[未进 catalog] \(item)") }
        #expect(missing.isEmpty)
    }

    /// 防呆：规则改坏时扫描器会静默变瞎，这里用合成源码证明常见写法都会开火。
    @Test func scannerFindsLocalizedLiterals() throws {
        let source = #"""
        import SwiftUI
        struct Fixture: View {
            let count: Int
            let title: String
            var body: some View {
                VStack {
                    Text("Hello")
                    Text("\(count) books")
                    Text("Page \(count + 1) of \(count)")
                    Text("Spine \(title) cm")
                    String(localized: "Supports \(title)")
                    Text(verbatim: "Not localized")
                    Image(systemName: "xmark")
                    Text("Fallback").accessibilityLabel(count == 1 ? "One" : "Many")
                }
            }
        }
        """#
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tomeet-localization-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try source.write(to: dir.appendingPathComponent("Fixture.swift"), atomically: true, encoding: .utf8)

        let keys = Set(try LocalizationScanner.extract(root: dir).map(\.key))
        let expected: Set<String> = [
            "Hello", "%lld books", "Page %lld of %lld", "Spine %@ cm",
            "Supports %@", "Fallback", "One", "Many",
        ]
        #expect(expected.isSubset(of: keys), "扫描结果：\(keys.sorted())")
        #expect(!keys.contains("Not localized"))
        #expect(!keys.contains("xmark"))
    }

    // MARK: - Catalog helpers

    private struct Catalog {
        let sourceLanguage: String
        let strings: [String: [String: Any]]
        let locales: Set<String>
    }

    private static let pluralCategories: [String: [String]] = [
        "en": ["one", "other"],
        "zh-Hans": ["other"],
        "zh-Hant": ["other"],
        "ja": ["other"],
        "ko": ["other"],
    ]

    private static func loadCatalog() throws -> Catalog {
        let data = try Data(contentsOf: catalogURL)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let sourceLanguage = try #require(json["sourceLanguage"] as? String)
        let rawStrings = try #require(json["strings"] as? [String: Any])
        var strings: [String: [String: Any]] = [:]
        var locales = Set<String>()
        for (key, value) in rawStrings {
            guard let entry = value as? [String: Any] else { continue }
            strings[key] = entry
            if let localizations = entry["localizations"] as? [String: Any] {
                locales.formUnion(localizations.keys)
            }
        }
        return Catalog(sourceLanguage: sourceLanguage, strings: strings, locales: locales)
    }

    private static func completenessIssue(_ data: [String: Any], locale: String) -> String? {
        if let unit = data["stringUnit"] as? [String: Any],
           let value = unit["value"] as? String,
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        if let variations = data["variations"] as? [String: Any],
           let plural = variations["plural"] as? [String: Any],
           !plural.isEmpty {
            for category in pluralCategories[locale] ?? ["other"] {
                guard let entry = plural[category] as? [String: Any],
                      let unit = entry["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String,
                      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "plural.\(category) 为空"
                }
            }
            return nil
        }
        return "缺少译文"
    }
}

// MARK: - Scanner

enum LocalizationScanner {
    struct Extracted {
        let key: String
        let file: String
        let line: Int
    }

    private enum Part {
        case text(String)
        case interp(String)
    }

    private struct Literal {
        let start: Int
        let end: Int
        let parts: [Part]
    }

    private static let excludedFiles: Set<String> = []

    /// UIKit `UIMenu` title in a concurrently edited file; not SwiftUI-localized.
    private static let ignoredSites: Set<String> = [
        "Views/Reader/ReaderHostView.swift\u{1}Highlight",
    ]

    private static let intExpressions: Set<String> = [
        "count", "star", "value", "page", "rating", "returnPageNumber",
        "hours", "rest", "minutes", "percent", "durationMinutes",
        "booksInProgress", "booksToRead", "books.count", "rulerBooks.count",
        "statistics.streakDays", "statistics.booksFinished",
        "viewModel.currentGlobalIndex + 1", "viewModel.totalPages",
        "total.finishedBooks", "total.reflections",
        "statistics.todaySeconds / 60", "weeklySeconds / 60", "monthlySeconds / 60",
        "ratingCounts[star] ?? 0", "minutes / 60", "minutes % 60",
        "code", "chapterPageNumber(at: index)",
    ]

    private static let sentinel: Character = "\u{01}"

    private static let callRegex = regex(
        #"(?<![A-Za-z0-9_])(ContentUnavailableView|DisclosureGroup|LabeledContent|LocalizedStringKey|Label|Section|Picker|Toggle|TextField|SecureField|Button|TButton|Text)\s*\("#
    )
    private static let modifierRegex = regex(
        #"\.(navigationTitle|alert|confirmationDialog|accessibilityLabel|accessibilityHint|accessibilityValue)\s*\("#
    )
    private static let badgeRegex = regex(#"\bTBadge\s*\.\s*text\s*\("#)
    private static let stringLocalizedRegex = regex(#"\bString\s*\(\s*localized\s*:"#)
    private static let labeledArgRegex = regex(#"\b(title|message|label|prompt)\s*:"#)

    static func extract(root: URL) throws -> [Extracted] {
        var results: [Extracted] = []
        for url in try swiftFiles(under: root) {
            let rel = relativePath(of: url, from: root)
            if excludedFiles.contains(rel) { continue }
            let source = try String(contentsOf: url, encoding: .utf8)
            let lexed = lex(source)
            let masked = lexed.masked
            let maskedString = String(masked)
            let nsMasked = maskedString as NSString
            let fullRange = NSRange(location: 0, length: nsMasked.length)
            var found: [Int: Literal] = [:]

            func addCall(openIndex: Int) {
                let close = matchingParen(masked, openIndex)
                let argStart = openIndex + 1
                let argEnd = firstArgumentEnd(masked, start: argStart, end: close)
                let firstArg = String(masked[argStart..<argEnd])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if firstArg.hasPrefix("verbatim:") { return }
                for off in depthZeroLiterals(masked, start: argStart, end: argEnd) {
                    if let lit = lexed.literals[off] { found[off] = lit }
                }
            }

            for regex in [callRegex, modifierRegex, badgeRegex] {
                for match in regex.matches(in: maskedString, range: fullRange) {
                    let upper = charOffset(ofUTF16: match.range.location + match.range.length, in: maskedString)
                    addCall(openIndex: upper - 1)
                }
            }
            for match in stringLocalizedRegex.matches(in: maskedString, range: fullRange) {
                let lower = charOffset(ofUTF16: match.range.location, in: maskedString)
                let upper = charOffset(ofUTF16: match.range.location + match.range.length, in: maskedString)
                var openIndex: Int?
                var i = upper - 1
                while i >= lower {
                    if masked[i] == "(" { openIndex = i; break }
                    i -= 1
                }
                guard let openIndex else { continue }
                let close = matchingParen(masked, openIndex)
                let argEnd = firstArgumentEnd(masked, start: upper, end: close)
                for off in depthZeroLiterals(masked, start: upper, end: argEnd) {
                    if let lit = lexed.literals[off] { found[off] = lit }
                }
            }
            for match in labeledArgRegex.matches(in: maskedString, range: fullRange) {
                let lower = charOffset(ofUTF16: match.range.location + match.range.length, in: maskedString)
                var depth = 0
                var j = lower
                while j < masked.count {
                    let c = masked[j]
                    if c == "(" || c == "[" || c == "{" {
                        depth += 1
                    } else if c == ")" || c == "]" || c == "}" {
                        if depth == 0 { break }
                        depth -= 1
                    } else if depth == 0 && (c == "," || c == "\n") {
                        break
                    }
                    j += 1
                }
                for off in depthZeroLiterals(masked, start: lower, end: j) {
                    if let lit = lexed.literals[off] { found[off] = lit }
                }
            }

            let sourceChars = Array(source)
            for (off, lit) in found {
                guard let key = literalToKey(lit), !key.isEmpty else { continue }
                if ignoredSites.contains("\(rel)\u{1}\(key)") { continue }
                let line = sourceChars[..<min(off, sourceChars.count)].reduce(0) { $1 == "\n" ? $0 + 1 : $0 } + 1
                results.append(Extracted(key: key, file: rel, line: line))
            }
        }
        return results
    }

    // MARK: - Key conversion

    private static func literalToKey(_ lit: Literal) -> String? {
        let hasInterpolation = lit.parts.contains { part in
            if case .interp = part { return true }
            return false
        }
        var out = ""
        for part in lit.parts {
            switch part {
            case .text(let value):
                out += hasInterpolation ? value.replacingOccurrences(of: "%", with: "%%") : value
            case .interp(let raw):
                let expr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if expr.hasPrefix("Int(") {
                    out += "%lld"
                } else if intExpressions.contains(expr) {
                    out += "%lld"
                } else if expr == "cm" && lit.parts.count == 1 {
                    out += "%lld"
                } else if !expr.contains("(") && !expr.contains(")") &&
                            (expr.range(of: #"\s[+\-/]\s"#, options: .regularExpression) != nil ||
                             expr.range(of: #"\s%\s"#, options: .regularExpression) != nil) {
                    out += "%lld"
                } else {
                    out += "%@"
                }
            }
        }
        return out
    }

    // MARK: - Lexer

    private static func lex(_ source: String) -> (masked: [Character], literals: [Int: Literal]) {
        let chars = Array(source)
        var masked = chars
        var literals: [Int: Literal] = [:]
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                var j = i
                while j < chars.count, chars[j] != "\n" {
                    masked[j] = " "
                    j += 1
                }
                i = j
                continue
            }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                var j = i + 2
                var depth = 1
                while j + 1 < chars.count, depth > 0 {
                    if chars[j] == "/", chars[j + 1] == "*" {
                        depth += 1
                        j += 2
                    } else if chars[j] == "*", chars[j + 1] == "/" {
                        depth -= 1
                        j += 2
                    } else {
                        j += 1
                    }
                }
                for k in i..<min(j, chars.count) where chars[k] != "\n" { masked[k] = " " }
                i = j
                continue
            }
            if c == "#" {
                var hashes = 0
                var j = i
                while j < chars.count, chars[j] == "#" { hashes += 1; j += 1 }
                if j < chars.count, chars[j] == "\"" {
                    let isMultiline = j + 2 < chars.count && chars[j + 1] == "\"" && chars[j + 2] == "\""
                    let close: [Character] = (isMultiline ? ["\"", "\"", "\""] : ["\""]) + Array(repeating: "#", count: hashes)
                    var k = j + (isMultiline ? 3 : 1)
                    while k + close.count <= chars.count {
                        if Array(chars[k..<(k + close.count)]) == close {
                            k += close.count
                            break
                        }
                        k += 1
                    }
                    for x in i..<min(k, chars.count) where chars[x] != "\n" { masked[x] = " " }
                    i = k
                    continue
                }
            }
            if c == "\"" {
                if i + 2 < chars.count, chars[i + 1] == "\"", chars[i + 2] == "\"" {
                    var j = i + 3
                    while j + 2 < chars.count {
                        if chars[j] == "\"", chars[j + 1] == "\"", chars[j + 2] == "\"" {
                            j += 3
                            break
                        }
                        j += 1
                    }
                    for k in i..<min(j, chars.count) where chars[k] != "\n" { masked[k] = " " }
                    i = j
                    continue
                }
                let (lit, next) = parseString(chars, start: i)
                literals[i] = lit
                masked[i] = sentinel
                if i + 1 < min(next, chars.count) {
                    for k in (i + 1)..<min(next, chars.count) where chars[k] != "\n" {
                        masked[k] = " "
                    }
                }
                i = next
                continue
            }
            i += 1
        }
        return (masked, literals)
    }

    private static func parseString(_ chars: [Character], start: Int) -> (Literal, Int) {
        var i = start + 1
        var parts: [Part] = []
        var buffer = ""
        while i < chars.count {
            let c = chars[i]
            if c == "\\" {
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                if next == "(" {
                    if !buffer.isEmpty {
                        parts.append(.text(buffer))
                        buffer = ""
                    }
                    let (expr, after) = parseInterpolation(chars, from: i + 2)
                    parts.append(.interp(expr))
                    i = after
                    continue
                }
                switch next {
                case "n": buffer.append("\n")
                case "t": buffer.append("\t")
                case "r": buffer.append("\r")
                case "\"": buffer.append("\"")
                case "\\": buffer.append("\\")
                case "u":
                    if i + 2 < chars.count, chars[i + 2] == "{" {
                        var j = i + 3
                        var hex = ""
                        while j < chars.count, chars[j] != "}" {
                            hex.append(chars[j])
                            j += 1
                        }
                        if let scalar = UInt32(hex, radix: 16), let u = UnicodeScalar(scalar) {
                            buffer.append(Character(u))
                        }
                        i = min(j + 1, chars.count)
                        continue
                    }
                    buffer.append(next)
                default:
                    buffer.append(next)
                }
                i += 2
                continue
            }
            if c == "\"" {
                if !buffer.isEmpty { parts.append(.text(buffer)) }
                return (Literal(start: start, end: i + 1, parts: parts), i + 1)
            }
            buffer.append(c)
            i += 1
        }
        if !buffer.isEmpty { parts.append(.text(buffer)) }
        return (Literal(start: start, end: chars.count, parts: parts), chars.count)
    }

    private static func parseInterpolation(_ chars: [Character], from start: Int) -> (String, Int) {
        var i = start
        var depth = 1
        var out = ""
        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                let (nested, next) = parseString(chars, start: i)
                out += String(chars[nested.start..<min(nested.end, chars.count)])
                i = next
                continue
            }
            if c == "(" || c == "[" || c == "{" {
                depth += 1
            } else if c == ")" {
                depth -= 1
                if depth == 0 { return (out, i + 1) }
            } else if c == "]" || c == "}" {
                depth -= 1
            }
            out.append(c)
            i += 1
        }
        return (out, i)
    }

    // MARK: - Masked-source helpers

    private static func matchingParen(_ masked: [Character], _ openIndex: Int) -> Int {
        var depth = 0
        var i = openIndex
        while i < masked.count {
            if masked[i] == "(" { depth += 1 }
            else if masked[i] == ")" {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return masked.count
    }

    private static func firstArgumentEnd(_ masked: [Character], start: Int, end: Int) -> Int {
        var depth = 0
        var i = start
        while i < end {
            let c = masked[i]
            if c == "(" || c == "[" || c == "{" { depth += 1 }
            else if c == ")" || c == "]" || c == "}" { depth -= 1 }
            else if c == "," && depth == 0 { return i }
            i += 1
        }
        return end
    }

    private static func depthZeroLiterals(_ masked: [Character], start: Int, end: Int) -> [Int] {
        var out: [Int] = []
        var depth = 0
        var i = start
        while i < min(end, masked.count) {
            let c = masked[i]
            if c == "(" || c == "[" || c == "{" { depth += 1 }
            else if c == ")" || c == "]" || c == "}" { depth -= 1 }
            else if c == sentinel && depth == 0 { out.append(i) }
            i += 1
        }
        return out
    }

    private static func charOffset(ofUTF16 location: Int, in string: String) -> Int {
        let idx = String.Index(utf16Offset: location, in: string)
        return string.distance(from: string.startIndex, to: idx)
    }

    // MARK: - Files

    private static func swiftFiles(under root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        var out: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            out.append(url)
        }
        return out.sorted { $0.path < $1.path }
    }

    private static func relativePath(of url: URL, from root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let fullPath = url.standardizedFileURL.path
        guard fullPath.hasPrefix(rootPath + "/") else { return url.lastPathComponent }
        return String(fullPath.dropFirst(rootPath.count + 1))
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }
}
