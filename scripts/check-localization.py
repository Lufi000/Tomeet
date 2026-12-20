#!/usr/bin/env python3
"""Guard for Localizable.xcstrings.

Fails when:
  1. A string literal passed to SwiftUI / Foundation localization APIs (or to the
     app's localized helper parameters) is missing from the String Catalog.
  2. A catalog key is missing a translation for any language in
     `AppLanguage.supportedCodes`, or the translation is empty.
  3. A translated string drops or reorders format specifiers from its key.

Run directly during development, and as an Xcode build phase.
`--list` prints every extracted key with its source location.
"""

from __future__ import annotations

import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
APP_DIR = REPO_ROOT / "Tomeet" / "Tomeet"
CATALOG_PATH = APP_DIR / "Localization" / "Localizable.xcstrings"
LANGUAGE_SOURCE = APP_DIR / "Localization" / "AppLanguage.swift"

EXCLUDED_FILES: set[str] = set()

# Plural categories required by CLDR for the languages we ship.
PLURAL_CATEGORIES = {
    "en": ("one", "other"),
    "zh-Hans": ("other",),
    "zh-Hant": ("other",),
    "ja": ("other",),
    "ko": ("other",),
}

# Expressions known to interpolate as Int (Swift emits %lld for them).
INT_EXPRESSIONS = {
    "count",
    "star",
    "value",
    "page",
    "rating",
    "returnPageNumber",
    "hours",
    "rest",
    "minutes",
    "percent",
    "durationMinutes",
    "booksInProgress",
    "booksToRead",
    "books.count",
    "rulerBooks.count",
    "statistics.streakDays",
    "statistics.booksFinished",
    "viewModel.currentGlobalIndex + 1",
    "viewModel.totalPages",
    "total.finishedBooks",
    "total.reflections",
    "statistics.todaySeconds / 60",
    "weeklySeconds / 60",
    "monthlySeconds / 60",
    "ratingCounts[star] ?? 0",
    "minutes / 60",
    "minutes % 60",
    "code",
    "chapterPageNumber(at: index)",
}

FORMAT_SPECIFIER_RE = re.compile(r"%(?:%|(?:[0-9$.*+-]*)(?:hh|h|ll|l|q|L|z|t|j)?[@dDiIuUxXoOfFeEgGaAcCsSp])")


@dataclass
class Literal:
    start: int
    end: int
    parts: list[tuple[str, str]]  # ("text", value) | ("interp", expression)
    raw: str


def parse_interpolation(source: str, start: int) -> tuple[str, int]:
    i = start
    depth = 1
    out: list[str] = []
    while i < len(source):
        c = source[i]
        if c == '"':
            # Nested string literal inside the interpolation.
            lit, i = parse_swift_string(source, i)
            out.append(source[lit.start:lit.end])
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if c == ")":
                depth -= 1
                if depth == 0:
                    return "".join(out), i + 1
            else:
                depth -= 1
        elif c == "/" and i + 1 < len(source) and source[i + 1] == "/":
            j = source.find("\n", i)
            if j == -1:
                break
            out.append(source[i:j])
            i = j
            continue
        out.append(c)
        i += 1
    return "".join(out), i


def parse_swift_string(source: str, start: int) -> tuple[Literal, int]:
    i = start + 1
    parts: list[tuple[str, str]] = []
    buf: list[str] = []
    while i < len(source):
        c = source[i]
        if c == "\\":
            nxt = source[i + 1] if i + 1 < len(source) else ""
            if nxt == "(":
                if buf:
                    parts.append(("text", "".join(buf)))
                    buf = []
                expr, i = parse_interpolation(source, i + 2)
                parts.append(("interp", expr))
                continue
            if nxt == "n":
                buf.append("\n")
            elif nxt == "t":
                buf.append("\t")
            elif nxt == "r":
                buf.append("\r")
            elif nxt == '"':
                buf.append('"')
            elif nxt == "\\":
                buf.append("\\")
            elif nxt == "u" and i + 2 < len(source) and source[i + 2] == "{":
                end = source.find("}", i + 3)
                if end != -1:
                    try:
                        buf.append(chr(int(source[i + 3:end], 16)))
                    except ValueError:
                        pass
                    i = end + 1
                    continue
            else:
                buf.append(nxt)
            i += 2
            continue
        if c == '"':
            if buf:
                parts.append(("text", "".join(buf)))
            return Literal(start, i + 1, parts, source[start:i + 1]), i + 1
        buf.append(c)
        i += 1
    if buf:
        parts.append(("text", "".join(buf)))
    return Literal(start, len(source), parts, source[start:]), len(source)


def lex_source(source: str) -> tuple[dict[int, Literal], str]:
    """Return literals by start offset and a same-length masked source.

    Comments are blanked; string literals become a single \\x01 sentinel at
    their opening quote followed by spaces (so parentheses inside strings or
    interpolations never confuse call-argument scanning).
    """
    literals: dict[int, Literal] = {}
    masked = list(source)
    i = 0
    n = len(source)
    while i < n:
        c = source[i]
        if c == "/" and i + 1 < n and source[i + 1] == "/":
            j = source.find("\n", i)
            if j == -1:
                j = n
            for k in range(i, j):
                masked[k] = " "
            i = j
            continue
        if c == "/" and i + 1 < n and source[i + 1] == "*":
            j = source.find("*/", i + 2)
            j = n if j == -1 else j + 2
            for k in range(i, j):
                if source[k] != "\n":
                    masked[k] = " "
            i = j
            continue
        if c == "#":
            hashes = 0
            j = i
            while j < n and source[j] == "#":
                hashes += 1
                j += 1
            if j < n and source[j] == '"':
                if source.startswith('"""', j):
                    close = '"""' + "#" * hashes
                    end = source.find(close, j + 3)
                    end = n if end == -1 else end + len(close)
                else:
                    close = '"' + "#" * hashes
                    end = source.find(close, j + 1)
                    end = n if end == -1 else end + len(close)
                for k in range(i, min(end, n)):
                    if source[k] != "\n":
                        masked[k] = " "
                i = end
                continue
        if c == '"':
            if source.startswith('"""', i):
                end = source.find('"""', i + 3)
                end = n if end == -1 else end + 3
                for k in range(i, min(end, n)):
                    if source[k] != "\n":
                        masked[k] = " "
                i = end
                continue
            lit, nxt = parse_swift_string(source, i)
            literals[lit.start] = lit
            masked[lit.start] = "\x01"
            for k in range(lit.start + 1, min(lit.end, n)):
                if source[k] != "\n":
                    masked[k] = " "
            i = nxt
            continue
        i += 1
    return literals, "".join(masked)


def matching_paren(masked: str, open_index: int) -> int:
    depth = 0
    for i in range(open_index, len(masked)):
        c = masked[i]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i
    return len(masked)


def depth_zero_literals(masked: str, start: int, end: int) -> list[int]:
    """Literal start offsets at parentheses/bracket depth 0 in masked[start:end]."""
    out: list[int] = []
    depth = 0
    for i in range(start, end):
        c = masked[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "\x01" and depth == 0:
            out.append(i)
    return out


def first_argument_end(masked: str, start: int, end: int) -> int:
    depth = 0
    for i in range(start, end):
        c = masked[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            return i
    return end


CALL_NAMES = (
    "ContentUnavailableView",
    "DisclosureGroup",
    "LabeledContent",
    "LocalizedStringKey",
    "Label",
    "Section",
    "Picker",
    "Toggle",
    "TextField",
    "SecureField",
    "Button",
    "TButton",
    "Text",
)
CALL_RE = re.compile(
    r"(?<![A-Za-z0-9_])(" + "|".join(CALL_NAMES) + r")\s*\("
)
MODIFIER_RE = re.compile(
    r"\.(navigationTitle|alert|confirmationDialog|accessibilityLabel|accessibilityHint|accessibilityValue)\s*\("
)
T_BADGE_RE = re.compile(r"\bTBadge\s*\.\s*text\s*\(")
STRING_LOCALIZED_RE = re.compile(r"\bString\s*\(\s*localized\s*:")
LABELED_ARG_RE = re.compile(r"\b(title|message|label|prompt)\s*:")
VERBATIM_FIRST_ARG_RE = re.compile(r"^\s*verbatim\s*:")

# Known non-SwiftUI literals in files owned by another in-flight change.
IGNORED_LITERAL_SITES = {
    ("Views/Reader/ReaderHostView.swift", "Highlight"),  # UIKit UIMenu title
}


def extract_source_keys(app_dir: Path) -> list[tuple[str, str, int]]:
    """Return (key, relative_path, line) for every localized literal in app sources."""
    results: list[tuple[str, str, int]] = []
    for path in sorted(app_dir.rglob("*.swift")):
        rel = path.relative_to(app_dir).as_posix()
        if rel in EXCLUDED_FILES:
            continue
        source = path.read_text(encoding="utf-8")
        literals, masked = lex_source(source)
        found: dict[int, Literal] = {}

        def add_call(open_index: int, first_only: bool = True) -> None:
            close = matching_paren(masked, open_index)
            arg_start = open_index + 1
            arg_end = first_argument_end(masked, arg_start, close) if first_only else close
            first_arg_text = masked[arg_start:arg_end]
            if VERBATIM_FIRST_ARG_RE.match(first_arg_text):
                return
            for off in depth_zero_literals(masked, arg_start, arg_end):
                found[off] = literals[off]

        for m in CALL_RE.finditer(masked):
            open_index = m.end() - 1
            # For Label/Text methods like `.text(`? CALL_RE requires identifier boundary;
            # `.text(` lower-case isn't in list. `TButton` won't match `Button` due to lookbehind.
            add_call(open_index)

        for m in T_BADGE_RE.finditer(masked):
            add_call(m.end() - 1)

        for m in MODIFIER_RE.finditer(masked):
            add_call(m.end() - 1)

        for m in STRING_LOCALIZED_RE.finditer(masked):
            open_index = masked.rfind("(", 0, m.end())
            close = matching_paren(masked, open_index)
            arg_start = m.end()
            arg_end = first_argument_end(masked, arg_start, close)
            for off in depth_zero_literals(masked, arg_start, arg_end):
                found[off] = literals[off]

        for m in LABELED_ARG_RE.finditer(masked):
            start = m.end()
            depth = 0
            i = start
            while i < len(masked):
                c = masked[i]
                if c in "([{":
                    depth += 1
                elif c in ")]}":
                    if depth == 0:
                        break
                    depth -= 1
                elif depth == 0 and c in ",\n":
                    break
                i += 1
            for off in depth_zero_literals(masked, start, i):
                found[off] = literals[off]

        for off, lit in found.items():
            key = literal_to_key(lit, rel)
            if key is None or key == "":
                continue
            if (rel, key) in IGNORED_LITERAL_SITES:
                continue
            line = source.count("\n", 0, lit.start) + 1
            results.append((key, rel, line))
    return results


def format_specifiers(value: str) -> list[str]:
    out: list[str] = []
    for m in FORMAT_SPECIFIER_RE.finditer(value):
        token = m.group(0)
        if token == "%%":
            continue
        # Normalize %d/%ld -> argument marker; keep exact token for simple comparison.
        out.append(token)
    return out


def literal_to_key(lit: Literal, rel: str) -> str | None:
    has_interp = any(kind == "interp" for kind, _ in lit.parts)
    out: list[str] = []
    for kind, value in lit.parts:
        if kind == "text":
            out.append(value.replace("%", "%%") if has_interp else value)
            continue
        expr = value.strip()
        if expr.startswith("Int("):
            out.append("%lld")
        elif expr in INT_EXPRESSIONS:
            out.append("%lld")
        elif expr == "cm" and len(lit.parts) == 1:
            # Tick labels in RulerView: Text("\(cm)").
            out.append("%lld")
        elif "(" not in expr and ")" not in expr and (
            re.search(r"\s[+\-/]\s", expr) or re.search(r"\s%\s", expr)
        ):
            out.append("%lld")
        else:
            out.append("%@")
    return "".join(out)


def read_supported_codes(errors: list[str]) -> list[str]:
    if not LANGUAGE_SOURCE.exists():
        errors.append(f"找不到 {LANGUAGE_SOURCE.relative_to(REPO_ROOT)}")
        return []
    source = LANGUAGE_SOURCE.read_text(encoding="utf-8")
    m = re.search(r"static\s+let\s+supportedCodes\s*:\s*\[String\]\s*=\s*\[(.*?)\]", source, re.S)
    if not m:
        errors.append("AppLanguage.supportedCodes 未找到（脚本靠它读取支持语言）")
        return []
    return re.findall(r'"([^"]+)"', m.group(1))


def localization_is_complete(data: dict, locale: str) -> str | None:
    """Return error reason if localization data is missing/empty/incomplete."""
    if not isinstance(data, dict):
        return "missing"
    if "stringUnit" in data:
        value = (data.get("stringUnit") or {}).get("value", "")
        if not isinstance(value, str) or not value.strip():
            return "empty stringUnit"
        return None
    plural = ((data.get("variations") or {}).get("plural") or {})
    if plural:
        required = PLURAL_CATEGORIES.get(locale, ("other",))
        for category in required:
            unit = plural.get(category, {}).get("stringUnit") if isinstance(plural.get(category), dict) else None
            value = (unit or {}).get("value", "")
            if not isinstance(value, str) or not value.strip():
                return f"empty plural.{category}"
        return None
    return "no stringUnit or plural variations"


def localized_values(data: dict) -> list[str]:
    if "stringUnit" in data:
        value = (data.get("stringUnit") or {}).get("value", "")
        return [value] if isinstance(value, str) and value else []
    plural = ((data.get("variations") or {}).get("plural") or {})
    values = []
    for category in plural.values():
        if isinstance(category, dict):
            value = (category.get("stringUnit") or {}).get("value", "")
            if isinstance(value, str) and value:
                values.append(value)
    return values


def main() -> int:
    list_mode = "--list" in sys.argv[1:]
    errors: list[str] = []

    supported_codes = read_supported_codes(errors)
    if not CATALOG_PATH.exists():
        print(f"✗ 找不到 String Catalog: {CATALOG_PATH.relative_to(REPO_ROOT)}")
        return 1

    catalog = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
    strings: dict = catalog.get("strings", {})
    source_language = catalog.get("sourceLanguage", "en")

    extracted = extract_source_keys(APP_DIR)
    keys_by_key: dict[str, list[tuple[str, int]]] = {}
    for key, rel, line in extracted:
        keys_by_key.setdefault(key, []).append((rel, line))

    if list_mode:
        for key in sorted(keys_by_key):
            rel, line = keys_by_key[key][0]
            print(f"{key!r}  [{rel}:{line}]")
        print(f"\n{len(keys_by_key)} keys extracted from source")
        return 0

    # 1. Catalog completeness / translations.
    if source_language not in supported_codes:
        errors.append(f"catalog sourceLanguage={source_language!r} 不在 AppLanguage.supportedCodes 中")
    observed_locales = set()
    for key, entry in strings.items():
        localizations = entry.get("localizations", {}) if isinstance(entry, dict) else {}
        observed_locales.update(localizations.keys())
        key_specs = format_specifiers(key)
        for code in supported_codes:
            if code not in localizations:
                errors.append(f"[未翻译] {key!r} 缺少 {code}")
                continue
            reason = localization_is_complete(localizations[code], code)
            if reason:
                errors.append(f"[未翻译] {key!r} 的 {code} 不完整：{reason}")
                continue
            for value in localized_values(localizations[code]):
                if format_specifiers(value) != key_specs:
                    errors.append(
                        f"[格式符不一致] {key!r} 的 {code} 译文 {value!r} "
                        f"格式符 {format_specifiers(value)} ≠ {key_specs}"
                    )
    if supported_codes and observed_locales:
        extra = sorted(observed_locales - set(supported_codes))
        missing = sorted(set(supported_codes) - observed_locales)
        if extra:
            errors.append(f"catalog 含 AppLanguage 未声明的语言：{extra}")
        if missing:
            errors.append(f"catalog 缺少 AppLanguage 声明的语言：{missing}")

    # 2. New source strings that never reached the catalog.
    for key, locations in sorted(keys_by_key.items()):
        if key not in strings:
            rel, line = locations[0]
            errors.append(f"[未进 catalog] {rel}:{line}  {key!r}")

    if errors:
        print(f"✗ Localization check failed ({len(errors)} issue(s)):\n")
        for err in errors:
            print(f"  - {err}")
        print(
            "\n修复：把缺失的 key 补进 Tomeet/Tomeet/Localization/Localizable.xcstrings，"
            "并为 "
            + "、".join(supported_codes)
            + " 填好译文。"
        )
        return 1

    print(
        f"✓ Localization OK: {len(strings)} catalog keys, "
        f"{len(supported_codes)} languages ({', '.join(supported_codes)}), "
        f"{len(keys_by_key)} keys referenced in source"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
