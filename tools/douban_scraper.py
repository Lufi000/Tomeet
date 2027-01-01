#!/usr/bin/env python3
"""豆瓣读书标签采集器（仅用于本地参考数据，不对外发布）。

采集入口：豆瓣图书标签页 /tag/{tag}（按热度排序，每页 20 本）。
每本书先抓条目页元数据（稳定层），再尽力抓短评（sort=score，按“有用”数排序）。
短评失败不会中断书目采集，失败原因写入 failures.jsonl。

用法示例：
    python3 tools/douban_scraper.py \
        --tags 心理学 编程 经济 历史 \
        --books-per-tag 130 \
        --comments-per-book 20 \
        --out-dir books/douban_data

Cookie（可选，但短评页要求登录时必需）：
    export DOUBAN_COOKIE='bid=...; dbcl2=...; ...'
    # 或把原始 Cookie 请求头写入文件：
    python3 tools/douban_scraper.py --cookie-file ~/.douban_cookie
    注意：Cookie 可能过期 / 绑定设备，脚本不会打印或落盘 Cookie。

输出（JSONL，UTF-8）：
    books.jsonl     subject_id, title, author, translator, publisher, publish_year,
                    isbn, cover_url, rating, rating_count, tags, summary, douban_url, source_tag
    comments.jsonl  subject_id, comment_id, text, rating_label, vote_count,
                    commenter, date, rank
    failures.jsonl  timestamp, kind(metadata/comments/tag_page), subject_id, tag, url,
                    reason, http_status, detail, page_start

断点续抓：
    已出现在 books.jsonl 中的 subject_id 会被跳过。元数据失败的书不在 books.jsonl 中，
    重跑同一命令会自动重试；短评失败的书重跑时会因已完成而被跳过，使用
    --retry-failed-comments 读取 failures.jsonl 只重试这些书的短评。

依赖见 tools/requirements.txt：requests、beautifulsoup4、lxml。
"""

from __future__ import annotations

import argparse
import json
import os
import random
import re
import sys
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, quote, urlparse
from urllib.robotparser import RobotFileParser

import requests
from bs4 import BeautifulSoup

BASE_URL = "https://book.douban.com"
ROBOTS_URL = "https://www.douban.com/robots.txt"
USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36"
)
DEFAULT_TAGS = ["心理学", "编程", "经济", "历史", "哲学", "社会学"]
DEFAULT_BOOKS_PER_TAG = 100  # 6 个默认标签 × 100 ≈ 600 候选，去重后目标 500+
DEFAULT_COMMENTS_PER_BOOK = 20
DEFAULT_MIN_DELAY = 5.0
DEFAULT_JITTER = 2.0
DEFAULT_TIMEOUT = 20.0
DEFAULT_OUT_DIR = Path(__file__).resolve().parent.parent / "books" / "douban_data"

# 仅允许访问标签页、条目页、短评页；明确避开 robots.txt 禁止的 /search 等路径。
ALLOWED_PATH_RE = re.compile(r"^/(?:tag/[^/]*|subject/\d+(?:/comments)?)/?$")
DISALLOWED_PREFIXES = (
    "/search",
    "/subject_search",
    "/amazon_search",
    "/group/search",
    "/event/search",
    "/celebrities/search",
    "/location/drama/search",
    "/forum/",
    "/new_subject",
    "/service/iframe",
    "/j/",
    "/link2/",
    "/recommend/",
    "/doubanapp/card",
    "/update/topic/",
    "/share/",
)

CAPTCHA_MARKERS = (
    "检测到有异常请求",
    "sec.douban.com",
    "captcha",
    "验证码",
    "访问频率过高",
    "请求过于频繁",
    "禁止访问",
)
LOGIN_HINTS = (
    "登录后查看",
    "登录后可见",
    "请先登录",
    "登录后参与",
    "登录后才能",
    "登录豆瓣后",
)
EMPTY_COMMENT_MARKERS = (
    "还没有短评",
    "暂无短评",
    "暂无评论",
    "还没有人写过短评",
    "还没有人写过评论",
)
RATING_CLASS_MAP = {
    "50": "力荐",
    "40": "推荐",
    "30": "还行",
    "20": "较差",
    "10": "很差",
}
BLOCK_REASONS = {"http_403", "captcha", "login_required", "robots_disallowed"}
COMMENT_AUTH_REASONS = {"http_403", "captcha", "login_required"}


class ParseError(Exception):
    """页面结构无法解析。"""


@dataclass
class FetchResult:
    url: str
    html: str | None = None
    status: int | None = None
    reason: str | None = None
    detail: str | None = None

    @property
    def ok(self) -> bool:
        return self.reason is None and self.html is not None


@dataclass
class CommentsPage:
    comments: list[dict[str, Any]]
    has_next: bool
    next_start: int | None
    has_comment_list: bool
    is_empty_message: bool
    login_hint: bool


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def clean_text(text: str | None) -> str:
    return re.sub(r"\s+", " ", text or "").strip()


def build_tag_url(tag: str, start: int = 0, tag_type: str = "T") -> str:
    # 2026 实测 /tag/{tag}/book 返回 404；有效标签页是 /tag/{tag}?start=N&type={T,R,S}。
    # type=S=按评价排序（评分降序），type=R=按出版时间排序，type=空=综合排序。
    return f"{BASE_URL}/tag/{quote(tag, safe='')}?start={start}&type={tag_type}"


def parse_tag_index(html: str) -> dict[str, list[str]]:
    """解析标签总览页（/tag/?icn=index-nav），返回 分类 -> 子标签列表。"""
    from urllib.parse import unquote

    soup = BeautifulSoup(html, "lxml")
    result: dict[str, list[str]] = {}
    for wrapper in soup.select("a.tag-title-wrapper"):
        title = clean_text(wrapper.get_text(" ", strip=True)).split("·")[0].strip()
        if not title:
            continue
        container = wrapper.parent
        if container is None:
            continue
        table = container.select_one("table.tagCol")
        if table is None:
            continue
        tags: list[str] = []
        seen: set[str] = set()
        for link in table.select("a[href^='/tag/']"):
            path = urlparse(link.get("href", "")).path
            if not path.startswith("/tag/"):
                continue
            raw_tag = unquote(path[len("/tag/") :]).strip("/")
            name = clean_text(link.get_text(" ", strip=True))
            if not raw_tag or not name or raw_tag in seen:
                continue
            seen.add(raw_tag)
            tags.append(name)
        if tags:
            result[title] = tags
    return result


def build_subject_url(subject_id: str) -> str:
    return f"{BASE_URL}/subject/{subject_id}/"


def build_comments_url(subject_id: str, start: int = 0) -> str:
    return (
        f"{BASE_URL}/subject/{subject_id}/comments/"
        f"?status=P&sort=score&percent_type=&start={start}&limit=20"
    )


def detect_captcha(html: str) -> bool:
    lowered = html.lower()
    return any(marker.lower() in lowered for marker in CAPTCHA_MARKERS)


class DoubanClient:
    """带全局限速、robots 受控路径检查、Cookie 与反爬识别的 HTTP 客户端。"""

    def __init__(
        self,
        *,
        cookie: str | None = None,
        min_delay: float = DEFAULT_MIN_DELAY,
        jitter: float = DEFAULT_JITTER,
        timeout: float = DEFAULT_TIMEOUT,
    ) -> None:
        if min_delay < 5.0:
            raise ValueError("min_delay 必须 >= 5 秒（遵守豆瓣 Crawl-delay）")
        self.min_delay = float(min_delay)
        self.jitter = max(0.0, float(jitter))
        self.timeout = float(timeout)
        self.has_cookie = bool(cookie)
        self._last_request_at: float | None = None

        self.session = requests.Session()
        headers = {
            "User-Agent": USER_AGENT,
            "Accept": (
                "text/html,application/xhtml+xml,application/xml;q=0.9,"
                "image/avif,image/webp,*/*;q=0.8"
            ),
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
            "Referer": f"{BASE_URL}/",
        }
        if cookie:
            headers["Cookie"] = cookie
        self.session.headers.update(headers)

        self._robots = self._load_robots()
        if self._robots is not None:
            delay = self._robots.crawl_delay(USER_AGENT)
            if delay is None:
                delay = self._robots.crawl_delay("*")
            if delay:
                self.min_delay = max(self.min_delay, float(delay))

    def close(self) -> None:
        self.session.close()

    def _load_robots(self) -> RobotFileParser | None:
        # book.douban.com/robots.txt 实测返回 404 页面；规则实际发布在 www 域名。
        try:
            resp = requests.get(
                ROBOTS_URL,
                headers={"User-Agent": USER_AGENT},
                timeout=min(self.timeout, 10.0),
            )
            if resp.status_code == 200 and "user-agent" in resp.text.lower():
                parser = RobotFileParser()
                parser.parse(resp.text.splitlines())
                return parser
        except requests.RequestException:
            pass
        finally:
            # robots 请求也计入限速，避免紧接着的首个请求没有间隔。
            self._last_request_at = time.monotonic()
        return None

    def _assert_allowed(self, url: str) -> None:
        parsed = urlparse(url)
        if parsed.scheme not in ("http", "https") or parsed.hostname != "book.douban.com":
            raise ValueError(f"只允许访问 book.douban.com：{url}")
        if any(parsed.path.startswith(prefix) for prefix in DISALLOWED_PREFIXES):
            raise ValueError(f"robots.txt 禁止路径：{parsed.path}")
        if not ALLOWED_PATH_RE.match(parsed.path):
            raise ValueError(f"不在允许的抓取路径白名单内：{parsed.path}")
        if self._robots is not None and not self._robots.can_fetch(USER_AGENT, url):
            raise ValueError(f"robots.txt 不允许抓取：{url}")

    def _wait_for_slot(self) -> None:
        if self._last_request_at is None:
            return
        interval = self.min_delay + random.uniform(0.0, self.jitter)
        remaining = interval - (time.monotonic() - self._last_request_at)
        if remaining > 0:
            time.sleep(remaining)

    def fetch(self, url: str) -> FetchResult:
        try:
            self._assert_allowed(url)
        except ValueError as exc:
            return FetchResult(url=url, reason="robots_disallowed", detail=str(exc))

        max_attempts = 3
        for attempt in range(1, max_attempts + 1):
            self._wait_for_slot()
            try:
                resp = self.session.get(url, timeout=self.timeout, allow_redirects=True)
            except requests.RequestException as exc:
                self._last_request_at = time.monotonic()
                if attempt < max_attempts:
                    continue
                return FetchResult(url=url, reason="network_error", detail=str(exc)[:200])
            self._last_request_at = time.monotonic()

            final_url = resp.url or url
            final_host = urlparse(final_url).hostname or ""
            if final_host == "accounts.douban.com":
                return FetchResult(
                    url=final_url,
                    status=resp.status_code,
                    reason="login_required",
                    detail="请求被重定向到豆瓣登录页",
                )
            if final_host == "sec.douban.com":
                return FetchResult(
                    url=final_url,
                    status=resp.status_code,
                    reason="captcha",
                    detail="请求被重定向到豆瓣安全验证页",
                )

            if resp.status_code == 429 or 500 <= resp.status_code < 600:
                if attempt < max_attempts:
                    retry_after = resp.headers.get("Retry-After", "").strip()
                    if retry_after.isdigit():
                        time.sleep(min(float(retry_after), 60.0))
                        self._last_request_at = time.monotonic()
                    continue
                return FetchResult(
                    url=url,
                    status=resp.status_code,
                    reason=f"http_{resp.status_code}",
                    detail=clean_text(resp.reason)[:200] or None,
                )

            html = resp.content.decode("utf-8", errors="replace")
            if resp.status_code == 403:
                reason = "captcha" if detect_captcha(html) else "http_403"
                return FetchResult(
                    url=url,
                    status=403,
                    reason=reason,
                    detail="HTTP 403 被拒绝" + ("（疑似验证码/反爬页）" if reason == "captcha" else ""),
                )
            if resp.status_code != 200:
                return FetchResult(
                    url=url,
                    status=resp.status_code,
                    reason=f"http_{resp.status_code}",
                    detail=clean_text(resp.reason)[:200] or None,
                )
            if detect_captcha(html):
                return FetchResult(
                    url=url,
                    status=resp.status_code,
                    reason="captcha",
                    detail="页面包含验证码/异常请求提示",
                )
            return FetchResult(url=final_url, html=html, status=200)
        return FetchResult(url=url, reason="unknown_error")


def parse_tag_page(html: str) -> list[str]:
    """解析标签页，按页面顺序返回 subject_id（去重）。"""
    soup = BeautifulSoup(html, "lxml")
    subject_ids: list[str] = []
    seen: set[str] = set()
    for li in soup.select("li.subject-item"):
        link = li.select_one("h2 a") or li.select_one("a.nbg")
        if link is None:
            continue
        match = re.search(r"/subject/(\d+)/?", link.get("href", ""))
        if not match:
            continue
        subject_id = match.group(1)
        if subject_id not in seen:
            seen.add(subject_id)
            subject_ids.append(subject_id)
    return subject_ids


def _normalize_info_key(key: str) -> str:
    return re.sub(r"\s+", "", key).upper()


def _parse_info_fields(info_node: Any) -> dict[str, str]:
    """解析 #info：按 span.pl 标签取对应值，兼容换行/嵌套 span/a 结构。"""
    if info_node is None:
        return {}
    fields: dict[str, str] = {}
    for label in info_node.select("span.pl"):
        label_text = clean_text(label.get_text(" ", strip=True))
        if not label_text:
            continue
        parent = label.parent
        # 作者/译者常包在额外的 <span> 里；出版社等直接挂在 #info 下并用 <br> 分隔。
        if parent is not None and parent is not info_node and parent.name == "span":
            value = clean_text(parent.get_text(" ", strip=True))
            value = re.sub(
                r"^\s*" + re.escape(label_text) + r"\s*[:：]?\s*", "", value, count=1
            )
        else:
            parts: list[str] = []
            for sibling in label.next_siblings:
                if getattr(sibling, "name", None) == "br":
                    break
                classes = getattr(sibling, "get", lambda _name: [])("class") or []
                if getattr(sibling, "name", None) == "span" and "pl" in classes:
                    break
                if getattr(sibling, "name", None):
                    piece = clean_text(sibling.get_text(" ", strip=True))
                else:
                    piece = clean_text(str(sibling))
                if piece:
                    parts.append(piece)
            value = clean_text(" ".join(parts))
        value = re.sub(r"^[:：]\s*", "", value).strip()
        key = _normalize_info_key(label_text.rstrip(":："))
        if key in fields and fields[key] and value:
            fields[key] = f"{fields[key]} / {value}"
        elif value or key not in fields:
            fields[key] = value
    return fields


def _extract_summary(soup: BeautifulSoup) -> str | None:
    intro = soup.select_one("#link-report .all .intro")
    if intro is None:
        intro = soup.select_one("#link-report .intro")
    if intro is None:
        og_desc = soup.select_one('meta[property="og:description"]')
        if og_desc and og_desc.get("content"):
            return clean_text(og_desc["content"]) or None
        return None
    paragraphs: list[str] = []
    for p in intro.find_all("p"):
        text = clean_text(p.get_text(" ", strip=True))
        if text and "展开全部" not in text:
            paragraphs.append(text)
    if not paragraphs:
        text = clean_text(intro.get_text(" ", strip=True))
        if text:
            paragraphs.append(text)
    return "\n".join(paragraphs) or None


def parse_subject_page(html: str, subject_id: str, source_tag: str) -> dict[str, Any]:
    """解析图书条目页为 books.jsonl 的一条记录。"""
    soup = BeautifulSoup(html, "lxml")
    title_node = soup.select_one('span[property="v:itemreviewed"]') or soup.select_one(
        "h1.title span"
    )
    title = clean_text(title_node.get_text()) if title_node else ""
    if not title:
        raise ParseError("未能解析书名（页面可能不是图书条目页）")

    fields = _parse_info_fields(soup.select_one("#info"))

    def field(*keys: str) -> str | None:
        for key in keys:
            value = fields.get(_normalize_info_key(key))
            if value:
                return value
        return None

    author = field("作者")
    translator = field("译者")
    publisher = field("出版社")
    pub_date = field("出版年", "出版时间", "出版日期")
    isbn = field("ISBN")

    publish_year: int | None = None
    if pub_date:
        year_match = re.search(r"\d{4}", pub_date)
        if year_match:
            publish_year = int(year_match.group())

    rating: float | None = None
    rating_node = soup.select_one('strong[property="v:average"]') or soup.select_one(
        "strong.rating_num"
    )
    if rating_node:
        num_match = re.search(r"\d+(?:\.\d+)?", rating_node.get_text())
        if num_match:
            rating = float(num_match.group())

    rating_count: int | None = None
    votes_node = soup.select_one('span[property="v:votes"]')
    if votes_node:
        digits = re.sub(r"\D", "", votes_node.get_text())
        if digits:
            rating_count = int(digits)
    if rating_count is None:
        people_node = soup.select_one(".rating_people")
        if people_node:
            count_match = re.search(r"(\d[\d,]*)\s*人评价", people_node.get_text())
            if count_match:
                rating_count = int(count_match.group(1).replace(",", ""))

    cover_url: str | None = None
    og_image = soup.select_one('meta[property="og:image"]')
    if og_image and og_image.get("content"):
        cover_url = og_image["content"].strip()
    if not cover_url:
        image_node = soup.select_one("#mainpic img") or soup.select_one("#mainpic a.nbg")
        if image_node:
            cover_url = (image_node.get("src") or image_node.get("href") or "").strip() or None
    if cover_url and cover_url.startswith("//"):
        cover_url = "https:" + cover_url

    summary = _extract_summary(soup)

    tags: list[str] = []
    for tag_link in soup.select("#db-tags-section a"):
        tag_text = clean_text(tag_link.get_text(" ", strip=True))
        if tag_text and tag_text not in tags:
            tags.append(tag_text)
    if not tags:
        # 2026 实测新版图书条目页已无公开的成员标签区，回退为来源标签。
        tags = [source_tag]

    return {
        "subject_id": str(subject_id),
        "title": title,
        "author": author,
        "translator": translator,
        "publisher": publisher,
        "publish_year": publish_year,
        "isbn": isbn,
        "cover_url": cover_url,
        "rating": rating,
        "rating_count": rating_count,
        "tags": tags,
        "summary": summary,
        "douban_url": build_subject_url(str(subject_id)),
        "source_tag": source_tag,
    }


def parse_comments_page(html: str) -> CommentsPage:
    """解析短评页（sort=score），返回评论列表与翻页/登录状态。"""
    soup = BeautifulSoup(html, "lxml")
    comments: list[dict[str, Any]] = []
    for li in soup.select("li.comment-item"):
        comment_id = clean_text(li.get("data-cid")) or None

        vote_node = li.select_one(".vote-count")
        vote_count = 0
        if vote_node:
            digits = re.sub(r"\D", "", vote_node.get_text())
            if digits:
                vote_count = int(digits)

        info_node = li.select_one(".comment-info")
        user_link = None
        if info_node is not None:
            user_link = info_node.select_one("a[href*='/people/']") or info_node.find("a")
        commenter = clean_text(user_link.get_text(" ", strip=True)) if user_link else None
        commenter = commenter or None

        stars_node = li.select_one(".user-stars")
        rating_label: str | None = None
        if stars_node:
            rating_label = clean_text(stars_node.get("title")) or None
            if rating_label is None:
                class_match = re.search(r"allstar(\d+)", " ".join(stars_node.get("class") or []))
                if class_match:
                    rating_label = RATING_CLASS_MAP.get(class_match.group(1))
        rating_label = rating_label or None

        time_node = li.select_one(".comment-time")
        date_text = clean_text(time_node.get_text(" ", strip=True)) if time_node else ""
        date = date_text or None

        content_node = li.select_one(".comment-content .short") or li.select_one(
            ".comment-content"
        )
        text = clean_text(content_node.get_text(" ", strip=True)) if content_node else ""
        if not text:
            continue

        if comment_id is None:
            if vote_node is not None:
                id_attr = vote_node.get("id", "")
                if id_attr.startswith("c-"):
                    comment_id = id_attr[2:]
            if comment_id is None and time_node is not None:
                id_match = re.search(r"/comment/(\d+)", time_node.get("href", ""))
                if id_match:
                    comment_id = id_match.group(1)

        comments.append(
            {
                "comment_id": comment_id,
                "text": text,
                "rating_label": rating_label,
                "vote_count": vote_count,
                "commenter": commenter,
                "date": date,
            }
        )

    next_link = None
    for link in soup.select("#paginator a"):
        if link.get("data-page") == "next" or "后页" in link.get_text():
            next_link = link
            break
    has_next = next_link is not None
    next_start: int | None = None
    if next_link is not None:
        query = parse_qs(urlparse(next_link.get("href", "")).query)
        values = query.get("start")
        if values and values[0].isdigit():
            next_start = int(values[0])

    page_text = soup.get_text(" ", strip=True)
    return CommentsPage(
        comments=comments,
        has_next=has_next,
        next_start=next_start,
        has_comment_list=bool(soup.select_one(".comment-list") or soup.select_one("#comments")),
        is_empty_message=any(marker in page_text for marker in EMPTY_COMMENT_MARKERS),
        login_hint=any(marker in page_text for marker in LOGIN_HINTS)
        or bool(soup.select_one("form[action*='accounts.douban.com']")),
    )


def load_jsonl(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    records: list[dict[str, Any]] = []
    with path.open("r", encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                # 容忍进程中断留下的残缺行
                continue
            if isinstance(obj, dict):
                records.append(obj)
    return records


def append_jsonl(path: Path, obj: dict[str, Any]) -> None:
    line = json.dumps(obj, ensure_ascii=False)
    prefix = ""
    if path.exists() and path.stat().st_size > 0:
        with path.open("rb") as handle:
            handle.seek(-1, os.SEEK_END)
            if handle.read(1) != b"\n":
                prefix = "\n"
    with path.open("a", encoding="utf-8") as handle:
        handle.write(prefix + line + "\n")
        handle.flush()


def comment_key(subject_id: str, comment_id: str | None, text: str) -> tuple[str, str]:
    if comment_id:
        return (subject_id, f"id:{comment_id}")
    return (subject_id, f"text:{text}")


class DoubanScraper:
    def __init__(
        self,
        client: DoubanClient,
        *,
        out_dir: Path,
        tags: list[str],
        books_per_tag: int,
        comments_per_book: int,
        retry_failed_comments: bool = False,
        tag_type: str = "T",
        pages_per_tag: int = 0,
    ) -> None:
        self.client = client
        self.out_dir = out_dir
        self.tags = tags
        self.books_per_tag = books_per_tag
        self.comments_per_book = comments_per_book
        self.retry_failed_comments = retry_failed_comments
        self.tag_type = tag_type
        self.pages_per_tag = pages_per_tag

        self.out_dir.mkdir(parents=True, exist_ok=True)
        self.books_path = self.out_dir / "books.jsonl"
        self.comments_path = self.out_dir / "comments.jsonl"
        self.failures_path = self.out_dir / "failures.jsonl"
        for path in (self.books_path, self.comments_path, self.failures_path):
            path.touch(exist_ok=True)

        self.done_ids: set[str] = {
            str(record.get("subject_id"))
            for record in load_jsonl(self.books_path)
            if record.get("subject_id") is not None
        }
        self.comment_keys: set[tuple[str, str]] = set()
        for record in load_jsonl(self.comments_path):
            sid = record.get("subject_id")
            if sid is None:
                continue
            cid = record.get("comment_id")
            key = comment_key(str(sid), str(cid) if cid is not None else None, str(record.get("text") or ""))
            self.comment_keys.add(key)

        self.new_books = 0
        self.skipped_books = 0
        self.comments_written = 0
        self.failure_count = 0

        self.consecutive_metadata_fetch_failures = 0
        self.consecutive_metadata_blocks = 0
        self.comment_auth_consecutive = 0
        self.comments_disabled_reason: str | None = None
        self.abort_reason: str | None = None

    def _log(self, message: str) -> None:
        print(f"[{datetime.now().strftime('%H:%M:%S')}] {message}", flush=True)

    def log_failure(
        self,
        *,
        kind: str,
        reason: str,
        subject_id: str | None = None,
        tag: str | None = None,
        url: str | None = None,
        http_status: int | None = None,
        detail: str | None = None,
        page_start: int | None = None,
    ) -> None:
        entry = {
            "timestamp": now_iso(),
            "kind": kind,
            "subject_id": subject_id,
            "tag": tag,
            "url": url,
            "reason": reason,
            "http_status": http_status,
            "detail": detail,
            "page_start": page_start,
        }
        append_jsonl(self.failures_path, entry)
        self.failure_count += 1
        target = f"subject={subject_id}" if subject_id else f"tag={tag}"
        self._log(f"失败 [{kind}] {target} reason={reason} detail={detail}")

    def _record_metadata_fetch_success(self) -> None:
        self.consecutive_metadata_fetch_failures = 0
        self.consecutive_metadata_blocks = 0

    def _record_metadata_fetch_failure(self, reason: str) -> None:
        self.consecutive_metadata_fetch_failures += 1
        if reason in BLOCK_REASONS:
            self.consecutive_metadata_blocks += 1
            if self.consecutive_metadata_blocks >= 3:
                self.abort_reason = f"连续 {self.consecutive_metadata_blocks} 次被反爬拦截（{reason}）"
        if self.abort_reason is None and self.consecutive_metadata_fetch_failures >= 5:
            self.abort_reason = (
                f"连续 {self.consecutive_metadata_fetch_failures} 次请求失败（最近：{reason}）"
            )
        if self.abort_reason is not None:
            self._log(
                f"中止抓取：{self.abort_reason}。已写入的数据会保留，稍后可重跑同一命令续抓。"
            )

    def _record_comment_auth_failure(self, reason: str) -> None:
        self.comment_auth_consecutive += 1
        if self.comment_auth_consecutive >= 2 and self.comments_disabled_reason is None:
            self.comments_disabled_reason = reason
            self._log(
                f"短评连续 {self.comment_auth_consecutive} 次因 {reason} 失败："
                "本次运行后续书目暂停请求短评页（书目元数据继续抓取）；"
                "跳过的短评会写入 failures.jsonl，之后可用 --retry-failed-comments 重试。"
            )

    def run(self) -> int:
        try:
            if self.retry_failed_comments:
                self._run_retry_failed_comments()
            else:
                self._run_crawl()
        finally:
            self._print_summary()
        return 2 if self.abort_reason else 0

    def _print_summary(self) -> None:
        self._log(
            f"汇总：新增书目 {self.new_books}，跳过已完成 {self.skipped_books}，"
            f"新增短评 {self.comments_written}，失败记录 {self.failure_count}"
        )
        if self.abort_reason:
            self._log(f"运行已中止：{self.abort_reason}")
        self._log(
            f"输出：{self.books_path} | {self.comments_path} | {self.failures_path}"
        )

    def _run_crawl(self) -> None:
        self._log(
            f"输出目录：{self.out_dir}；已有书目 {len(self.done_ids)} 本；"
            f"已有短评 {len(self.comment_keys)} 条；"
            f"限速 {self.client.min_delay:.1f}s + 抖动 0~{self.client.jitter:.1f}s"
        )
        if self.client.has_cookie:
            self._log("Cookie：已配置（不会输出到日志）")
        else:
            self._log(
                "Cookie：未配置。仍会尝试抓取短评页；若豆瓣要求登录，会记入 failures.jsonl。"
            )
        for tag in self.tags:
            if self.abort_reason is not None:
                break
            self._crawl_tag(tag)

    def _crawl_tag(self, tag: str) -> None:
        if self.pages_per_tag > 0:
            target_desc = f"前 {self.pages_per_tag} 页"
        else:
            target_desc = f"目标 {self.books_per_tag} 本"
        self._log(f"开始标签：{tag}（{target_desc}，type={self.tag_type or '空'}）")
        attempted = 0
        seen: set[str] = set()
        start = 0
        pages = 0
        books_before = self.new_books
        while self.abort_reason is None:
            if self.pages_per_tag > 0:
                if pages >= self.pages_per_tag:
                    break
            elif attempted >= self.books_per_tag:
                break
            url = build_tag_url(tag, start, self.tag_type)
            result = self.client.fetch(url)
            if not result.ok:
                reason = result.reason or "unknown_error"
                self.log_failure(
                    kind="tag_page",
                    tag=tag,
                    url=url,
                    reason=reason,
                    http_status=result.status,
                    detail=result.detail,
                )
                self._record_metadata_fetch_failure(reason)
                return
            self._record_metadata_fetch_success()
            subject_ids = parse_tag_page(result.html or "")
            if not subject_ids:
                if pages == 0:
                    self.log_failure(
                        kind="tag_page",
                        tag=tag,
                        url=url,
                        reason="parse_failure",
                        http_status=result.status,
                        detail="标签页未解析到 li.subject-item（标签不存在或页面结构变化）",
                    )
                break
            for subject_id in subject_ids:
                if self.pages_per_tag == 0 and attempted >= self.books_per_tag:
                    break
                if self.abort_reason is not None:
                    break
                if subject_id in seen:
                    continue
                seen.add(subject_id)
                attempted += 1
                if subject_id in self.done_ids:
                    self.skipped_books += 1
                    continue
                self._process_subject(subject_id, tag)
            pages += 1
            if len(subject_ids) < 20:
                break
            start += 20
        self._log(
            f"标签 {tag} 结束：共 {pages} 页 / 候选 {attempted} 本，本次新增 {self.new_books - books_before} 本"
        )

    def _process_subject(self, subject_id: str, tag: str) -> None:
        url = build_subject_url(subject_id)
        result = self.client.fetch(url)
        if not result.ok:
            reason = result.reason or "unknown_error"
            self.log_failure(
                kind="metadata",
                subject_id=subject_id,
                tag=tag,
                url=url,
                reason=reason,
                http_status=result.status,
                detail=result.detail,
            )
            self._record_metadata_fetch_failure(reason)
            return
        self._record_metadata_fetch_success()

        try:
            book = parse_subject_page(result.html or "", subject_id, tag)
        except ParseError as exc:
            self.log_failure(
                kind="metadata",
                subject_id=subject_id,
                tag=tag,
                url=url,
                reason="parse_failure",
                http_status=result.status,
                detail=str(exc),
            )
            return

        append_jsonl(self.books_path, book)
        self.done_ids.add(subject_id)
        self.new_books += 1
        self._log(
            f"书目 {subject_id} 《{book['title']}》 "
            f"评分={book['rating']} 评价数={book['rating_count']}（{tag}）"
        )

        if self.comments_per_book > 0:
            self._crawl_comments(book, tag)

    def _crawl_comments(self, book: dict[str, Any], tag: str | None) -> None:
        subject_id = str(book["subject_id"])
        if self.comments_per_book <= 0:
            return
        first_url = build_comments_url(subject_id, 0)
        if self.comments_disabled_reason is not None:
            self.log_failure(
                kind="comments",
                subject_id=subject_id,
                tag=tag,
                url=first_url,
                reason="comments_disabled",
                detail=f"本次运行已暂停短评抓取（触发原因：{self.comments_disabled_reason}）",
                page_start=0,
            )
            return

        start = 0
        rank = 0
        book_added = 0
        while rank < self.comments_per_book:
            url = build_comments_url(subject_id, start)
            result = self.client.fetch(url)
            if not result.ok:
                reason = result.reason or "unknown_error"
                self.log_failure(
                    kind="comments",
                    subject_id=subject_id,
                    tag=tag,
                    url=url,
                    reason=reason,
                    http_status=result.status,
                    detail=result.detail,
                    page_start=start,
                )
                if reason in COMMENT_AUTH_REASONS:
                    self._record_comment_auth_failure(reason)
                return

            page = parse_comments_page(result.html or "")
            if not page.comments:
                if page.login_hint:
                    detail = (
                        "Cookie 已配置但可能已失效，短评页要求登录"
                        if self.client.has_cookie
                        else "短评页要求登录（未配置 DOUBAN_COOKIE / --cookie-file）"
                    )
                    self.log_failure(
                        kind="comments",
                        subject_id=subject_id,
                        tag=tag,
                        url=url,
                        reason="login_required",
                        http_status=result.status,
                        detail=detail,
                        page_start=start,
                    )
                    self._record_comment_auth_failure("login_required")
                    return
                if page.is_empty_message or page.has_comment_list:
                    self.comment_auth_consecutive = 0
                    self._log(f"短评 {subject_id}：0 条")
                    return
                reason = "login_required" if not self.client.has_cookie else "parse_failure"
                detail = (
                    "短评页未解析到评论列表，可能缺少登录 Cookie"
                    if reason == "login_required"
                    else "短评页未解析到评论列表（可能页面结构变化）"
                )
                self.log_failure(
                    kind="comments",
                    subject_id=subject_id,
                    tag=tag,
                    url=url,
                    reason=reason,
                    http_status=result.status,
                    detail=detail,
                    page_start=start,
                )
                if reason == "login_required":
                    self._record_comment_auth_failure(reason)
                return

            self.comment_auth_consecutive = 0
            for item in page.comments:
                if rank >= self.comments_per_book:
                    break
                rank += 1
                comment_id = item.get("comment_id")
                text = str(item.get("text") or "")
                key = comment_key(subject_id, comment_id, text)
                if key in self.comment_keys:
                    continue
                record = {
                    "subject_id": subject_id,
                    "comment_id": comment_id,
                    "text": text,
                    "rating_label": item.get("rating_label"),
                    "vote_count": item.get("vote_count", 0),
                    "commenter": item.get("commenter"),
                    "date": item.get("date"),
                    "rank": rank,
                }
                append_jsonl(self.comments_path, record)
                self.comment_keys.add(key)
                self.comments_written += 1
                book_added += 1

            if rank >= self.comments_per_book or not page.has_next:
                break
            if page.next_start is not None and page.next_start > start:
                start = page.next_start
            else:
                start += 20

        self._log(f"短评 {subject_id}：新增 {book_added} 条（本次最多 {self.comments_per_book} 条）")

    def _run_retry_failed_comments(self) -> None:
        failures = load_jsonl(self.failures_path)
        books = {
            str(record.get("subject_id")): record
            for record in load_jsonl(self.books_path)
            if record.get("subject_id") is not None
        }
        ordered_ids: list[str] = []
        tags_by_id: dict[str, str | None] = {}
        for failure in failures:
            if failure.get("kind") != "comments":
                continue
            subject_id = failure.get("subject_id")
            if subject_id is None:
                continue
            subject_id = str(subject_id)
            if subject_id not in books or subject_id in tags_by_id:
                continue
            ordered_ids.append(subject_id)
            tags_by_id[subject_id] = (
                failure.get("tag") or books[subject_id].get("source_tag")
            )
        if not ordered_ids:
            self._log("failures.jsonl 中没有可重试的短评任务。")
            return
        self._log(f"从 failures.jsonl 重试短评：{len(ordered_ids)} 本")
        for subject_id in ordered_ids:
            if self.abort_reason is not None:
                break
            self._crawl_comments(books[subject_id], tags_by_id.get(subject_id))


def normalize_tags(raw_tags: list[str]) -> list[str]:
    tags: list[str] = []
    for raw in raw_tags:
        for part in re.split(r"[,，]", raw):
            tag = part.strip()
            if tag and tag not in tags:
                tags.append(tag)
    return tags


def read_cookie(cookie_file: str | None) -> str | None:
    cookie = os.environ.get("DOUBAN_COOKIE", "").strip()
    if cookie_file:
        try:
            raw = Path(cookie_file).expanduser().read_text(encoding="utf-8")
        except OSError as exc:
            raise SystemExit(f"读取 Cookie 文件失败：{exc}") from exc
        lines = [
            line.strip()
            for line in raw.splitlines()
            if line.strip() and not line.strip().startswith("#")
        ]
        text = " ".join(lines)
        if text.lower().startswith("cookie:"):
            text = text.split(":", 1)[1].strip()
        if text:
            cookie = text
    return cookie or None


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="按豆瓣图书标签采集书目元数据与高赞短评（本地参考用途）。",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument(
        "--tags",
        nargs="+",
        default=DEFAULT_TAGS,
        help="标签列表，空格或逗号分隔，如 心理学 编程 经济 历史",
    )
    parser.add_argument(
        "--tags-from-index",
        action="store_true",
        help="从 https://book.douban.com/tag/?icn=index-nav 解析 6 大分类下全部子标签，覆盖 --tags",
    )
    parser.add_argument(
        "--tag-type",
        default="T",
        choices=["T", "R", "S", ""],
        help="标签页排序：S=按评价排序，R=按出版时间，T=综合排序，空=默认综合排序",
    )
    parser.add_argument(
        "--pages-per-tag",
        type=int,
        default=0,
        help="每个标签抓取前 N 页（每页 20 本）；>0 时覆盖 --books-per-tag",
    )
    parser.add_argument(
        "--books-per-tag",
        type=int,
        default=DEFAULT_BOOKS_PER_TAG,
        help="每个标签从标签页前 N 本中采集（含已完成的跳过项）",
    )
    parser.add_argument(
        "--comments-per-book",
        type=int,
        default=DEFAULT_COMMENTS_PER_BOOK,
        help="每本书最多抓取的高赞短评数（sort=score）；设为 0 则只抓书目",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=DEFAULT_OUT_DIR,
        help="输出目录（books.jsonl / comments.jsonl / failures.jsonl）",
    )
    parser.add_argument(
        "--cookie-file",
        default=None,
        help="含豆瓣原始 Cookie 请求头的文件（优先于环境变量 DOUBAN_COOKIE）",
    )
    parser.add_argument(
        "--min-delay",
        type=float,
        default=DEFAULT_MIN_DELAY,
        help="请求最小间隔秒数，不得小于 5 秒",
    )
    parser.add_argument(
        "--jitter",
        type=float,
        default=DEFAULT_JITTER,
        help="在最小间隔上叠加的随机抖动上限（秒）",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=DEFAULT_TIMEOUT,
        help="单次 HTTP 请求超时（秒）",
    )
    parser.add_argument(
        "--retry-failed-comments",
        action="store_true",
        help="不重新爬标签页，只按 failures.jsonl 重试已入库书目的短评",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.min_delay < 5.0:
        parser.error("--min-delay 不能小于 5 秒（遵守豆瓣 robots.txt 的 Crawl-delay）")
    if args.jitter < 0:
        parser.error("--jitter 不能为负数")
    if args.books_per_tag < 1:
        parser.error("--books-per-tag 必须 >= 1")
    if args.comments_per_book < 0:
        parser.error("--comments-per-book 不能为负数")
    if args.pages_per_tag < 0:
        parser.error("--pages-per-tag 不能为负数")
    if args.timeout <= 0:
        parser.error("--timeout 必须 > 0")

    cookie = read_cookie(args.cookie_file)
    client = DoubanClient(
        cookie=cookie,
        min_delay=args.min_delay,
        jitter=args.jitter,
        timeout=args.timeout,
    )

    tags = normalize_tags(args.tags)
    if args.tags_from_index:
        index_url = f"{BASE_URL}/tag/?icn=index-nav"
        index_result = client.fetch(index_url)
        if not index_result.ok:
            print(f"标签总览页获取失败：{index_result.reason} {index_result.detail}", file=sys.stderr)
            return 2
        categories = parse_tag_index(index_result.html or "")
        args.out_dir.mkdir(parents=True, exist_ok=True)
        (args.out_dir / "tag_index.json").write_text(
            json.dumps(categories, ensure_ascii=False, indent=2), encoding="utf-8"
        )
        tags = [tag for group in categories.values() for tag in group]
        print(f"从标签总览页解析 {len(categories)} 大分类 / {len(tags)} 个子标签", flush=True)
    if not tags and not args.retry_failed_comments:
        parser.error("--tags 至少提供一个标签")

    scraper = DoubanScraper(
        client,
        out_dir=args.out_dir,
        tags=tags,
        books_per_tag=args.books_per_tag,
        comments_per_book=args.comments_per_book,
        retry_failed_comments=args.retry_failed_comments,
        tag_type=args.tag_type,
        pages_per_tag=args.pages_per_tag,
    )
    try:
        return scraper.run()
    finally:
        client.close()


if __name__ == "__main__":
    sys.exit(main())
