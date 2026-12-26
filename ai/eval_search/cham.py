"""cham.py <tệp cặp> "2:5582,5439; 22:*; ..." : các cặp trong tệp là đúng, trừ những id liệt kê (* = cả câu sai). Ghi nối nhan.json"""
import json, os, re, sys
f, sai = sys.argv[1], {}
for part in filter(None, (x.strip() for x in sys.argv[2].split(";"))):
    q, ids = part.split(":"); sai[q.strip()] = {i.strip() for i in ids.split(",")}
nhan = json.load(open("nhan.json", encoding="utf-8")) if os.path.exists("nhan.json") else {}
q = None; seen = {}
for l in open(f, encoding="utf-8"):
    if m := re.match(r"#(\d+) ", l): q = m[1]
    elif (m := re.match(r"(\d+) ", l)) and q: seen.setdefault(q, []).append(m[1])
for q, s in sai.items():
    assert q in seen, f"câu {q} không có"
    assert s == {"*"} or s <= set(seen[q]), (q, s - set(seen[q]))
for q, ids in seen.items():
    for i in ids: nhan.setdefault(q, {})[i] = int(not (sai.get(q) == {"*"} or i in sai.get(q, ())))
json.dump(nhan, open("nhan.json", "w", encoding="utf-8"), ensure_ascii=False)
v = [x for d in nhan.values() for x in d.values()]; print(len(v), "cặp,", sum(v), "đúng")
