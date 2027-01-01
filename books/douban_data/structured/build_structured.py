#!/usr/bin/env python3
"""从豆瓣 books.jsonl + comments.jsonl 抽取结构化读书卡片 v1.1。

结构：推荐人 ***理由*** ｜ 使命 → 逻辑与依据（骨肉合并）→ 推荐为什么要读这本书。
原则：只做证据可溯的抽取，模型先验另标 knowledge_source=model_prior，不混进证据层。
"""
import argparse
import json
import math
import re
from collections import defaultdict
from pathlib import Path

COUNTRIES = {
    "美": "美国", "英": "英国", "法": "法国", "德": "德国", "日": "日本",
    "加": "加拿大", "澳": "澳大利亚", "意": "意大利", "西": "西班牙",
    "荷": "荷兰", "瑞": "瑞士", "瑞典": "瑞典", "丹": "丹麦", "挪": "挪威",
    "俄": "俄罗斯", "苏": "苏联", "奥": "奥地利", "古希腊": "古希腊",
    "古罗马": "古罗马", "印": "印度", "以": "以色列", "中": "中国",
    "巴西": "巴西", "阿根廷": "阿根廷", "爱尔兰": "爱尔兰", "波兰": "波兰",
    "捷克": "捷克", "匈牙利": "匈牙利", "土耳其": "土耳其", "韩": "韩国",
    "新加坡": "新加坡", "南非": "南非", "墨西哥": "墨西哥",
}

EMOJI = re.compile(r"[\U0001F000-\U0001FAFF\u2600-\u27BF\uFE0F\u200B]+")
DECOR = re.compile(r"^[·•◆◇💠\-\s—=]+|[·•◆◇\-\s—=]+$")
SENT_SPLIT = re.compile(r"(?<=[。！？!?；;])|(?<=\n)")
QUOTE_RE = re.compile(r"[“「\"]([^”」\"]{6,180})[”」\"]")
BOOK_RE = re.compile(r"《([^》]{2,50})》")
NUM_UNIT_RE = re.compile(
    r"\d+(?:\.\d+)?\s*(?:余?年|多?年|个月|周|天|小时|万?册|万?人|亿?人|个|种|座|次|例|项|国|家|章|卷|部分|位|名|份|篇|亿美元|万元|元|%|％|倍)"
)
CHAPTER_RE = re.compile(
    r"(?:序章|序言|导论|绪论|第[一二三四五六七八九十百零〇\d]+[章节部卷篇]|"
    r"最后一个故事|最后一篇|全书(?:共)?分[为]?[一二三四五六七八九十\d]+[大部分章节篇]|"
    r"共[一二三四五六七八九十\d]+[个]?章|Part\s*[IVX\d]+|Chapter\s*\d+)"
)
MEDIA_NAME_RE = re.compile(r"(?:报|时报|周刊|杂志|评论|观察|旁观者|每日|日报)$")
SECTION_HEADING_RE = re.compile(r"【|】|内容亮点|内容简介|各方推荐|目录|作者简介")
MISSION_KW = re.compile(r"使命|人生|根本问题|核心问题|旨在|试图回答|回答|解决|探讨|追问|揭示|帮助读者|重新思考|如何|什么是")
CONF_KW = re.compile(r"首先|其次|再次|最后|第一步|第二步|一方面|另一方面|从.{2,20}到.{2,20}|先.{2,20}再")
METHOD_KW = re.compile(r"以.{2,30}为(?:线索|视角|方法|框架|切入点|脉络)|通过.{2,30}(?:分析|梳理|讲述|拆解|呈现)|从.{2,30}出发|采用.{2,30}|方法|框架|视角|叙事|结构")
DATA_KW = re.compile(r"数据|统计|样本|调查|问卷|实验|追踪|访谈|研究表明|研究发现|临床经验|案例")
CASE_KW = re.compile(r"案例|例如|比如|包括|故事|一位|一名|某个|某位|患者|来访者|其中|事件|战役|人物")
SURVEY_KW = re.compile(r"调查|问卷|实验|统计|追踪|样本|访谈|田野|研究表明|研究发现|普查")
APHORISM_KW = re.compile(r"归根结底|归根到底|本质上|不是.{2,40}而是|必须|才是|终极|真正的|最难|一切|所有")


def load_jsonl(path):
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def clean(s):
    return DECOR.sub("", EMOJI.sub("", (s or "").replace("\r", ""))).strip()


def sentences(text):
    out = []
    for raw in SENT_SPLIT.split(text or ""):
        s = clean(raw)
        if len(s) >= 8:
            out.append(s)
    return out


def dedupe(items, limit=None):
    seen, out = set(), []
    for it in items:
        key = re.sub(r"\s+", "", it)[:80]
        if key not in seen:
            seen.add(key)
            out.append(it)
    return out[:limit] if limit else out


def trim(s, n=220):
    return s if len(s) <= n else s[:n - 1] + "…"


def country_tag(author):
    """提取作者前的国别标记，兼容 [] 【】 〔〕 ［］ 及混搭括号。"""
    if not author:
        return None
    m = re.match(r"^\s*[\[\(【（〔［]\s*([^\]\)】）〕］]+)\s*[\]\)】）〕］]", author.strip())
    if m:
        return m.group(1).strip()
    m = re.search(r"[\[\(（〔［]\s*([^\]\)】）〕］]{1,8})\s*[\]\)）〕］]", author.strip())
    return m.group(1).strip() if m else None


def parse_country(author):
    tag = country_tag(author)
    if not tag:
        return None
    for k, v in COUNTRIES.items():
        if tag == k or tag.startswith(k):
            return v
    return tag if len(tag) <= 8 else None


def parse_author_name(author):
    if not author:
        return None
    return re.sub(r"^[\[\(【（]\s*[^\]\)】）]+\s*[\]\)】）]\s*", "", author.strip())


def extract_author_background(book, summary_sents):
    author = book.get("author")
    country = parse_country(author)
    cred = [s for s in summary_sents if not s.startswith("“") and re.search(
        r"出生于|毕业于|获得|取得|曾任|现任|教授|博士|硕士|学者|作家|治疗师|心理咨询师|"
        r"从业|临床经验|研究者|记者|历史学家|经济学家|社会学|深耕|长期从事|专职|执业", s)]
    identity = None
    for s in cred:
        m = re.search(r"(?:心理治疗师|心理咨询师|精神分析学家|精神分析师|亲密关系咨询师|"
                      r"历史学家|历史作家|经济学家|社会学家|哲学家|教授|作家|记者|学者|导演|医生)", s)
        if m:
            identity = m.group(0)
            break
    cred = dedupe([trim(s.split("；")[0], 140) for s in cred], 3)
    status = "extracted" if (country or identity or cred) else "missing"
    conf = "high" if ((country or identity) and cred) else ("medium" if (country or identity or cred) else "low")
    return {
        "country": country,
        "identity": identity,
        "credentials": cred,
        "evidence": cred[:2],
        "status": status,
        "confidence": conf,
    }


def extract_recommenders(summary, comments):
    out = []

    def add(name, kind, affiliation=None, quote=None, vote_count=None, source="summary"):
        name = clean(name).replace("为中文版", "").strip()
        if not name or len(name) > 40 or SECTION_HEADING_RE.search(name):
            return
        # 人名有效性校验：排除从正文误截的句子/短语
        if not name.startswith("《"):
            if len(name) > 16 or re.search(r"[？?！!。，,、：:；;\"“”‘’（）()\[\]【】／/]", name):
                return
            if re.search(r"[的是而在了与被把将并]", name):
                return
            if re.match(r"^(?:本书|它|这|那|以及|由|核心|当代|享誉|著名|在|对|把|为|一个|一位|随着|通过|不仅|如果|为什么|我们|作者|编辑|名家|媒体|多数|众多)", name):
                return
        if any(r["name"] == name and r["kind"] == kind for r in out):
            return
        out.append({
            "name": name, "kind": kind, "affiliation": affiliation,
            "quote": trim(quote) if quote else None,
            "vote_count": vote_count, "source": source,
        })

    # 作序 / 推荐署名（非贪婪，避免把「作序」吞进人名）
    for m in re.finditer(r"(?:^|[\n·•◆])\s*([^\n·•◆。；;，,【】]{2,24}?)(?:为中文版)?(?:作序推荐|作序|倾情推荐|鼎力推荐|隆重推荐|联袂推荐|推荐)", summary):
        add(m.group(1), "作序" if "作序" in m.group(0) else "名人推荐")

    # 名家/媒体推荐行：“读罢本书，你会更善于爱。——安德鲁·所罗门，《正午之魔》作者”
    for m in re.finditer(r"([^\n\-—=]{6,120})[—–-]{2}\s*([^\n，,。；;—\-=]{2,30})(?:[，,]\s*(《[^》]+》[^。\n]{0,20}))?", summary):
        name = m.group(2)
        if name.startswith("《") and MEDIA_NAME_RE.search(name.strip("《》")):
            add(name, "媒体推荐", quote=m.group(1))
        else:
            add(name, "名人推荐", affiliation=m.group(3), quote=m.group(1))

    # 一行列出多位推荐人：“刘擎、虞云国、张帆……鼎力推荐！”
    for line in summary.splitlines():
        if re.search(r"(?:鼎力|倾情|联袂|重磅)推荐", line) and "、" in line:
            head = line.split("推荐")[0]
            for name in re.split(r"[、,，/与和]", head):
                if 2 <= len(clean(name)) <= 20:
                    add(name, "名人推荐")

    # 媒体推荐（年度图书 / 赞誉语境中出现的媒体名）
    for line in summary.splitlines():
        if re.search(r"推荐|赞誉|年度图书|书评", line):
            for media in BOOK_RE.findall(line):
                if MEDIA_NAME_RE.search(media):
                    add("《" + media + "》", "媒体推荐",
                        quote=line.split("——")[0].strip() if "——" in line else None)

    # 读者推荐（高赞正向短评）
    for c in sorted(comments, key=lambda x: -x["vote_count"]):
        if c["rating_label"] in ("力荐", "推荐") and c["vote_count"] >= 5:
            add(c["commenter"], "读者推荐", quote=c["text"],
                vote_count=c["vote_count"], source="comment")
        if sum(1 for r in out if r["kind"] == "读者推荐") >= 3:
            break
    return out


def extract_recommendation_reasons(summary, comments):
    out = []
    for line in summary.splitlines():
        s = clean(line)
        if 8 <= len(s) <= 180 and (EMOJI.search(line) or re.search(r"◆|·|年度图书|畅销|经典|推荐|赞誉", line)):
            if not re.match(r"^[\-—=]+$", s) and not s.startswith("【"):
                out.append({"text": s, "source": "summary", "attributed_to": None,
                            "vote_count": None, "stance": "positive"})
        if sum(1 for r in out if r["source"] == "summary") >= 4:
            break
    for c in sorted(comments, key=lambda x: -x["vote_count"]):
        if len(c["text"]) < 15:
            continue
        stance = "positive" if c["rating_label"] in ("力荐", "推荐", None) else "critical"
        out.append({"text": trim(c["text"], 200), "source": "comment",
                    "attributed_to": c["commenter"], "vote_count": c["vote_count"],
                    "stance": stance})
        if sum(1 for r in out if r["source"] == "comment") >= 4:
            break
    return dedupe_json(out, key=["text"], limit=9)


def dedupe_json(items, key, limit=None):
    seen, out = set(), []
    for it in items:
        k = tuple(re.sub(r"\s+", "", str(it.get(f, "")))[:80] for f in key)
        if k not in seen:
            seen.add(k)
            out.append(it)
    return out[:limit] if limit else out


def extract_mission(summary, summary_sents, comments):
    scored = []
    for i, s in enumerate(summary_sents):
        if not (12 <= len(s) <= 220):
            continue
        score = 0
        if "使命" in s:
            score += 6
        if re.search(r"人生|自我|幸福|爱|死亡|自由|意义|真实|人性|关系|命运|社会", s):
            score += 3
        if re.search(r"旨在|要解决|核心问题|根本问题|重新探讨|回答|揭示|追问|帮助|必须|要懂得", s):
            score += 3
        if i < 8:
            score += 2
        if score >= 5:
            scored.append((score, s))
    for c in sorted(comments, key=lambda x: -x["vote_count"])[:8]:
        for s in sentences(c["text"]):
            if re.search(r"核心观点|核心是|本质是|这本书(?:讲|探讨|想说)|最击中我的是|归根结底|真正想说", s) and 15 <= len(s) <= 180:
                scored.append((4, s + f"（短评：{c['commenter']}）"))
    scored.sort(key=lambda x: -x[0])
    picks = dedupe([s for _, s in scored], 2)
    status = "extracted" if picks else "missing"
    conf = "high" if picks and any("使命" in p or "核心问题" in p for p in picks) else ("medium" if picks else "low")
    return {
        "text": picks[0] if picks else None,
        "life_question": None,  # 由人工/LLM 从 mission 提炼，脚本不臆造
        "evidence": picks,
        "status": status,
        "confidence": conf,
    }


def extract_skeleton(summary, summary_sents, comments):
    method = dedupe([trim(s.split("；")[0], 180) for s in summary_sents
                     if 15 <= len(s) <= 220 and (METHOD_KW.search(s) or "咨询案例" in s)], 3)
    chapters = dedupe([trim(s, 180) for s in summary_sents if CHAPTER_RE.search(s)], 5)
    logic = dedupe([trim(s, 180) for s in summary_sents
                    if 15 <= len(s) <= 220 and CONF_KW.search(s)], 3)
    # 短评里常出现「序章 / 第二章 / 最后一篇」等分章线索
    for c in sorted(comments, key=lambda x: -x["vote_count"])[:10]:
        for s in sentences(c["text"]):
            if CHAPTER_RE.search(s) and 12 <= len(s) <= 180:
                chapters.append(trim(s) + f"（短评：{c['commenter']}）")
    chapters = dedupe(chapters, 6)
    n_ch = len(CHAPTER_RE.findall(summary)) + sum(
        len(CHAPTER_RE.findall(c["text"])) for c in comments[:10])
    if n_ch >= 3 and chapters:
        status, conf = "partial", "medium"
    elif chapters or method:
        status, conf = "partial", "low"
    else:
        status, conf = "missing", "low"
    return {
        "method": method,
        "chapter_evidence": chapters,
        "logic_chain": logic,
        "status": status,
        "confidence": conf,
        "missing": ["完整分章目录与逐章论证逻辑（需原书正文/目录）"],
    }


def extract_evidence_body(summary_sents, comments):
    data, cases, surveys, anecdotes = [], [], [], []
    for s in summary_sents:
        if 12 <= len(s) <= 240:
            if NUM_UNIT_RE.search(s):
                data.append(trim(s, 180))
            if CASE_KW.search(s):
                cases.append(trim(s, 200))
            if SURVEY_KW.search(s):
                surveys.append(trim(s, 180))
    for c in sorted(comments, key=lambda x: -x["vote_count"])[:8]:
        for s in sentences(c["text"]):
            if re.search(r"故事|案例|最后一篇|例如|有个|一位|头骨|梦中|亲历|我曾经", s) and 15 <= len(s) <= 220:
                anecdotes.append(trim(s) + f"（短评：{c['commenter']}）")
    data, cases, surveys, anecdotes = (dedupe(x, 5) for x in (data, cases, surveys, anecdotes))
    filled = sum(bool(x) for x in (data, cases, surveys, anecdotes))
    status = "partial" if filled >= 2 else ("extracted" if filled >= 1 else "missing")
    return {
        "data": data,
        "cases": cases,
        "anecdotes": anecdotes,
        "surveys": surveys,
        "status": status,
        "confidence": "medium" if filled >= 2 else ("low" if filled == 1 else "low"),
        "missing": ["原文级数据、案例、调查的具体出处与页码（需原书正文）"],
    }


def extract_one_liner(summary, summary_sents):
    lines = [clean(l) for l in summary.splitlines()]
    headline = None
    for l in lines[:8]:
        if 8 <= len(l) <= 70 and not l.startswith("【") and "*" not in l and "…" not in l and not set(l) <= set("-—=:：*"):
            headline = l
            break
    aphorisms = [s for s in summary_sents
                 if 12 <= len(s) <= 90 and APHORISM_KW.search(s)]
    aphorisms.sort(key=lambda s: (len(APHORISM_KW.findall(s)), "归根结底" in s or "必须" in s), reverse=True)
    if aphorisms:
        q = QUOTE_RE.search(aphorisms[0])
        text = clean(q.group(1)) if q else aphorisms[0]
        return {"text": text, "type": "extracted_aphorism", "evidence": headline}
    if headline:
        return {"text": headline, "type": "extracted_headline", "evidence": headline}
    if summary_sents:
        return {"text": trim(summary_sents[0], 80), "type": "extracted_sentence", "evidence": summary_sents[0]}
    return {"text": None, "type": "missing", "evidence": None}


def extract_quotations(summary, comments):
    out = []

    def add(text, source, source_label, attributed_to=None):
        t = clean(text)
        if not (12 <= len(t) <= 180):
            return
        out.append({
            "text": t,
            "attributed_to": attributed_to,
            "source": source,
            "source_label": source_label,
            "verbatim_from_source": True,
            "verify_against_book": True,
        })

    for m in QUOTE_RE.finditer(summary):
        before = summary[max(0, m.start() - 16):m.start()]
        if re.search(r"被誉为|称为|称号", before):
            continue
        tail = summary[m.end():m.end() + 60]
        attr = None
        at = re.search(r"[—–-]{2}\s*([^\n，,。；;《》]{2,30})", tail)
        if at:
            attr = at.group(1)
        add(m.group(1), "summary", "豆瓣书籍简介", attr)
    for c in sorted(comments, key=lambda x: -x["vote_count"])[:8]:
        for m in QUOTE_RE.finditer(c["text"]):
            before = c["text"][max(0, m.start() - 30):m.start()]
            attr = None
            at = re.search(r"([^\n，,。；;：:]{2,20})(?:写道|说|所写|曾写)", before)
            if at:
                attr = at.group(1)
            add(m.group(1), "comment", f"豆瓣短评（{c['commenter']}，{c['vote_count']}赞）", attr)
    return dedupe_json(out, ["text"], limit=8)


COUNTRY_LANG = {
    "美": "英语", "英": "英语", "加": "英语", "澳": "英语", "爱尔兰": "英语",
    "新西兰": "英语", "南非": "英语", "美国": "英语", "英国": "英语",
    "加拿大": "英语", "澳大利亚": "英语",
    "法": "法语", "法国": "法语", "比利时": "法语",
    "德": "德语", "德国": "德语", "奥": "德语", "奥地利": "德语", "瑞士": "德语",
    "日": "日语", "日本": "日语",
    "俄": "俄语", "苏": "俄语", "俄罗斯": "俄语",
    "意": "意大利语", "意大利": "意大利语",
    "西": "西班牙语", "西班牙": "西班牙语", "秘鲁": "西班牙语", "墨西哥": "西班牙语", "阿根廷": "西班牙语",
    "巴西": "葡萄牙语", "葡萄牙": "葡萄牙语",
    "韩": "韩语", "韩国": "韩语",
    "瑞典": "瑞典语", "丹": "丹麦语", "丹麦": "丹麦语", "挪": "挪威语", "挪威": "挪威语",
    "芬": "芬兰语", "芬兰": "芬兰语", "荷": "荷兰语", "荷兰": "荷兰语",
    "波": "波兰语", "波兰": "波兰语", "捷克": "捷克语", "匈牙利": "匈牙利语",
    "古希腊": "古希腊语", "古罗马": "拉丁语",
    "以": "希伯来语", "以色列": "希伯来语", "印": "英语", "印度": "英语",
    "土耳其": "土耳其语", "中": "中文", "中国": "中文", "明": "中文", "清": "中文",
    "越": "越南语", "越南": "越南语", "智": "西班牙语", "智利": "西班牙语",
    "葡": "葡萄牙语", "匈牙利": "匈牙利语", "匈": "匈牙利语",
    "乌拉圭": "西班牙语", "墨": "西班牙语", "哥伦比亚": "西班牙语",
    "巴勒": "阿拉伯语", "巴勒斯坦": "阿拉伯语", "阿拉伯": "阿拉伯语",
    "斯洛文尼亚": "斯洛文尼亚语", "斯洛文": "斯洛文尼亚语", "徳": "德语",
    "澳大利亚": "英语", "澳": "英语", "日本": "日语", "新": "英语",
}
# 模型先验：仅用于确定性规则无法判定的原书语种；标 knowledge_source=model_prior
AUTHOR_LANG_PRIOR = [
    ("曹雪芹", "中文", "high"), ("高鹗", "中文", "high"), ("蒲松龄", "中文", "high"),
    ("老子", "中文", "high"), ("庄周", "中文", "high"), ("司马迁", "中文", "high"),
    ("冯友兰", "中文", "high"), ("老舍", "中文", "high"), ("刘 慈欣", "中文", "high"),
    ("瞿同祖", "中文", "high"), ("蒋廷黻", "中文", "high"), ("梁建章", "中文", "high"),
    ("杨天才", "中文", "high"), ("张任之", "中文", "high"), ("李洋 主编", "中文", "high"),
    ("亚当·斯密", "英语", "high"), ("乔尔·莫基尔", "英语", "high"),
    ("迈克尔·伍德福德", "英语", "high"), ("戴维·莫斯", "英语", "medium"),
    ("戴维·M. 克雷普斯", "英语", "high"), ("弗雷德里克·米什金", "英语", "high"),
    ("弗雷德里克·S·米什金", "英语", "high"), ("威廉•鲍莫尔", "英语", "high"),
    ("杰弗里·霍奇森", "英语", "high"), ("奥利弗·E.威廉姆森", "英语", "high"),
    ("A.P.瑟尔沃", "英语", "high"), ("约瑟夫.J.卢斯亚尼", "英语", "high"),
    ("珍·罗伯兹", "英语", "high"), ("贝姬·肯尼迪", "英语", "high"),
    ("泰勒•本-沙哈尔", "英语", "medium"), ("马克·威廉姆斯", "英语", "medium"),
    ("约翰·蒂斯代尔", "英语", "high"), ("加文·德·贝克尔", "英语", "high"),
    ("阿尔·斯维加特", "英语", "high"), ("J.多因·法默", "英语", "high"),
    ("弗兰克·C.凯尔", "英语", "high"), ("哈维·拉特纳", "英语", "high"),
    ("琳恩·弗里德曼-盖尔", "英语", "high"), ("彼得．列文", "英语", "high"),
    ("谢丽尔·马蒂利", "英语", "high"), ("斯科特·沃尔特曼", "英语", "high"),
    ("帕特里克·W. 加尔布雷思", "英语", "high"), ("麦克·布洛维", "英语", "high"),
    ("乔纳森·H.特纳", "英语", "high"), ("西莫斯·可汗", "英语", "high"),
    ("大卫·格雷伯", "英语", "high"), ("托马斯·博伊斯", "英语", "high"),
    ("大卫·格鲁姆", "英语", "high"), ("詹姆斯·克利尔", "英语", "high"),
    ("乔治·马丁", "英语", "high"), ("艾琳·亨特", "英语", "high"),
    ("玛格丽特.米切尔", "英语", "high"), ("米切尔", "英语", "high"),
    ("史蒂芬．金", "英语", "high"), ("蒙哥马利", "英语", "high"),
    ("简·奥斯汀", "英语", "high"), ("乔治·奥威尔", "英语", "high"),
    ("雷·布雷德伯里", "英语", "high"), ("羅伯．麥肯曼", "英语", "medium"),
    ("澳大利亚新哲人编辑部", "英语", "high"), ("戴维·赫尔曼", "英语", "high"),
    ("阎云翔", "英语", "medium"), ("科大卫", "英语", "medium"),
    ("马克思", "德语", "high"), ("莱因哈特•布兰特", "德语", "medium"),
    ("约翰娜·施皮里", "德语", "high"), ("茨威格", "德语", "high"),
    ("让·保罗·萨特", "法语", "high"), ("莫里斯·梅洛-庞蒂", "法语", "high"),
    ("吉尔·德勒兹", "法语", "high"), ("菲利克斯·加塔利", "法语", "high"),
    ("雨果", "法语", "high"), ("大仲马", "法语", "high"),
    ("安东尼·德·圣-埃克苏佩里", "法语", "high"), ("皮耶·布赫迪厄", "法语", "high"),
    ("布赫迪厄", "法语", "high"), ("布迪厄", "法语", "high"),
    ("蒂法恩·里維埃", "法语", "high"), ("雅歌塔‧克里斯多", "法语", "medium"),
    ("尤瑟娜", "法语", "high"),
    ("契诃夫", "俄语", "high"), ("陀思妥耶夫斯基", "俄语", "high"),
    ("托尔斯泰", "俄语", "high"), ("列夫.托尔斯泰", "俄语", "high"),
    ("布尔加科夫", "俄语", "high"),
    ("加西亚·马尔克斯", "西班牙语", "high"), ("馬奎斯", "西班牙语", "high"),
    ("賈西亞·馬奎斯", "西班牙语", "high"), ("哈维尔·米莱", "西班牙语", "high"),
    ("爱德华多·加莱亚诺", "西班牙语", "high"),
    ("戴维·J.P.菲利普斯", "瑞典语", "high"),
    ("斯拉沃热·齐泽克", "斯洛文尼亚语", "high"), ("穆拉登·多拉", "斯洛文尼亚语", "high"),
    ("韓江", "韩语", "high"),
    ("八木仁平", "日语", "high"), ("结城浩", "日语", "high"),
    ("黑田明伸", "日语", "high"), ("黑田俊雄", "日语", "high"), ("羽田正", "日语", "high"),
    ("日本《朝日新闻》采访组", "日语", "high"), ("大森 望", "日语", "high"),
    ("马可·奥勒留", "古希腊语", "medium"),
    ("艾里希·弗洛姆", "德语", "high"), ("弗洛姆", "德语", "high"),
    ("戴倫·艾塞默魯", "英语", "high"), ("賽門·強森", "英语", "high"),
    ("迈克尔.波特", "英语", "high"), ("杰克.特劳特", "英语", "high"),
    ("拉斯·特维德", "英语", "medium"), ("李家杰", "中文", "medium"),
    # 文学经典与东亚作者（模型先验）
    ("鸟山明", "日语", "high"), ("鳥山明", "日语", "high"), ("手塚治虫", "日语", "high"),
    ("安房直子", "日语", "high"), ("宫泽贤治", "日语", "high"), ("宮澤賢治", "日语", "high"),
    ("乙一", "日语", "high"), ("三浦紫苑", "日语", "high"), ("三島由紀夫", "日语", "high"),
    ("三岛由纪夫", "日语", "high"), ("藤子·F·不二雄", "日语", "high"), ("坂元裕二", "日语", "high"),
    ("村上春树", "日语", "high"), ("村上春樹", "日语", "high"), ("东野圭吾", "日语", "high"),
    ("東野圭吾", "日语", "high"), ("太宰治", "日语", "high"), ("夏目漱石", "日语", "high"),
    ("芥川龙之介", "日语", "high"), ("川端康成", "日语", "high"), ("大江健三郎", "日语", "high"),
    ("安徒生", "丹麦语", "high"), ("莎士比亚", "英语", "high"),
    ("泰戈尔", "孟加拉语", "medium"), ("罗宾德拉纳特·泰戈尔", "孟加拉语", "medium"),
    ("加缪", "法语", "high"), ("阿尔贝·加缪", "法语", "high"),
    ("波德莱尔", "法语", "high"), ("普鲁斯特", "法语", "high"), ("福楼拜", "法语", "high"),
    ("巴尔扎克", "法语", "high"), ("左拉", "法语", "high"), ("凡尔纳", "法语", "high"),
    ("普希金", "俄语", "high"), ("果戈理", "俄语", "high"), ("屠格涅夫", "俄语", "high"),
    ("契诃夫", "俄语", "high"), ("格林兄弟", "德语", "high"), ("歌德", "德语", "high"),
    ("席勒", "德语", "high"), ("卡夫卡", "德语", "high"), ("黑塞", "德语", "high"),
    ("纪伯伦", "英语", "medium"), ("张岱", "中文", "high"), ("汪曾祺", "中文", "high"),
    ("鲁迅", "中文", "high"), ("张爱玲", "中文", "high"), ("沈从文", "中文", "high"),
    ("夏宇", "中文", "high"),
    ("钱钟书", "中文", "high"), ("王小波", "中文", "high"), ("余华", "中文", "high"),
    ("米兰·昆德拉", "捷克语", "high"), ("塞万提斯", "西班牙语", "high"),
    ("但丁", "意大利语", "high"), ("荷马", "古希腊语", "high"),
    ("柏拉图", "古希腊语", "high"), ("亚里士多德", "古希腊语", "high"),
]

# 模型先验：仅补齐确定性抽取为空的知名作者背景
AUTHOR_BG_PRIOR = [
    ("曹雪芹", "中国", "清代小说家", ["《红楼梦》作者，出身江宁织造曹家，历经家道中落"]),
    ("蒲松龄", "中国", "清代文学家", ["《聊斋志异》作者，屡试不第，以设馆教书为生"]),
    ("司马迁", "中国", "西汉史学家", ["《史记》作者，曾任太史令，遭宫刑后发愤著书"]),
    ("老子", "中国", "先秦思想家", ["道家创始人，《道德经》作者"]),
    ("庄周", "中国", "先秦思想家", ["道家代表人物，《庄子》作者"]),
    ("冯友兰", "中国", "哲学家", ["北京大学教授，中国哲学史研究奠基者之一"]),
    ("老舍", "中国", "现代作家", ["《骆驼祥子》《四世同堂》作者，以北京方言写作著称"]),
    ("刘 慈欣", "中国", "科幻作家", ["《三体》作者，中国科幻代表作家"]),
    ("马克思", "德国", "哲学家、经济学家", ["《资本论》《1844年经济学哲学手稿》作者，马克思主义创始人"]),
    ("亚当·斯密", "英国", "经济学家", ["《国富论》作者，古典经济学奠基人"]),
    ("尼采", "德国", "哲学家", ["《查拉图斯特拉如是说》作者，19世纪德语哲学代表人物"]),
    ("茨威格", "奥地利", "作家", ["以心理刻画与传记写作著称，《人类群星闪耀时》作者"]),
    ("弗洛姆", "德国", "哲学家、精神分析学家", ["《爱的艺术》作者，法兰克福学派代表人物"]),
    ("契诃夫", "俄国", "作家、剧作家", ["短篇小说与戏剧大师，以《变色龙》《樱桃园》等著称"]),
    ("陀思妥耶夫斯基", "俄国", "作家", ["《卡拉马佐夫兄弟》《罪与罚》作者，深挖人性与信仰"]),
    ("托尔斯泰", "俄国", "作家", ["《战争与和平》《安娜·卡列尼娜》作者"]),
    ("布尔加科夫", "苏联", "作家", ["《大师和玛格丽特》作者，作品长期遭禁，身后成名"]),
    ("雨果", "法国", "作家", ["《悲惨世界》《巴黎圣母院》作者，浪漫主义文学代表"]),
    ("大仲马", "法国", "作家", ["《基督山伯爵》《三个火枪手》作者"]),
    ("萨特", "法国", "哲学家、作家", ["《存在与虚无》作者，存在主义代表人物"]),
    ("梅洛-庞蒂", "法国", "哲学家", ["《知觉现象学》作者，现象学与身体哲学代表"]),
    ("德勒兹", "法国", "哲学家", ["《反俄狄浦斯》《运动-影像》作者，后结构主义代表"]),
    ("加西亚·马尔克斯", "哥伦比亚", "作家", ["《百年孤独》作者，魔幻现实主义代表"]),
    ("简·奥斯汀", "英国", "作家", ["《傲慢与偏见》作者，18—19世纪英国小说家"]),
    ("乔治·奥威尔", "英国", "作家", ["《一九八四》《动物农场》作者，政治寓言作家"]),
    ("米切尔", "美国", "作家", ["《飘》作者"]),
    ("乔治·马丁", "美国", "作家", ["《冰与火之歌》作者，奇幻文学代表"]),
    ("史蒂芬．金", "美国", "作家", ["恐怖与 suspense 小说代表作家，《四季奇谭》作者"]),
    ("韓江", "韩国", "作家", ["《素食者》《少年来了》作者，2024年诺贝尔文学奖得主"]),
    ("齐泽克", "斯洛文尼亚", "哲学家", ["拉康派精神分析与意识形态批判代表学者"]),
    ("布赫迪厄", "法国", "社会学家", ["《区判》作者，提出惯习、场域与文化资本理论"]),
    ("戴维·J.P.菲利普斯", "瑞典", "沟通专家", ["瑞典知名沟通专家，以抑郁症自救经历写出《情绪鸡尾酒》"]),
    ("詹姆斯·克利尔", "美国", "习惯研究作家", ["《掌控习惯》作者"]),
    ("米塞斯", "奥地利", "经济学家", ["《人的行为》作者，奥地利学派代表"]),
    ("加莱亚诺", "乌拉圭", "作家、记者", ["《拉丁美洲被切开的血管》作者"]),
    ("圣-埃克苏佩里", "法国", "作家、飞行员", ["《小王子》作者"]),
    ("大卫·格雷伯", "美国", "人类学家", ["《毫无意义的工作》作者，无政府主义与债务研究代表"]),
    ("阎云翔", "美国", "人类学家", ["《礼物的流动》《私人生活的变革》作者，研究中国乡村社会"]),
]

MAJOR_LANGUAGES = [
    "中文", "英语", "日语", "法语", "德语", "俄语", "西班牙语", "意大利语",
    "韩语", "葡萄牙语", "古希腊语", "拉丁语", "阿拉伯语", "希伯来语",
    "瑞典语", "荷兰语", "波兰语", "其他", "未确定",
]


def detect_language(book):
    """原书语种 + 本版语种：按作者国别、译者、标题文字判定，不臆造。"""
    title = book.get("title") or ""
    author = book.get("author") or ""
    translated = bool(book.get("translator"))
    tag = country_tag(author)
    country_lang = COUNTRY_LANG.get(tag)
    if re.search(r"[\u3040-\u30ff]", title):
        edition = "日文"
    elif re.search(r"[\uac00-\ud7af]", title):
        edition = "韩文"
    elif re.search(r"[\u4e00-\u9fff]", title):
        edition = "中文"
    elif re.search(r"[A-Za-z]", title):
        edition = "英文/原文"
    else:
        edition = "未确定"

    basis = []
    if country_lang:
        basis.append("author_country")
    if translated:
        basis.append("translator_present")
    if edition != "中文":
        basis.append("title_script")

    original = country_lang or "未确定"
    confidence = "medium"
    ks = "source_data"
    # 先验优先于宽泛的文字脚本启发式（如「皮耶·布赫迪厄(Pierre Bourdieu)」应为法语）
    if not country_lang:
        for pat, lang, conf in AUTHOR_LANG_PRIOR:
            if pat in author:
                original, confidence, ks = lang, conf, "model_prior"
                basis.append("model_prior")
                break

    if original == "未确定":
        if not country_lang and not translated and edition == "中文":
            original, confidence = "中文", "high"
            basis.append("no_translator")
        elif not country_lang and edition in ("日文", "韩文"):
            original = "日语" if edition == "日文" else "韩语"
            confidence = "medium"
        elif not country_lang and edition == "英文/原文" and not re.search(r"[\u4e00-\u9fff]", author):
            original, confidence = "英语", "medium"
        elif not country_lang and re.search(r"[\uac00-\ud7af]", author):
            original, confidence = "韩语", "high"
        elif not country_lang and re.search(r"[\u3040-\u30ff]", author):
            original, confidence = "日语", "high"
        elif not country_lang and re.search(r"[A-Za-z]{4,}", author) and not re.search(r"[\u4e00-\u9fff]", author):
            original, confidence = "英语", "medium"
        elif not country_lang and re.match(
            r"^(?:冈田|佐藤|铃木|高桥|田中|伊藤|渡边|山本|中村|小林|加藤|吉田|山田|佐佐木|山口|松本|井上|木村|林|齐藤|藤原|大野|小野|村上|三岛|太宰|夏目|芥川|谷崎|川端|大江)", author):
            original, confidence = "日语", "medium"
    if country_lang and (translated or edition == "中文"):
        confidence = "high" if tag not in ("瑞士", "印", "以色列", "南非", "以") else "medium"
    if original == "未确定":
        st = book.get("source_tag")
        if st == "日本文学":
            original, confidence = "日语", "medium"
            basis.append("source_tag")
        elif st == "中国文学":
            original, confidence = "中文", "medium"
            basis.append("source_tag")

    if original == "中文" and country_lang == "中文":
        translated = False
    elif original and original != "中文" and edition == "中文":
        translated = True
    return {
        "original": original or "未确定",
        "edition": edition,
        "translated": translated,
        "basis": basis,
        "confidence": confidence,
        "knowledge_source": ks,
    }


def enrich_author_background(ab, author):
    """源数据为空时，用模型先验补齐知名作者背景并标来源。"""
    if ab["status"] != "missing" or not author:
        return ab
    for pat, country, identity, credentials in AUTHOR_BG_PRIOR:
        if pat in author:
            ab.update({
                "country": country, "identity": identity,
                "credentials": credentials, "evidence": credentials,
                "knowledge_source": "model_prior", "verify_status": "needs_check",
                "status": "extracted", "confidence": "medium",
            })
            return ab
    return ab


def genre_mode_of(book):
    tags = set(book.get("tags") or []) | {book.get("source_tag")}
    if tags & {"小说", "文学", "外国文学", "日本文学", "中国文学", "散文", "随笔",
               "诗歌", "童话", "儿童文学", "名著", "古典文学", "经典"}:
        return "literary"
    return "argumentative"


def pair_recommendations(summary, comments):
    """推荐人与理由配对：推荐人 ***理由***；保留正反立场。"""
    recs = extract_recommenders(summary, comments)
    reasons = [r for r in extract_recommendation_reasons(summary, comments) if r["source"] == "comment"]
    out = []
    for r in recs:
        reason = r.get("quote") or (
            f"作序推荐（简介未附具体序文）" if r["kind"] == "作序" else "推荐本书"
        )
        out.append({
            "recommender": r["name"], "kind": r["kind"], "affiliation": r["affiliation"],
            "reason": trim(clean(reason.split("。")[0]), 90),
            "vote_count": r["vote_count"], "source": r["source"], "stance": "positive",
        })
    # 出版方作为推荐人（简介首屏卖点）
    pub_reasons = [r["text"] for r in extract_recommendation_reasons(summary, comments)
                   if r["source"] == "summary"][:3]
    if pub_reasons:
        out.insert(0, {
            "recommender": "出版方/编辑", "kind": "出版方", "affiliation": None,
            "reason": trim(pub_reasons[0], 90), "vote_count": None,
            "source": "summary", "stance": "positive",
        })
    # 高赞差评作为反方理由
    for c in sorted(comments, key=lambda x: -x["vote_count"]):
        if c["rating_label"] in ("较差", "很差") and len(c["text"]) >= 15:
            out.append({
                "recommender": c["commenter"], "kind": "读者推荐", "affiliation": None,
                "reason": trim(clean(c["text"].split("。")[0]), 90),
                "vote_count": c["vote_count"], "source": "comment", "stance": "critical",
            })
            break
    return dedupe_json(out, ["recommender", "reason"], limit=12)


def extract_logic_and_evidence(summary, summary_sents, comments, genre_mode):
    """骨肉合并：每一步逻辑紧跟其依据；文学书改为大白话故事线。"""
    sk = extract_skeleton(summary, summary_sents, comments)
    body = extract_evidence_body(summary_sents, comments)
    steps = []
    if genre_mode == "literary":
        bullets = [clean(l) for l in summary.splitlines()
                   if 10 <= len(clean(l)) <= 110 and not clean(l).startswith("【")]
        for i, b in enumerate(bullets[:4], 1):
            steps.append({
                "step": i, "logic": trim(b, 90),
                "evidence": dedupe([trim(b, 120)] + body["cases"][:1], 2),
                "evidence_kinds": ["text"],
                "knowledge_source": "source_data",
            })
    else:
        for i, m in enumerate(sk["method"][:2], 1):
            steps.append({
                "step": i, "logic": trim(m, 100),
                "evidence": dedupe(body["data"][:2] + body["cases"][:1], 3),
                "evidence_kinds": ["data", "case"],
                "knowledge_source": "source_data",
            })
        for j, ch in enumerate(sk["chapter_evidence"][:3], len(steps) + 1):
            steps.append({
                "step": j, "logic": trim(ch.split("（短评")[0], 100),
                "evidence": [trim(ch, 160)],
                "evidence_kinds": ["case", "anecdote"],
                "knowledge_source": "source_data",
            })
    if not steps and body["cases"]:
        steps.append({
            "step": 1, "logic": trim(body["cases"][0], 90),
            "evidence": dedupe(body["data"][:2] + body["cases"][:2], 3),
            "evidence_kinds": ["data", "case"], "knowledge_source": "source_data",
        })
    return steps


def extract_why_read(summary, summary_sents, comments):
    """推荐为什么要读这本书：收益 + 适配边界（收益来自简介，边界来自低分短评）。"""
    one = extract_one_liner(summary, summary_sents)
    fit = one["text"] or None
    not_fit = None
    for c in sorted(comments, key=lambda x: -x["vote_count"]):
        if c["rating_label"] in ("较差", "很差", "还行") and len(c["text"]) >= 15:
            not_fit = trim(clean(c["text"].split("。")[0]), 110) + f"（短评：{c['commenter']}）"
            break
    return {
        "text": fit,
        "fit_for": fit or "",
        "not_fit_for": not_fit or "",
        "evidence": ([fit] if fit else []) + ([not_fit] if not_fit else []),
        "knowledge_source": "source_data",
        "status": "extracted" if fit else "missing",
    }


class LibraryIndex:
    def __init__(self, books):
        self.by_id = {b["subject_id"]: b for b in books}
        self.by_title = defaultdict(list)
        for b in books:
            self.by_title[self.norm(b["title"])].append(b)

    @staticmethod
    def norm(t):
        return re.sub(r"[\s（）()：:《》·\-—第\d+版]", "", (t or "").lower())

    def by_domain(self, source_tag, exclude_id, focus_text="", focus_tags=None, self_title=""):
        focus = set(re.findall(r"[\u4e00-\u9fff]{2,3}", focus_text)) if focus_text else set()
        focus_tags = set(focus_tags or [])
        self_norm = self.norm(self_title) if self_title else ""
        scored = []
        for b in self.by_id.values():
            if b["subject_id"] == exclude_id or b["source_tag"] != source_tag:
                continue
            if self_norm and self.norm(b["title"]) == self_norm:
                continue
            r, n = b.get("rating"), b.get("rating_count") or 0
            if not r or n < 30:
                continue
            vocab = set(re.findall(r"[\u4e00-\u9fff]{2,3}", (b["title"] or "") + (b.get("summary") or "")[:400]))
            overlap = len(focus & vocab)
            tag_bonus = len(focus_tags & set(b.get("tags") or []))
            score = float(r) * math.log10(n + 10) * (1 + min(overlap, 8) * 0.12 + min(tag_bonus, 4) * 0.2)
            scored.append((score, b))
        scored.sort(key=lambda x: -x[0])
        picked, seen = [], set()
        for _, b in scored:
            key = self.norm(b["title"])[:10]
            if key in seen:
                continue
            seen.add(key)
            picked.append(b)
            if len(picked) >= 6:
                break
        return picked


def extract_related_classics(book, summary, comments, comments_by_id, lib):
    out = []
    texts = [summary] + [c["text"] for c in comments_by_id.get(book["subject_id"], [])[:10]]
    mentioned = []
    for t in texts:
        for title in BOOK_RE.findall(t or ""):
            if lib.norm(title) == lib.norm(book["title"]) or MEDIA_NAME_RE.search(title):
                continue
            matches = lib.by_title.get(lib.norm(title), [])
            if matches:
                m = matches[0]
                out.append({"title": m["title"], "author": m.get("author"),
                            "subject_id": m["subject_id"],
                            "relation": "书中/评论中显式提及（本库收录）",
                            "source": "mentioned_in_text", "confidence": "high"})
            else:
                mentioned.append(title)
    for title in dedupe(mentioned, 4):
        out.append({"title": title, "author": None, "subject_id": None,
                    "relation": "文本中显式提及（本库未收录，可作外部底座）",
                    "source": "mentioned_in_text", "confidence": "medium"})
    focus_text = (book["title"] or "") + (summary or "")[:600] + "".join(c["text"] for c in comments[:5])
    for m in lib.by_domain(book["source_tag"], book["subject_id"], focus_text,
                           focus_tags=book.get("tags"), self_title=book["title"]):
        if any(r["subject_id"] == m["subject_id"] for r in out):
            continue
        out.append({"title": m["title"], "author": m.get("author"),
                    "subject_id": m["subject_id"],
                    "relation": f"同域（{book['source_tag']}）高评分高热度经典，待按具体问题校准",
                    "source": "library_auto", "confidence": "low"})
    return dedupe_json(out, ["title"], limit=10)


def build_card(book, comments_by_id, lib):
    summary = book.get("summary") or ""
    ss = sentences(summary)
    comments = sorted(comments_by_id.get(book["subject_id"], []), key=lambda x: -x["vote_count"])
    mode = genre_mode_of(book)
    lang = detect_language(book)
    ab = enrich_author_background(extract_author_background(book, ss), book.get("author"))
    ab.setdefault("knowledge_source", "source_data")
    recs = pair_recommendations(summary, comments)
    mission = extract_mission(summary, ss, comments)
    mission["knowledge_source"] = "source_data"
    steps = extract_logic_and_evidence(summary, ss, comments, mode)
    why = extract_why_read(summary, ss, comments)
    related = extract_related_classics(book, summary, comments, comments_by_id, lib)
    quotes = extract_quotations(summary, comments)
    uses_prior = (lang["knowledge_source"] == "model_prior" or ab["knowledge_source"] == "model_prior")
    comp = {
        "language": "extracted" if lang["original"] != "未确定" else "partial",
        "author_background": ab["status"],
        "recommendations": "extracted" if recs else "missing",
        "mission": mission["status"],
        "logic_and_evidence": "extracted" if steps else "missing",
        "why_read": why["status"],
        "related_classics": "extracted" if related else "missing",
        "quotations": "extracted" if quotes else "missing",
    }
    return {
        "schema_version": "1.2",
        "subject_id": book["subject_id"],
        "title": book["title"],
        "author": book.get("author"),
        "translator": book.get("translator"),
        "publisher": book.get("publisher"),
        "publish_year": book.get("publish_year"),
        "isbn": book.get("isbn"),
        "rating": book.get("rating"),
        "rating_count": book.get("rating_count"),
        "tags": book.get("tags") or [],
        "source_tag": book.get("source_tag"),
        "douban_url": book.get("douban_url"),
        "cover_url": book.get("cover_url"),
        "knowledge_source": "hybrid" if uses_prior else "source_data",
        "verify_status": "needs_check" if uses_prior else "verified",
        "language": lang,
        "author_background": ab,
        "recommendations": recs,
        "essence": {
            "genre_mode": mode,
            "mission": mission,
            "logic_and_evidence": steps,
            "why_read": why,
        },
        "related_classics": related,
        "quotations": quotes,
        "provenance": {
            "sources": ["books.jsonl:summary"] + (["comments.jsonl"] if comments else []),
            "comment_count": len(comments),
            "summary_chars": len(summary),
            "completeness": comp,
            "needs_full_text": [
                "完整分章目录与逐章论证逻辑（逻辑+依据）",
                "原文级数据/案例/出处与页码",
                "名言名句原文校对与归属",
                "使命、推荐为什么要读的大白话人工/LLM 打磨",
            ],
        },
    }


def main():
    root = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser()
    ap.add_argument("--books", default=str(root / "books.jsonl"))
    ap.add_argument("--comments", default=str(root / "comments.jsonl"))
    ap.add_argument("--only-subject", help="只处理某本 subject_id 并打印 JSON")
    ap.add_argument("--limit", type=int, help="只处理前 N 本")
    ap.add_argument("--out", help="输出 JSONL 路径；未指定则打印到 stdout")
    ap.add_argument("--pretty", action="store_true", help="美化输出（单本或少量时）")
    args = ap.parse_args()

    books = load_jsonl(args.books)
    lib = LibraryIndex(books)
    cby = defaultdict(list)
    for c in load_jsonl(args.comments):
        cby[c["subject_id"]].append(c)

    if args.only_subject:
        book = next((b for b in books if b["subject_id"] == args.only_subject), None)
        if not book:
            raise SystemExit(f"subject_id not found: {args.only_subject}")
        cards = [build_card(book, cby, lib)]
    else:
        cards = [build_card(b, cby, lib) for b in books[:args.limit]]

    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            for c in cards:
                f.write(json.dumps(c, ensure_ascii=False) + "\n")
        print(f"wrote {len(cards)} cards -> {args.out}")
    elif args.pretty:
        print(json.dumps(cards[0] if len(cards) == 1 else cards, ensure_ascii=False, indent=2))
    else:
        for c in cards:
            print(json.dumps(c, ensure_ascii=False))


if __name__ == "__main__":
    main()
