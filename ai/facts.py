"""Số liệu một địa điểm cho bản tóm tắt AI: độ tin cậy từng bình luận, tỷ lệ có trọng số, câu gốc đại diện.

Độ tin cậy (0–1) nhân từ các dấu hiệu bất thường, áp dụng như nhau cho khen ảo lẫn chê ảo:
  - tài khoản chỉ có 1 bài đánh giá (không phải Local Guide)         × 0.7
  - số sao ngược hẳn nội dung (5★ mà chê / 1★ mà khen)               × 0.5
  - cùng nội dung xuất hiện ở địa điểm khác (văn mẫu)                  × 0.2
  - quá ngắn, chung chung, không nói khía cạnh nào                    × 0.7
  - có số điện thoại / đường link / lời lẽ thô tục                     × 0.3
  - nằm trong đợt bài 1★ hoặc 5★ dồn dập bất thường của nơi đó          × 0.6
Bài có độ tin cậy < 0.5 coi là nghi vấn: vẫn tính (trọng số nhỏ) nhưng không dùng làm câu gốc.
Trọng số khi tính tỷ lệ = độ tin cậy × độ mới (bài hơn 2 năm × 0.7, hơn 4 năm × 0.5).

Câu gốc: gom các vế câu cùng khía cạnh, cùng chiều khen/chê theo độ giống (embedding của mô hình đã
fine-tune), lấy câu ở tâm cụm đông nhất -> câu đại diện cho điều nhiều khách cùng nói, kèm số khách nói tương tự.
"""
import datetime as dt
import hashlib
import json
import re
from collections import Counter, defaultdict

import numpy as np

from common import ASPECTS, fold, looks_opposite

MIN_CONF = 0.55       # vế câu chấm dưới mức này coi là không rõ
TRUSTED = 0.6         # chỉ lấy câu gốc từ bài có độ tin cậy từ mức này
SUSPICIOUS = 0.5
SIM = 0.62            # hai vế câu cùng ý nếu cosine từ mức này
HALF_LIFE = 2.0       # năm: bài cũ hơn 2 năm chỉ còn nửa trọng số, 4 năm còn 1/4…
OLD_QUOTE = 4.0       # năm: bài cũ hơn mức này chỉ làm câu gốc khi không có câu mới hơn cùng ý
RECENT_DAYS = 365     # "gần đây" = 12 tháng tính đến lúc phân tích
TREND_MIN_N = 8       # mỗi bên (gần đây / trước đó) cần ít nhất ngần này bài nhắc khía cạnh (cảm nhận chung: gấp đôi)
TREND_DELTA = 30      # hiệu (% khen − % chê) phải lệch ít nhất ngần này điểm giữa hai giai đoạn
MAX_TRENDS = 3

REASONS = {"single": "tài khoản chỉ có 1 bài", "mismatch": "số sao ngược nội dung", "duplicate": "nội dung trùng nơi khác",
           "generic": "quá ngắn, chung chung", "spam": "có số điện thoại / link / lời thô tục", "burst": "đợt bài dồn dập"}
FACTOR = {"single": 0.7, "mismatch": 0.5, "duplicate": 0.2, "generic": 0.7, "spam": 0.3, "burst": 0.6}

_PHONE = re.compile(r"(?:\+?84|0)(?:[\s.-]?\d){8,10}\b")
_LINK = re.compile(r"https?://|www\.|\bzalo\b|\.com\b|\.vn\b", re.IGNORECASE)
_RUDE = [" dit ", " dm ", " dcm ", " vcl ", " cmm ", " do cho ", " oc cho ", " cut "]


def duplicate_hashes(cur):
    """md5 các nội dung (≥ 40 ký tự) xuất hiện ở hơn một địa điểm."""
    cur.execute("SELECT CONVERT(varchar(32), HASHBYTES('MD5', Content), 2) FROM PlaceComments WHERE LEN(Content) >= 40 "
                "GROUP BY CONVERT(varchar(32), HASHBYTES('MD5', Content), 2) HAVING COUNT(DISTINCT PlaceId) > 1")
    return {r[0].lower() for r in cur.fetchall()}


def _md5(text):
    return hashlib.md5(text.encode("utf-16-le")).hexdigest()  # khớp HASHBYTES trên nvarchar


def _bursts(rows):
    """Tháng có số bài 1★ (hoặc 5★) dồn dập: nhiều gấp 4 lần tháng bình thường của nơi đó và gần như cùng một mức sao."""
    by_month = defaultdict(list)
    for r in rows:
        if r["created"]:
            by_month[(r["created"].year, r["created"].month)].append(r["rating"])
    if len(by_month) < 3:
        return set()
    typical = float(np.median([len(v) for v in by_month.values()]))
    out = set()
    for m, ratings in by_month.items():
        n = len(ratings)
        if n >= max(6, 4 * typical):
            c = Counter(ratings)
            if c[1] / n >= 0.7 or c[5] / n >= 0.9:
                out.add(m)
    return out


def trust_scores(rows, dup_hashes):
    """Gắn r['trust'], r['flags'], r['weight'] cho từng bình luận."""
    bursts = _bursts(rows)
    now = dt.datetime.utcnow()
    for r in rows:
        flags = []
        info = r["author_info"] or ""
        if r["source"] != 0 and info.startswith("1 bài đánh giá") and "Local Guide" not in info:
            flags.append("single")
        if (r["rating"] >= 4 and r["sentiment"] == -1 and r["score"] < -0.5) or \
                (r["rating"] <= 2 and r["sentiment"] == 1 and r["score"] > 0.5):
            flags.append("mismatch")
        if len(r["raw"]) >= 40 and _md5(r["raw"]) in dup_hashes:
            flags.append("duplicate")
        if len(r["content"]) < 25 and not r["aspects"]:
            flags.append("generic")
        f = fold(r["content"])
        if _PHONE.search(r["content"]) or _LINK.search(r["content"]) or any(w in f for w in _RUDE):
            flags.append("spam")
        if r["created"] and (r["created"].year, r["created"].month) in bursts:
            flags.append("burst")
        trust = 1.0
        for fl in flags:
            trust *= FACTOR[fl]
        age = max(0.0, (now - r["created"]).days / 365) if r["created"] else 0.0
        r["trust"], r["flags"], r["age"] = trust, flags, age
        r["weight"] = trust * 0.5 ** (age / HALF_LIFE)  # bài càng cũ càng nhẹ, giảm đều theo thời gian
    return rows


def _pick_quotes(cands, embed, max_quotes):
    """cands: [(text, weight, conf, comment_id, age)]. Trả về [(text, comment_id, số khách nói tương tự)]."""
    if not cands:
        return []
    if embed is None or len(cands) == 1:
        best = sorted(cands, key=lambda c: (c[4] <= OLD_QUOTE, c[2] * c[1]), reverse=True)
        out, seen = [], []
        for t, _, _, cid, _ in best:
            if any(_jaccard(t, s) > 0.6 for s in seen):
                continue
            seen.append(t)
            out.append((t, cid, 1))
            if len(out) >= max_quotes:
                break
        return out
    vec = embed([c[0] for c in cands])
    sim = vec @ vec.T
    w = np.array([c[1] for c in cands])
    conf = np.array([c[2] for c in cands])
    alive = np.ones(len(cands), dtype=bool)
    out = []
    while alive.any() and len(out) < max_quotes:
        near = (sim >= SIM) & alive[None, :] & alive[:, None]
        density = (near * w[None, :]).sum(1) + conf * 0.01  # cụm đông (theo trọng số), hoà thì câu chắc chắn hơn
        density[~alive] = -1
        i = int(density.argmax())
        members = near[i]
        support = int(members.sum())
        if out and support < 2:  # sau câu đầu tiên chỉ lấy ý có ít nhất 2 khách nói
            break
        # trong cụm, chọn câu gần tâm nhất và không quá dài
        idx = np.where(members)[0]
        centre = vec[idx].mean(0)
        fresh = idx[[cands[k][4] <= OLD_QUOTE for k in idx]]
        if len(fresh):  # có câu mới hơn cùng ý thì không dùng bài quá cũ làm bằng chứng
            idx = fresh
        j = idx[int(np.argmax(vec[idx] @ centre - np.array([len(cands[k][0]) for k in idx]) / 2000))]
        out.append((cands[j][0], cands[j][3], support))
        alive &= ~members
    return out


def _jaccard(a, b):
    wa, wb = set(fold(a).split()), set(fold(b).split())
    return len(wa & wb) / len(wa | wb) if wa and wb else 0


def star_key(rating):
    """Cảm nhận chung lấy từ số sao khách tự chấm (4–5★ khen, 3★ trung lập, 1–2★ chê): đúng hơn đoán từ chữ, nhất là
    bài chê gần như không có chữ ("Nhà hàng" kèm 1★). Mô hình phân loại chỉ dùng cho khía cạnh và câu trích."""
    if not rating:
        return None
    return "pos" if rating >= 4 else "neu" if rating == 3 else "neg"


def place_facts(rows, is_hotel=False, dup_hashes=frozenset(), embed=None, max_quotes=3):
    """rows: dict có id, rating, sentiment, score, aspects (dict), created, author_info, content, source, helpful."""
    rows = trust_scores(rows, dup_hashes)
    n = len(rows)
    total_w = sum(r["weight"] for r in rows) or 1.0
    sent_w = {"pos": 0.0, "neu": 0.0, "neg": 0.0}
    sent = {"pos": 0, "neu": 0, "neg": 0}
    agg = {}
    flags = Counter()
    suspicious = 0
    overall = {"recent": Counter(), "older": Counter()}
    for r in rows:
        key = star_key(r["rating"]) or {1: "pos", 0: "neu", -1: "neg"}.get(r["sentiment"], "neu")
        sent[key] += 1
        sent_w[key] += r["weight"]
        if r["trust"] < SUSPICIOUS:
            suspicious += 1
            flags.update(r["flags"])
        side = "recent" if r["age"] * 365 <= RECENT_DAYS else "older"
        overall[side][key] += r["trust"]
        overall[side]["n"] += 1
        for a, v in r["aspects"].items():
            g = agg.setdefault(a, {"n": 0, "pos": 0.0, "neu": 0.0, "neg": 0.0, "cands": {1: [], -1: []},
                                   "recent": Counter(), "older": Counter()})
            g["n"] += 1
            g[side][{1: "pos", 0: "neu", -1: "neg"}[v["s"]]] += r["trust"]  # so sánh hai giai đoạn: không giảm theo tuổi
            g[side]["n"] += 1
            g[{1: "pos", 0: "neu", -1: "neg"}[v["s"]]] += r["weight"]
            if (v["s"] != 0 and v["c"] >= MIN_CONF and r["trust"] >= TRUSTED and 15 <= len(v["q"]) <= 200
                    and not looks_opposite(v["q"], v["s"])):
                g["cands"][v["s"]].append((v["q"], r["weight"], v["c"], r["id"], r["age"]))

    quotes, aspects, trends = [], [], []
    used_texts = set()  # một câu chỉ làm bằng chứng cho một khía cạnh (khía cạnh nhắc nhiều xét trước)
    for a, g in sorted(agg.items(), key=lambda kv: -kv[1]["n"]):
        if a == "room" and not is_hotel:  # "phòng riêng", "phòng VIP" ở quán ăn không phải phòng nghỉ
            continue
        if g["n"] < max(3, n * 0.03):
            continue
        tw = g["pos"] + g["neu"] + g["neg"] or 1.0
        item = {"key": a, "label": ASPECTS.get(a, a), "mentions": g["n"],
                "pos": round(g["pos"]), "neg": round(g["neg"]),
                "posPct": round(100 * g["pos"] / tw), "negPct": round(100 * g["neg"] / tw),
                "quotes": {"pos": [], "neg": []}}
        for pol, key in ((1, "pos"), (-1, "neg")):
            cands = [c for c in g["cands"][pol] if fold(c[0]) not in used_texts]
            for text, cid, support in _pick_quotes(cands, embed, max_quotes):
                used_texts.add(fold(text))
                qid = f"Q{len(quotes) + 1}"
                quotes.append({"id": qid, "text": text, "commentId": cid, "aspect": a, "polarity": key, "support": support})
                item["quotes"][key].append(qid)
        t = _trend(g["recent"], g["older"])
        if t:
            trends.append({"key": a, "label": item["label"], **t})
        aspects.append(item)
    aspects.sort(key=lambda x: -x["mentions"])

    # Điều được phép nêu: khen nổi bật / bị chê đáng kể (tính theo trọng số)
    praise = [x["key"] for x in aspects if x["posPct"] >= 60 and x["pos"] >= 3]
    complaints = [x["key"] for x in aspects if x["negPct"] >= 15 and x["neg"] >= 2]

    pct = {k: round(100 * v / total_w) for k, v in sent_w.items()}
    # thay đổi rõ nhất trước (theo độ lệch và số bài), tối đa MAX_TRENDS
    trends.sort(key=lambda x: -abs(x["change"]) * min(x["recentN"], x["olderN"]) ** 0.5)
    del trends[MAX_TRENDS:]
    t = _trend(overall["recent"], overall["older"], min_n=2 * TREND_MIN_N)
    if t:
        trends.insert(0, {"key": "overall", "label": "Cảm nhận chung", **t})
    return {"reviewCount": n, "period": _period(rows), "trends": trends, "sentiment": sent, "sentimentPct": pct, "aspects": aspects, "quotes": quotes,
            "praise": praise, "complaints": complaints, "suspicious": suspicious,
            "suspiciousReasons": {REASONS[k]: v for k, v in flags.most_common()}}


def _pct(c):
    tot = c["pos"] + c["neu"] + c["neg"] or 1.0
    return round(100 * c["pos"] / tot), round(100 * c["neg"] / tot)


def _trend(recent, older, min_n=TREND_MIN_N):
    """So 12 tháng gần đây với trước đó: trả về dict khi % khen hoặc % chê chênh từ TREND_DELTA điểm trở lên."""
    if recent["n"] < min_n or older["n"] < min_n:
        return None
    (rp, rn), (op, on) = _pct(recent), _pct(older)
    change = (rp - rn) - (op - on)  # khen ít đi nhưng không ai chê thêm thì chưa phải "kém hơn"
    if abs(change) < TREND_DELTA:
        return None
    return {"direction": "up" if change > 0 else "down", "change": change, "recentPosPct": rp, "recentNegPct": rn, "recentN": recent["n"],
            "olderPosPct": op, "olderNegPct": on, "olderN": older["n"]}


def _period(rows):
    """Khoảng thời gian của các bài: năm sớm nhất / muộn nhất, tỷ lệ bài trong 2 năm gần đây."""
    ages = [r["age"] for r in rows if r.get("created")]
    years = [r["created"].year for r in rows if r.get("created")]
    if not ages:
        return None
    recent2 = sum(1 for a in ages if a <= 2)
    return {"fromYear": min(years), "toYear": max(years), "recent2yPct": round(100 * recent2 / len(ages)),
            "recent2y": recent2, "newest": max(r["created"] for r in rows if r.get("created")).strftime("%Y-%m-%d")}


def load_rows(cur, place_id):
    cur.execute("SELECT Id, Rating, Sentiment, ISNULL(SentimentScore, 0), AspectsJson, CreatedAt, AuthorInfo, Content, "
                "Source, ISNULL(GoogleLikes, 0) FROM PlaceComments WHERE PlaceId = ? AND AnalyzedAt IS NOT NULL", place_id)
    return [{"id": i, "rating": rt, "sentiment": s, "score": sc, "aspects": json.loads(aj) if aj else {}, "created": cr,
             "author_info": ai, "content": " ".join((ct or "").split()), "raw": ct or "", "source": src, "helpful": h}
            for i, rt, s, sc, aj, cr, ai, ct, src, h in cur.fetchall()]
