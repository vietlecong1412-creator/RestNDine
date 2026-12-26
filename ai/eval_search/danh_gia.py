"""Đo trợ lý tìm quán trên bộ 100 câu (cau_hoi.json).
  curl -o noi.json http://localhost:5229/api/places   # làm một lần, tệp này không đưa lên git
  python danh_gia.py [dev|thi] [--dump]     # --dump: in các cặp chưa chấm (đã trộn thứ tự) để chấm vào nhan.json

Mô phỏng đúng khâu chọn của AssistantController (người mới, đi xe máy 15 km quanh Quận 1): lọc bán kính / loại / giá,
giữ nhóm ≥ 70% điểm, chấm 45% khớp + 20% chất lượng + 20% gu (trung tính) + 15% gần, bốc 2 trong 8 nơi đầu theo điểm mũ 3.
Điểm của một câu = kỳ vọng tỉ lệ quán đúng trong 2 quán được bốc; không đưa ra quán nào tính là 0.
"""
import json, math, os, random, re, sys, unicodedata
sys.path.insert(0, "..")
HERE = os.path.dirname(os.path.abspath(__file__))
LAT, LNG, KM = 10.7769, 106.7009, 15
load = lambda f, d=None: json.load(open(os.path.join(HERE, f), encoding="utf-8")) if d is None or os.path.exists(os.path.join(HERE, f)) else d  # noqa: E731


def km(a, b):
    f = math.radians
    h = math.sin(f(a - LAT) / 2) ** 2 + math.cos(f(LAT)) * math.cos(f(a)) * math.sin(f(b - LNG) / 2) ** 2
    return 2 * 6371 * math.asin(math.sqrt(h))


def candidates(it, noi):
    return {p["id"]: p for p in noi if p["km"] <= KM and (not it["types"] or p["slugs"] & set(it["types"]))
            and (not it["max_price"] or p["priceMin"] is None or p["priceMin"] < it["max_price"])}


def draw(s, it, noi):
    """[(id, xác suất có mặt trong 2 quán gợi ý)] của tối đa 8 quán trong vòng bốc."""
    if not it["query"] and not it["types"]:
        return []  # trợ lý hỏi lại "bạn muốn ăn gì" dù người dùng đã nói
    c = candidates(it, noi)
    if it["query"]:
        hits = s.search(it["query"], set(c), 40)
        if not it["types"] or (s.specific(it["query"]) and set(it["types"]) == {"restaurant"}):
            hits = [h for h in hits if h["matched"]]
    else:
        hits = [{"id": i, "score": 1} for i in c]
    if not hits:
        return []
    top = max(h["score"] for h in hits)
    hits = [h for n, h in enumerate(sorted(hits, key=lambda h: -h["score"])) if n < 5 or h["score"] >= .7 * top]

    def score(h):
        p = c[h["id"]]
        q = min(max((((p["rating"] or 0) * p["reviewCount"] + 80) / (p["reviewCount"] + 20) - 3) / 2, 0), 1)
        return .45 * h["score"] / top + .2 * q + .1 + .15 * (1 - min(p["km"] / KM, 1))
    pool = sorted(((h["id"], score(h) ** 3) for h in hits), key=lambda x: -x[1])[:8]
    tot = sum(w for _, w in pool)
    return [(i, w / tot + sum(v / tot * w / (tot - v) for j, v in pool if j != i)) if len(pool) > 1 else (i, 1.0) for i, w in pool]


def places():
    noi = load("noi.json")
    for p in noi:
        p["km"], p["slugs"] = km(p["latitude"], p["longitude"]), {c["slug"] for c in p["categories"]}
    return noi


def grade(pool, labels):
    return sum(w * labels.get(str(i), 0) for i, w in pool) / max(sum(w for _, w in pool), 1e-9) if pool else 0.0


def report(name, qs, res, nhan):
    pts = {q["id"]: grade(res[q["id"]], nhan.get(str(q["id"]), {})) for q in qs}
    g = {}
    for q in qs:
        g.setdefault(q["nhom"], []).append(pts[q["id"]])
    print(f"{name}: đúng {sum(pts.values()) / len(pts):.1%} | " + " | ".join(f"{k} {sum(v) / len(v):.0%}" for k, v in g.items())
          + f" | chưa chấm {sum(str(i) not in nhan.get(str(q['id']), {}) for q in qs for i, _ in res[q['id']])}"
          + f" | câu không ra quán đúng nào: {sum(p == 0 for p in pts.values())}/{len(pts)}")
    return pts


def dump(qs, res, nhan):
    """In cặp chưa chấm kèm bằng chứng: loại hình, số bình luận nhắc tới từ khoá và một câu trích."""
    from collections import defaultdict
    import search as S
    by = defaultdict(list)
    for p, t in S._comments():
        by[p].append(t)
    ten = {p["id"]: p for p in load("noi.json")}
    mo_ta = {r[0]: r for r in S._places()}
    for q in qs:
        new = [i for i, _ in res[q["id"]] if str(i) not in nhan.get(str(q["id"]), {})]
        if not new:
            continue
        random.Random(q["id"]).shuffle(new)
        print(f"\n#{q['id']} {q['q']}")
        rx = re.compile(q["ev"])
        for i in new:
            r = mo_ta[i]
            tx = unicodedata.normalize("NFC", " ".join(str(x) for x in r[2:6] if x)).lower()
            cm = [m for t in by[i] if (m := re.search(r".{0,30}(?:" + q["ev"] + r").{0,30}", t))]
            print(f"{i} {ten[i]['name'][:48]} [{r[2] or ''}] {len(cm)}/{len(by[i])}{'+mt' if rx.search(tx) else ''}"
                  + "".join(f" «{m.group(0).strip()}»" for m in cm[:2 if len(cm) < 6 else 1]))


if __name__ == "__main__":
    from search import Encoder, Searcher
    thi = "thi" in sys.argv
    qs = [q for q in load("cau_hoi.json") if bool(q.get("thi")) == thi]
    yd, noi, nhan = load("y_dinh.json" if "--cu" in sys.argv else "y_dinh_moi.json"), places(), load("nhan.json", {})
    s = Searcher(Encoder())
    res = {q["id"]: draw(s, yd[str(q["id"])], noi) for q in qs}
    if "--dump" in sys.argv:
        dump(qs, res, nhan)
    else:
        report("thi" if thi else "dev", qs, res, nhan)
