"""Xuất bình luận từ SQL Server thành tập huấn luyện ai/data/reviews.jsonl.

Nhãn có sẵn, không gán tay:
  - cảm xúc chung từ số sao: 1–2 tiêu cực, 3 trung lập, 4–5 tích cực;
  - cảm xúc theo khía cạnh từ điểm thành phần Google (Đồ ăn, Dịch vụ, Bầu không khí, Phòng, Vị trí).
Chia train/val/test theo địa điểm. Bình luận tiếng nước ngoài dùng bản dịch tiếng Việt của Google (cột Content).

  python export_dataset.py
"""
import json
from collections import Counter

from common import DATA_DIR, SUBRATING_KEYS, connect, place_split


def star_label(stars):
    return 0 if stars <= 2 else 1 if stars == 3 else 2


def main():
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    cur = connect().cursor()
    cur.execute("SELECT Id, PlaceId, Rating, Content, SubRatingsJson FROM PlaceComments "
                "WHERE Rating BETWEEN 1 AND 5 AND LEN(Content) >= 15")
    stats, aspect_stats = Counter(), Counter()
    seen = set()
    with open(DATA_DIR / "reviews.jsonl", "w", encoding="utf-8") as f:
        while True:
            rows = cur.fetchmany(20000)
            if not rows:
                break
            for cid, pid, rating, content, sub_json in rows:
                text = " ".join(content.split())
                key = (pid, text[:200])
                if key in seen:  # bình luận trùng (Phù hợp nhất + Mới nhất)
                    continue
                seen.add(key)
                aspects = {}
                if sub_json:
                    for k, v in json.loads(sub_json).items():
                        a = SUBRATING_KEYS.get(k.strip())
                        try:
                            if a:
                                aspects[a] = star_label(int(str(v).strip()[0]))
                        except ValueError:
                            pass
                split = place_split(pid)
                f.write(json.dumps({"id": cid, "place": pid, "split": split, "text": text[:2000],
                                    "stars": rating, "label": star_label(rating), "aspects": aspects},
                                   ensure_ascii=False) + "\n")
                stats[(split, star_label(rating))] += 1
                for a, l in aspects.items():
                    aspect_stats[(a, l)] += 1
    print("cảm xúc chung (tập, nhãn 0=tiêu cực 1=trung lập 2=tích cực):")
    for k in sorted(stats):
        print("  ", k, stats[k])
    print("khía cạnh:")
    for k in sorted(aspect_stats):
        print("  ", k, aspect_stats[k])


if __name__ == "__main__":
    main()
