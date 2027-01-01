#!/usr/bin/env python3
"""增量同步结构化卡片：只处理 books.jsonl 中新增的 subject_id。

配合后台豆瓣采集脚本使用：
  python3 sync_structured.py --watch-pid <scraper_pid> --interval 300
每轮追加新书；采集进程退出后做最后一次同步并写统计。
"""
import argparse
import json
import os
import time
from collections import defaultdict
from pathlib import Path

import build_structured as bs


def read_jsonl_tolerant(path):
    out = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                out.append(json.loads(line))
            except json.JSONDecodeError:
                break  # 采集脚本可能正在写最后一行
    return out


def alive(pid):
    if not pid:
        return False
    try:
        os.kill(pid, 0)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def sync_once(args):
    if os.path.exists(args.out):
        existing = {c["subject_id"] for c in read_jsonl_tolerant(args.out)}
    else:
        existing = set()
    books = read_jsonl_tolerant(args.books)
    lib = bs.LibraryIndex(books)
    cby = defaultdict(list)
    if os.path.exists(args.comments):
        for c in read_jsonl_tolerant(args.comments):
            cby[c["subject_id"]].append(c)
    new_books = [b for b in books if b["subject_id"] not in existing]
    if new_books:
        with open(args.out, "a", encoding="utf-8") as f:
            for b in new_books:
                f.write(json.dumps(bs.build_card(b, cby, lib), ensure_ascii=False) + "\n")
    return len(new_books), len(books)


def main():
    root = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser()
    ap.add_argument("--books", default=str(root / "books.jsonl"))
    ap.add_argument("--comments", default=str(root / "comments.jsonl"))
    ap.add_argument("--out", default=str(root / "books_structured.jsonl"))
    ap.add_argument("--watch-pid", type=int)
    ap.add_argument("--interval", type=int, default=300)
    args = ap.parse_args()

    added, total = sync_once(args)
    print(f"[init] +{added} cards, total books={total}, out={args.out}", flush=True)

    if args.watch_pid and alive(args.watch_pid):
        print(f"[watch] pid={args.watch_pid} interval={args.interval}s", flush=True)
        while alive(args.watch_pid):
            time.sleep(args.interval)
            added, total = sync_once(args)
            if added:
                print(f"[sync] +{added} cards, total books={total}", flush=True)
        added, total = sync_once(args)
        print(f"[done] scraper exited; final +{added} cards, total books={total}", flush=True)
        stats = {
            "books_in_source": total,
            "cards_in_out": len(read_jsonl_tolerant(args.out)),
            "schema_version": "1.1",
            "synced_at": time.strftime("%Y-%m-%d %H:%M:%S"),
        }
        with open(Path(args.out).with_suffix(".stats.json"), "w", encoding="utf-8") as f:
            json.dump(stats, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
