"""Qwen đọc 100 câu (kèm "mình đi xe máy"), lưu y_dinh.json để các lần đo sau dùng đúng một cách hiểu."""
import json, os, sys, time; sys.path.insert(0, "..")
from assistant import understand
from diacritics import restore
Q = json.load(open("cau_hoi.json", encoding="utf-8")); t = time.time()
out = json.load(open("y_dinh.json", encoding="utf-8")) if os.path.exists("y_dinh.json") else {}
for r in Q:
    if str(r["id"]) in out: continue
    text = r["q"] + (", mình đi xe máy" if r["nhom"] != "khongdau" else ", minh di xe may")
    out[str(r["id"])] = understand([{"role": "user", "text": text}], None)
    json.dump(out, open("y_dinh.json", "w", encoding="utf-8"), ensure_ascii=False, indent=0)
print(round(time.time() - t), "s")
for r in Q:
    if not r.get("thi"): i = out[str(r["id"])]; print(r["id"], r["q"], "=>", i["query"], i["types"], i["transport"], i["max_price"], "NOW" if i["open_now"] else "")
