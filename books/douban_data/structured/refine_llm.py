#!/usr/bin/env python3
"""L2 LLM 精修：对 L1 卡片逐本重写「内容要领」等弱字段。

用法（OpenAI-compatible，如 DeepSeek）：
  DEEPSEEK_API_KEY=sk-... python3 refine_llm.py --out ../books_structured_l2.jsonl --workers 20

特性：逐本 checkpoint（断点续跑）、严格 JSON 解析、失败重试、模型层单独标注，
不修改 L1 证据字段；输出可直接按 subject_id 合并回主卡片。
"""
import argparse
import json
import os
import re
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

SYSTEM = """你是资深图书编辑，按用户既定口径把一本书的豆瓣简介与短评精修为结构化卡片。
铁律：
1. 只依据给定材料做忠实提炼与大白话重写，不得编造书中未提及的章节、数字、实验、案例或逐字名言。
2. 书名/作者/推荐人/推荐语/短评可引用；推断性内容必须在字段内注明「[推断]」。
3. 使命=一句话回答「这本书要解决什么人生/现实大问题」。
4. 逻辑与依据=3~5步「逻辑→依据」合并，每步先说方法/故事推进，再紧跟材料中的数字、案例、逸闻、文本句或读者回响，并标注来源（简介/短评·用户名）。
5. 文学/小说/诗歌/童话用大白话故事线，禁用「意象推进」「符号学」等术语；论说书用论点推进。
6. 推荐为什么要读=给具体收益 + 一句「谁可能不适合」（优先参考低分短评）。
7. 名言只收材料中带引号的原句或明确标注的转述，标注来源；材料中没有就留空数组。
8. 推荐人***理由***=每条「推荐人 + 理由」，保留至少一条反方短评。
9. 语种：作者国籍 ≠ 写作语种（如巴西作者用英语写作、印度作者用英语写作）；无把握标「未确定」。
输出严格 JSON，不要 Markdown 代码块。"""

USER_TMPL = """书名：{title}
作者：{author}｜译者：{translator}｜出版：{publisher} {year}
标签：{tags}｜豆瓣评分：{rating}（{rating_count}人）｜L1判定语种：{lang}

【豆瓣简介】
{summary}

【短评（按赞数降序）】
{comments}

请输出 JSON：
{{
  "language": {{"original": "中文|英语|日语|法语|德语|俄语|西班牙语|其他|未确定", "basis": "一句话说明"}},
  "author_background": {{"country": "国家或不填", "identity": "身份或不填", "credentials": ["资历句", "..."]}},
  "recommendations": [{{"recommender": "姓名", "reason": "理由（≤60字）", "stance": "positive|critical", "source": "summary|comment"}}],
  "mission": {{"text": "一句话使命", "evidence": ["来源句"]}},
  "genre_mode": "argumentative|literary",
  "logic_and_evidence": [{{"step": 1, "logic": "大白话逻辑/故事推进", "evidence": ["依据（含来源）"]}}],
  "why_read": {{"text": "推荐为什么要读", "fit_for": "适合谁", "not_fit_for": "不适合谁"}},
  "related_classics": [{{"title": "书名", "author": "作者或空", "relation": "按什么问题补这个底座"}}],
  "quotations": [{{"text": "原句或明确转述", "attributed_to": "归属或空", "source": "summary|comment"}}]
}}"""


def chat_json(payload, api_key, base_url, model, retries=3):
    url = base_url.rstrip("/") + "/chat/completions"
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    for attempt in range(retries):
        req = urllib.request.Request(url, data=body, headers={
            "Authorization": "Bearer " + api_key,
            "Content-Type": "application/json",
        })
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            text = data["choices"][0]["message"]["content"].strip()
            text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text)
            return json.loads(text)
        except Exception as e:
            if attempt == retries - 1:
                raise
            time.sleep(2 ** attempt)
    return None


def build_prompt(card, book, comments):
    cmt = "\n".join(f"- [{c['vote_count']}赞|{c['rating_label']}|{c['commenter']}] {c['text']}"
                    for c in comments[:12])
    return USER_TMPL.format(
        title=card["title"], author=card.get("author") or "",
        translator=card.get("translator") or "", publisher=card.get("publisher") or "",
        year=card.get("publish_year") or "", tags="/".join(card.get("tags") or []),
        rating=card.get("rating") or "", rating_count=card.get("rating_count") or "",
        lang=card["language"]["original"], summary=(book.get("summary") or "")[:4000],
        comments=cmt or "（无短评）")


def main():
    root = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser()
    ap.add_argument("--books", default=str(root / "books.jsonl"))
    ap.add_argument("--comments", default=str(root / "comments.jsonl"))
    ap.add_argument("--input", default=str(root / "books_structured.jsonl"))
    ap.add_argument("--out", default=str(root / "books_structured_l2.jsonl"))
    ap.add_argument("--model", default=os.getenv("LLM_MODEL", "deepseek-chat"))
    ap.add_argument("--base-url", default=os.getenv("LLM_BASE_URL", "https://api.deepseek.com/v1"))
    ap.add_argument("--workers", type=int, default=20)
    ap.add_argument("--limit", type=int)
    ap.add_argument("--only-subject", nargs="*")
    args = ap.parse_args()

    api_key = os.getenv("DEEPSEEK_API_KEY") or os.getenv("LLM_API_KEY")
    if not api_key:
        raise SystemExit("需设置 DEEPSEEK_API_KEY 或 LLM_API_KEY")

    books = {b["subject_id"]: b for b in (json.loads(l) for l in open(args.books, encoding="utf-8") if l.strip())}
    cby = {}
    for l in open(args.comments, encoding="utf-8"):
        if not l.strip():
            continue
        c = json.loads(l)
        cby.setdefault(c["subject_id"], []).append(c)
    for k in cby:
        cby[k].sort(key=lambda x: -x["vote_count"])

    cards = [json.loads(l) for l in open(args.input, encoding="utf-8") if l.strip()]
    if args.only_subject:
        cs = set(args.only_subject)
        cards = [c for c in cards if c["subject_id"] in cs]
    if args.limit:
        cards = cards[:args.limit]

    done = set()
    if os.path.exists(args.out):
        for l in open(args.out, encoding="utf-8"):
            if l.strip():
                try:
                    done.add(json.loads(l)["subject_id"])
                except json.JSONDecodeError:
                    pass
    todo = [c for c in cards if c["subject_id"] not in done]
    print(f"todo={len(todo)} done={len(done)} model={args.model}", flush=True)

    def one(card):
        sid = card["subject_id"]
        prompt = build_prompt(card, books.get(sid, {}), cby.get(sid, []))
        res = chat_json({
            "model": args.model, "temperature": 0.2,
            "messages": [{"role": "system", "content": SYSTEM},
                         {"role": "user", "content": prompt}],
            "response_format": {"type": "json_object"},
        }, api_key, args.base_url, args.model)
        out = {
            "schema_version": "1.2-l2", "subject_id": sid, "title": card["title"],
            "knowledge_source": "model_prior", "verify_status": "needs_check",
            "l2": res,
            "l1_evidence": {
                "author_background": card["author_background"],
                "recommendations": card["recommendations"],
                "quotations": card["quotations"],
                "provenance": card["provenance"],
            },
        }
        return out

    with open(args.out, "a", encoding="utf-8") as f, ThreadPoolExecutor(max_workers=args.workers) as ex:
        futs = {ex.submit(one, c): c["subject_id"] for c in todo}
        ok = err = 0
        for fut in as_completed(futs):
            try:
                f.write(json.dumps(fut.result(), ensure_ascii=False) + "\n")
                f.flush()
                ok += 1
            except Exception as e:
                err += 1
                print(f"[err] {futs[fut]}: {str(e)[:120]}", flush=True)
            if (ok + err) % 100 == 0:
                print(f"[progress] ok={ok} err={err}", flush=True)
    print(f"[done] ok={ok} err={err} -> {args.out}", flush=True)


if __name__ == "__main__":
    main()
