"""Áp bước kiểm câu tìm (assistant.checked_query) lên y_dinh.json đã lưu, không gọi lại Qwen -> y_dinh_moi.json. In câu bị đổi (trừ câu thi)."""
import json, sys; sys.path.insert(0, "..")
from assistant import checked_query
Q = json.load(open("cau_hoi.json", encoding="utf-8")); y = json.load(open("y_dinh.json", encoding="utf-8")); n = 0
for r in Q:
    i = y[str(r["id"])]; text = r["q"] + (", mình đi xe máy" if r["nhom"] != "khongdau" else ", minh di xe may")
    if i["query"] or not (i["types"] or i["chitchat"]):
        new = checked_query(i["query"], [{"role": "user", "text": text}], [])
        if new != i["query"]:
            n += 1
            if not r.get("thi"): print(r["id"], repr(i["query"]), "->", repr(new))
        i["query"] = new
json.dump(y, open("y_dinh_moi.json", "w", encoding="utf-8"), ensure_ascii=False, indent=0); print("đổi", n)
