#!/usr/bin/env python3
"""L2 精修批次 I/O 辅助（不做内容生成）：排序、材料导出、校验追加、进度。

用法：
  python3 l2_batch.py dump <n> [out.txt]     # 导出下一批 n 本的简介+短评供模型逐本精修
  python3 l2_batch.py append <records.json>  # 校验并追加模型手写的 l2 对象
  python3 l2_batch.py progress               # 报进度
"""
import collections
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BOOKS = ROOT / "books.jsonl"
COMMENTS = ROOT / "comments.jsonl"
L1 = ROOT / "books_structured.jsonl"
L2 = ROOT / "books_structured_l2.jsonl"

# 验收样板优先入批，用于质量对齐
SAMPLE_IDS = ["38420818", "27028517", "36342440", "36872319", "26394018", "37663710"]
L2_KEYS = ["language", "author_background", "recommendations", "genre_mode", "mission",
           "logic_and_evidence", "why_read", "related_classics", "quotations"]


def load_all():
    books = {b["subject_id"]: b for b in (json.loads(l) for l in open(BOOKS, encoding="utf-8") if l.strip())}
    cmts = collections.defaultdict(list)
    for l in open(COMMENTS, encoding="utf-8"):
        if l.strip():
            c = json.loads(l)
            cmts[c["subject_id"]].append(c)
    for k in cmts:
        cmts[k].sort(key=lambda x: (-x["vote_count"], x["rank"]))
    cards = [json.loads(l) for l in open(L1, encoding="utf-8") if l.strip()]
    return books, cmts, cards


def done_ids():
    done = set()
    if L2.exists():
        for l in open(L2, encoding="utf-8"):
            if l.strip():
                try:
                    done.add(json.loads(l)["subject_id"])
                except json.JSONDecodeError:
                    pass
    return done


def ordered(cards, cmts, books):
    sample = set(SAMPLE_IDS)
    def key(c):
        sid = c["subject_id"]
        pri = (c.get("rating") or 0) >= 8.5 or len(cmts[sid]) >= 5
        return (0 if sid in sample else (1 if pri else 2),
                -min(len(cmts[sid]), 20),
                -min(len(books.get(sid, {}).get("summary") or ""), 2000),
                -(c.get("rating") or 0), -(c.get("rating_count") or 0), sid)
    return sorted(cards, key=key)


def dump(n, out_path=None):
    books, cmts, cards = load_all()
    done = done_ids()
    todo = [c for c in ordered(cards, cmts, books) if c["subject_id"] not in done][:n]
    lines = []
    for i, c in enumerate(todo, 1):
        sid = c["subject_id"]
        b = books.get(sid, {})
        lines.append(f"===== [{i}] {sid} | {c['title']} | {c.get('author') or '未确定'} | "
                     f"译:{c.get('translator') or '-'} | {c.get('publisher') or '-'} {c.get('publish_year') or '-'} | "
                     f"标签:{'/'.join(c.get('tags') or [])} | 评分:{c.get('rating')} ({c.get('rating_count')}人) | "
                     f"L1语种:{c['language']['original']} | L1类型:{c['essence']['genre_mode']} =====")
        s = (b.get("summary") or "").strip().replace("\r", "")
        lines.append("【简介】" + (s[:1200] + ("…[截断]" if len(s) > 1200 else "") if s else "（无）"))
        cs = cmts.get(sid, [])[:6]
        if cs:
            lines.append("【短评】")
            for x in cs:
                t = x["text"].strip().replace("\n", " ")
                lines.append(f"- [{x['vote_count']}赞|{x['rating_label']}|{x['commenter']}] {t[:220]}")
        else:
            lines.append("【短评】（无）")
        lines.append("")
    text = "\n".join(lines)
    if out_path:
        Path(out_path).write_text(text, encoding="utf-8")
        print(f"wrote {len(todo)} books -> {out_path} ({len(text)} chars); done={len(done)}")
    else:
        print(text)
    return [c["subject_id"] for c in todo]


def append(records_path):
    recs = json.loads(Path(records_path).read_text(encoding="utf-8"))
    books, cmts, cards = load_all()
    by_id = {c["subject_id"]: c for c in cards}
    done = done_ids()
    ok = []
    errors = []
    for r in recs:
        sid = str(r.get("subject_id", ""))
        l2 = r.get("l2")
        if sid not in by_id:
            errors.append(f"{sid}: not in L1")
            continue
        if sid in done:
            errors.append(f"{sid}: already in L2")
            continue
        if not isinstance(l2, dict) or any(k not in l2 for k in L2_KEYS):
            errors.append(f"{sid}: missing l2 keys {[k for k in L2_KEYS if not isinstance(l2, dict) or k not in l2]}")
            continue
        c = by_id[sid]
        out = {
            "schema_version": "1.2-l2",
            "subject_id": sid,
            "title": c["title"],
            "knowledge_source": "model_prior",
            "verify_status": "needs_check",
            "l2": l2,
            "l1_evidence": {
                "author_background": c["author_background"],
                "recommendations": c["recommendations"],
                "quotations": c["quotations"],
                "provenance": c["provenance"],
                "language": c["language"],
                "essence": c["essence"],
                "related_classics": c["related_classics"],
            },
        }
        ok.append(out)
        done.add(sid)
    with open(L2, "a", encoding="utf-8") as f:
        for r in ok:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print(f"appended={len(ok)} errors={len(errors)} done={len(done)}/{len(cards)}")
    for e in errors:
        print("  ERR", e)
    if len(done) % 30 == 0 or len(ok):
        print(f"progress: {len(done)}/{len(cards)} ({len(done)/len(cards):.2%}); next batch ready")
    return ok


def progress():
    books, cmts, cards = load_all()
    done = done_ids()
    pri = [c for c in cards if (c.get("rating") or 0) >= 8.5 or len(cmts[c["subject_id"]]) >= 5]
    pri_done = sum(1 for c in pri if c["subject_id"] in done)
    print(f"L2 done={len(done)}/{len(cards)} ({len(done)/len(cards):.2%}); priority={pri_done}/{len(pri)}")


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "dump":
        dump(int(sys.argv[2]), sys.argv[3] if len(sys.argv) > 3 else None)
    elif cmd == "append":
        append(sys.argv[2])
    elif cmd == "progress":
        progress()
    else:
        raise SystemExit("unknown cmd")
