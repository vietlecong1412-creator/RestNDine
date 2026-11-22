"""Đếm mỗi âm tiết (giữ dấu, chữ thường) xuất hiện trong bao nhiêu bình luận -> ai/data/syllable_df.json.

summarize.py dùng bảng này để nhận ra từ "hiếm" (ít khách dùng) trong điểm cộng/trừ: từ hiếm mà không có trong câu gốc
được dẫn thì nhiều khả năng là chi tiết mô hình tự thêm ("khăn tắm" khi câu gốc nói "chai xà phòng").

  python build_vocab.py
"""
import json
import re
import unicodedata
from collections import Counter

from common import DATA_DIR, connect

OUT = DATA_DIR / "syllable_df.json"
SYL = re.compile(r"[^\W\d_]+", re.UNICODE)


def syllables(text):
    """Âm tiết chữ thường, chuẩn NFC (giữ dấu)."""
    return SYL.findall(unicodedata.normalize("NFC", (text or "").lower()))


def main():
    cur = connect().cursor()
    cur.execute("SELECT Content FROM PlaceComments WHERE AnalyzedAt IS NOT NULL AND Content IS NOT NULL")
    df, n = Counter(), 0
    while True:
        rows = cur.fetchmany(5000)
        if not rows:
            break
        for (content,) in rows:
            df.update(set(syllables(content)))
            n += 1
    OUT.write_text(json.dumps({"reviews": n, "df": {w: c for w, c in df.items() if c >= 3}}, ensure_ascii=False),
                   encoding="utf-8")
    print(f"{n} bình luận, {len(df)} âm tiết -> {OUT}")


if __name__ == "__main__":
    main()
