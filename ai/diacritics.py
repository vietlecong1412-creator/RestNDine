"""Thêm dấu cho câu gõ không dấu ("muon an da dieu" -> "muốn ăn đà điểu") trước khi đưa vào Qwen và bộ tìm kiếm.

Mỗi chữ có vài cách bỏ dấu ("pho" -> phở, phố, phô); chọn chuỗi hợp nhất theo cụm 2-3 chữ hay đi cùng nhau trong
bình luận và mô tả quán (Viterbi). Qwen 4B tự đoán dấu hay sai ("cơm tấm sườn bì chả" -> "sườn bò").

  python diacritics.py build       # đếm lại từ data/reviews.jsonl + search_index.npz -> data/diacritics.json.gz
  python diacritics.py selfcheck
"""
import gzip
import json
import math
import re
import sys
import unicodedata
from collections import Counter, defaultdict
from functools import lru_cache

from common import DATA_DIR, fold

MODEL = DATA_DIR / "diacritics.json.gz"
WORD = re.compile(r"[^\W\d_]+")
# Kiểu câu hỏi trợ lý mà bình luận ít có; đếm thêm để "di xe may", "goi y quan khac" không lệch
CHAT = ["mình muốn ăn", "tôi muốn ăn", "mình muốn uống", "tìm quán", "tìm giúp mình", "gợi ý quán khác", "gợi ý giúp mình",
        "muốn thử quán mới", "rẻ hơn chút", "đi bộ", "đi xe đạp", "đi xe máy", "đi ô tô", "tối nay ăn gì", "trưa nay ăn gì",
        "ăn gì bây giờ", "mình ăn chay", "đi nhậu với bạn", "xin chào", "cảm ơn nhé", "bạn là ai", "thịt thỏ", "đà điểu",
        "mình muốn ăn cua", "chỗ hẹn hò", "gần đây", "quanh đây", "tôi không ăn được cay", "ăn gì dưới", "quán dưới", "giá dưới",
        "ăn cua", "ăn dê", "ăn thỏ", "ở quận", "quán ăn ở quận", "gần quận", "quán ăn quận"]
# Gõ đúng một chữ thì là tên món, không phải "của", "dễ", "thơ"
KEEP = 4.0  # đo trên 1.500 câu: sửa đúng 97% chữ thiếu dấu, sửa nhầm 0,3% câu vốn đúng
SINGLE = {"cua": "cua", "de": "dê", "tho": "thỏ"}


def _runs(text):
    """Các đoạn chữ liền nhau (cắt ở dấu câu, số)."""
    for part in re.split(r"[^\w\s]|\d|_|\n", unicodedata.normalize("NFC", str(text).lower())):
        w = WORD.findall(part)
        if w:
            yield w


def build(skip_test=False):
    import numpy as np
    from search import INDEX
    uni, bi, tri = Counter(), Counter(), Counter()

    def add(text, times=1):
        for w in _runs(text):
            if len(w) > 2 and "".join(w).isascii():
                continue  # khách viết không dấu / tiếng Anh: học vào sẽ giữ nguyên câu không dấu
            w = ["^", *w]
            for c, n in ((uni, 1), (bi, 2), (tri, 3)):
                for i in range(len(w) - n + 1):
                    c[" ".join(w[i:i + n])] += times

    with open(DATA_DIR / "reviews.jsonl", encoding="utf-8") as f:
        for line in f:
            r = json.loads(line)
            if not (skip_test and r["split"] == "test"):
                add(r["text"])
    for t in np.load(INDEX)["names"]:
        add(t, 3)
    for t in CHAT:
        add(t, 200)
    data = [{k: c for k, c in cnt.items() if c >= m} for cnt, m in ((uni, 3), (bi, 3), (tri, 4))]
    with gzip.open(MODEL, "wt", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False)
    print([len(d) for d in data], MODEL)


@lru_cache(maxsize=1)
def _load():
    with gzip.open(MODEL, "rt", encoding="utf-8") as f:
        uni, bi, tri = json.load(f)
    cands = defaultdict(list)
    for w, c in uni.items():
        if w != "^":
            cands[fold(w).strip()].append(w)
    for k in cands:
        cands[k] = sorted(cands[k], key=lambda w: -uni[w])[:12]
    return uni, bi, tri, cands, sum(uni.values())


def _restore_run(words, keep):
    uni, bi, tri, cands, total = _load()

    def logp(a, b, c):
        p = 0.05 * uni.get(c, 0.1) / total + 0.35 * bi.get(f"{b} {c}", 0) / uni.get(b, 1)
        if a:
            p += 0.6 * tri.get(f"{a} {b} {c}", 0) / max(bi.get(f"{a} {b}", 0), 1)
        return math.log(p)

    beam = {(None, "^"): (0.0, [])}  # hai chữ cuối -> (điểm, câu)
    for w in words:
        nxt = {}
        for (a, b), (s, out) in beam.items():
            for c in [w] if not w.isascii() else cands.get(w) or [w]:  # chữ đã có dấu giữ nguyên
                v = s + logp(a, b, c) + (keep if c == w else 0)
                if (b, c) not in nxt or v > nxt[b, c][0]:
                    nxt[b, c] = (v, [*out, c])
        beam = nxt
    return max(beam.values())[1]


def restore(text):
    """Thêm dấu cho chữ gõ không dấu; chưa build bảng đếm thì trả nguyên."""
    text = unicodedata.normalize("NFC", str(text))
    if not MODEL.exists():
        return text
    # Câu lẫn dấu ("phở bo"): chữ không dấu nhiều khi vốn thế ("cho", "ngon"), chỉ thêm khi chắc hơn hẳn
    keep = KEEP if any(ord(c) > 127 and c.isalpha() for c in text) else 0
    if text.strip().lower() in SINGLE:
        return SINGLE[text.strip().lower()]
    out = []
    for part in re.split(r"([^\w\s]+|\d+)", text):  # giữ nguyên số và dấu câu
        words = WORD.findall(part.lower())
        if words:
            lead, trail = part[:len(part) - len(part.lstrip())], part[len(part.rstrip()):]
            part = lead + " ".join(_restore_run(words, keep)) + trail
        out.append(part)
    return re.sub(r"\bquán (?=\d{1,2}\b)", "quận ", "".join(out))  # "quan 1" là quận


def selfcheck():
    for want in ["mình muốn ăn đà điểu, đi xe máy", "muốn ăn lẩu dê, đi ô tô", "tôi muốn ăn cua, đi xe máy",
                 "cơm tấm sườn bì chả", "chỗ hẹn hò lãng mạn", "tối nay ăn gì dưới 100k", "quán phở bò ngon",
                 "cua", "dê", "ăn cua", "quán ăn ở quận 1", "của quán này"]:
        got = restore(fold(want).strip())
        assert got == want, (got, want)
    assert restore("phở bo") == "phở bò"
    for same in ["quán phở cho gia đình", "lẩu cua ngon", "cà phê không gian yên tĩnh", "của quán này ngon"]:
        assert restore(same) == same, restore(same)
    print("OK")


if __name__ == "__main__":
    build() if sys.argv[1:] == ["build"] else selfcheck()
