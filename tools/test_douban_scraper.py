"""douban_scraper 离线解析自测。运行：python3 tools/test_douban_scraper.py"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import douban_scraper as d


TAG_HTML = """
<ul class="subject-list">
  <li class="subject-item">
    <div class="pic"><a class="nbg" href="https://book.douban.com/subject/12345/"><img></a></div>
  </li>
  <li class="subject-item">
    <div class="info"><h2><a href="https://book.douban.com/subject/67890/" title="书二">书二</a></h2></div>
  </li>
  <li class="subject-item">
    <div class="info"><h2><a href="https://book.douban.com/subject/12345/" title="重复">重复</a></h2></div>
  </li>
</ul>
"""

SUBJECT_HTML = """
<!DOCTYPE html><html><head>
<meta property="og:image" content="https://img.example/cover.jpg">
</head><body>
<h1 class="title"><span property="v:itemreviewed">测试书名</span></h1>
<div id="info">
  <span>
    <span class="pl"> 作者</span>:
    <a href="/author/1">作者甲</a> / <a href="/author/2">作者乙</a>
  </span><br/>
  <span>
    <span class="pl"> 译者</span>:
    <a href="/author/3">译者甲</a>
  </span><br/>
  <span class="pl">出版社:</span>
    <a href="https://book.douban.com/press/1">测试出版社</a>
  <br>
  <span class="pl">出版时间:</span> 2021-5-1<br/>
  <span class="pl">ISBN:</span> 9780000000001<br/>
  <span class="pl">页数:</span> 200<br/>
</div>
<div id="interest_sectl">
  <strong class="ll rating_num" property="v:average"> 8.6 </strong>
  <a href="comments" class="rating_people"><span property="v:votes">12,345</span>人评价</a>
</div>
<div id="link-report">
  <span class="short"><div class="intro"><p>短简介...</p><p><a class="a_show_full">(展开全部)</a></p></div></span>
  <span class="all hidden"><div><div class="intro"><p>第一段。</p><p>第二段。</p></div></div></span>
</div>
<div id="db-tags-section"><a>心理</a><a>成长</a></div>
</body></html>
"""

COMMENTS_HTML = """
<html><body>
<div id="comments">
  <div class="comment-list score"><ul>
    <li class="comment-item" data-cid="111">
      <div class="comment">
        <h3>
          <span class="comment-vote"><span id="c-111" class="vote-count">128</span></span>
          <span class="comment-info">
            <a href="https://www.douban.com/people/u1/">用户甲</a>
            <span class="user-stars allstar50 rating" title="力荐"></span>
            <a class="comment-time" href="/comment/111/">2022-01-02 03:04:05</a>
          </span>
        </h3>
        <p class="comment-content"><span class="short">第一条短评。</span></p>
      </div>
    </li>
    <li class="comment-item" data-cid="222">
      <div class="comment">
        <h3>
          <span class="comment-vote"><span id="c-222" class="vote-count">7</span></span>
          <span class="comment-info">
            <a href="https://www.douban.com/people/u2/">用户乙</a>
            <span class="user-stars allstar30 rating"></span>
            <a class="comment-time" href="/comment/222/">2022-02-02 03:04:05</a>
          </span>
        </h3>
        <p class="comment-content"><span class="short">第二条短评。</span></p>
      </div>
    </li>
  </ul></div>
  <div id="paginator"><a href="?status=P&sort=score&start=20&limit=20" data-page="next">后页 &gt;</a></div>
</div>
</body></html>
"""

EMPTY_COMMENTS_HTML = """
<html><body><div id="comments"><p>还没有短评</p></div></body></html>
"""

LOGIN_COMMENTS_HTML = """
<html><body><div class="login-wrapper">登录后查看短评</div></body></html>
"""


def test_tag_page():
    assert d.parse_tag_page(TAG_HTML) == ["12345", "67890"]


def test_subject_page():
    book = d.parse_subject_page(SUBJECT_HTML, "12345", "心理学")
    assert book["title"] == "测试书名"
    assert book["author"] == "作者甲 / 作者乙"
    assert book["translator"] == "译者甲"
    assert book["publisher"] == "测试出版社"
    assert book["publish_year"] == 2021
    assert book["isbn"] == "9780000000001"
    assert book["cover_url"] == "https://img.example/cover.jpg"
    assert book["rating"] == 8.6
    assert book["rating_count"] == 12345
    assert book["tags"] == ["心理", "成长"]
    assert book["summary"] == "第一段。\n第二段。"
    assert book["douban_url"] == "https://book.douban.com/subject/12345/"
    assert book["source_tag"] == "心理学"

    no_tags_html = SUBJECT_HTML.replace(
        '<div id="db-tags-section"><a>心理</a><a>成长</a></div>', ""
    )
    assert d.parse_subject_page(no_tags_html, "12345", "心理学")["tags"] == ["心理学"]


def test_comments_page():
    page = d.parse_comments_page(COMMENTS_HTML)
    assert len(page.comments) == 2
    assert page.has_next and page.next_start == 20
    assert page.has_comment_list and not page.login_hint and not page.is_empty_message
    first, second = page.comments
    assert first == {
        "comment_id": "111",
        "text": "第一条短评。",
        "rating_label": "力荐",
        "vote_count": 128,
        "commenter": "用户甲",
        "date": "2022-01-02 03:04:05",
    }
    assert second["rating_label"] == "还行"
    assert second["vote_count"] == 7


def test_comment_empty_and_login_states():
    empty = d.parse_comments_page(EMPTY_COMMENTS_HTML)
    assert not empty.comments and empty.is_empty_message and empty.has_comment_list
    login = d.parse_comments_page(LOGIN_COMMENTS_HTML)
    assert not login.comments and login.login_hint and not login.has_comment_list


def test_captcha_detection():
    assert d.detect_captcha("<html>检测到有异常请求，请稍后再试</html>")
    assert d.detect_captcha('<script src="https://sec.douban.com/x.js"></script>')
    assert not d.detect_captcha("<html>正常页面</html>")


class FakeClient:
    has_cookie = False
    min_delay = 5.0
    jitter = 2.0

    def __init__(self, responses):
        self.responses = responses
        self.calls = []

    def fetch(self, url):
        self.calls.append(url)
        for pattern, result in list(self.responses):
            if pattern in url:
                if callable(result):
                    return result(url)
                return result
        return d.FetchResult(url=url, reason="unexpected_url")


def test_comment_failures_do_not_block_books_and_can_be_retried():
    import tempfile

    def make_tag_html(ids):
        return "<ul>" + "".join(
            f'<li class="subject-item"><div class="info"><h2><a href="https://book.douban.com/subject/{sid}/">{sid}</a></h2></div></li>'
            for sid in ids
        ) + "</ul>"

    login_failure = d.FetchResult(url="", html=LOGIN_COMMENTS_HTML, status=200)
    # 注意：登录提示页本身是 200，parse_comments_page 会识别 login_hint。
    subject_ok = d.FetchResult(url="", html=SUBJECT_HTML, status=200)

    with tempfile.TemporaryDirectory() as tmp:
        out_dir = Path(tmp)
        client = FakeClient(
            [
                ("/tag/", d.FetchResult(url="", html=make_tag_html(["111", "222", "333"]), status=200)),
                ("/comments/", login_failure),
                ("/subject/111/", subject_ok),
                ("/subject/222/", subject_ok),
                ("/subject/333/", subject_ok),
            ]
        )
        scraper = d.DoubanScraper(
            client,
            out_dir=out_dir,
            tags=["测试"],
            books_per_tag=10,
            comments_per_book=5,
        )
        assert scraper.run() == 0

        books = d.load_jsonl(out_dir / "books.jsonl")
        failures = d.load_jsonl(out_dir / "failures.jsonl")
        assert [b["subject_id"] for b in books] == ["111", "222", "333"]
        assert len(failures) == 3
        assert [f["reason"] for f in failures] == [
            "login_required",
            "login_required",
            "comments_disabled",
        ]
        assert d.load_jsonl(out_dir / "comments.jsonl") == []

        # 重试短评：模拟修复 Cookie 后成功返回短评页（去掉 next 链接避免翻页）。
        retry_html = COMMENTS_HTML.replace(
            '<a href="?status=P&sort=score&start=20&limit=20" data-page="next">后页 &gt;</a>',
            "",
        )
        retry_client = FakeClient(
            [("/comments/", d.FetchResult(url="", html=retry_html, status=200))]
        )
        retry_scraper = d.DoubanScraper(
            retry_client,
            out_dir=out_dir,
            tags=["测试"],
            books_per_tag=10,
            comments_per_book=5,
            retry_failed_comments=True,
        )
        assert retry_scraper.run() == 0
        comments = d.load_jsonl(out_dir / "comments.jsonl")
        assert len(comments) == 6
        assert sorted({c["subject_id"] for c in comments}) == ["111", "222", "333"]
        assert [c["rank"] for c in comments if c["subject_id"] == "111"] == [1, 2]


if __name__ == "__main__":
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for test in tests:
        test()
        print(f"PASS {test.__name__}")
    print(f"{len(tests)} tests passed")
