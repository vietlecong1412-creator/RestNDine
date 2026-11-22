"""Đánh giá bản tóm tắt AI trên 30 địa điểm chọn phân tầng (loại hình × mức điểm × số bài).

  python eval_summaries.py --run        chọn mẫu, viết tóm tắt (GPU + Ollama), xuất bảng chấm
  python eval_summaries.py              chỉ xuất lại bảng chấm và chỉ số từ kết quả đã có

Chỉ số tự động: tỷ lệ Qwen viết đạt ngay / phải viết lại / rơi về bản trích câu, số ý còn sai chiều dữ liệu
(chạy lại bộ kiểm tra), tỷ lệ ý có câu gốc, số khách trung bình đứng sau mỗi câu gốc, tỷ lệ bài nghi vấn.

Chấm tay (ai/eval/judgments.json, mỗi nơi 3 tiêu chí 0/1):
  dung_y_chinh   tóm tắt nêu đúng điểm khen và điểm chê lớn nhất so với số liệu + câu gốc
  khong_bia      không có ý nào thiếu căn cứ trong dữ liệu
  du_diem_che    không bỏ sót điểm chê đáng kể (khía cạnh trong danh sách chê)
"""
import html
import json
import os
import random
import sys
from collections import Counter
from pathlib import Path

from common import ROOT, connect

OUT = ROOT / "eval"
SAMPLE = OUT / "sample.json"
JUDGE = OUT / "judgments.json"
HTML = "summaries_eval.html"


def pick_sample(cur, n=30, seed=7, exclude=frozenset()):
    cur.execute("""
        SELECT p.Id, c.Slug, p.GoogleRating, (SELECT COUNT(*) FROM PlaceComments x WHERE x.PlaceId = p.Id AND x.AnalyzedAt IS NOT NULL)
        FROM Places p JOIN PlaceCategoryAssignments a ON a.PlacesId = p.Id JOIN PlaceCategories c ON c.Id = a.CategoriesId
        WHERE p.IsApproved = 1""")
    strata = {}
    for pid, slug, rating, cnt in cur.fetchall():
        if cnt < 5 or pid in exclude:
            continue
        band = "cao" if (rating or 0) >= 4.5 else "giữa" if (rating or 0) >= 3.8 else "thấp"
        size = "ít bài" if cnt < 40 else "nhiều bài"
        strata.setdefault((slug, band, size), []).append(pid)
    rnd = random.Random(seed)
    keys = sorted(strata)
    picked = []
    while len(picked) < n and any(strata.values()):
        for k in keys:
            if strata[k] and len(picked) < n:
                pid = strata[k].pop(rnd.randrange(len(strata[k])))
                picked.append({"id": pid, "stratum": " · ".join(k)})
    return picked


def run(sample):
    from analyze import Analyzer
    from pipeline import summarize_place
    from summarize import LlmUnavailable, summarize
    an = Analyzer(os.environ.get("AI_SUMMARY_DEVICE", "cpu"))  # GPU chỉ để cho Qwen
    cn = connect()
    for i, s in enumerate(sample, 1):
        try:
            name, how = summarize_place(cn, s["id"], summarize, an)
        except LlmUnavailable as e:
            print(f"Qwen không trả lời ({e}); dừng, chạy lại để làm tiếp")
            return
        s["how"] = how
        print(f"  {i}/{len(sample)} {name[:40]} · {how}", flush=True)
        SAMPLE.write_text(json.dumps(sample, ensure_ascii=False, indent=1), encoding="utf-8")


def report(sample):
    cur = connect().cursor()
    docs = {}
    for s in sample:
        cur.execute("SELECT Name, AiAnalysisJson FROM Places WHERE Id = ?", s["id"])
        name, j = cur.fetchone()
        if j:
            docs[s["id"]] = (name, json.loads(j))
    how = Counter(s.get("how", "?") for s in sample)
    points = [p for _, d in docs.values() for p in d["pros"] + d["cons"]]
    quotes = [q for _, d in docs.values() for q in d["quotes"]]
    with_quote = sum(1 for p in points if p.get("quotes"))
    susp = sum(d.get("suspicious", 0) for _, d in docs.values())
    total = sum(d["reviewCount"] for _, d in docs.values())
    lines = [f"{len(docs)} địa điểm · Qwen đạt ngay {how['llm']}, viết lại {how['llm-retry']}, bỏ bớt câu sai {how['llm-repaired']}, bản trích câu {how['extractive']}",
             f"Ý có câu gốc: {with_quote}/{len(points)}",
             f"Số khách trung bình đứng sau một câu gốc: {sum(q.get('support', 1) for q in quotes) / max(1, len(quotes)):.1f}",
             f"Bài nghi vấn (giảm trọng số): {susp}/{total} ({100 * susp / max(1, total):.1f}%)"]

    judged = json.loads(JUDGE.read_text(encoding="utf-8")) if JUDGE.exists() else {}
    if judged:
        for k in ("dung_y_chinh", "khong_bia", "du_diem_che"):
            ok = sum(1 for v in judged.values() if v.get(k) == 1)
            lines.append(f"Chấm tay · {k}: {ok}/{len(judged)}")
    print("\n".join(lines))

    rows = []
    for s in sample:
        if s["id"] not in docs:
            continue
        name, d = docs[s["id"]]
        q = {x["id"]: x for x in d["quotes"]}
        pts = "".join(
            f"<li class='{cls}'>{html.escape(p['text'])}"
            + "".join(f"<blockquote>“{html.escape(q[i]['text'])}” <small>({q[i].get('support', 1)} khách)</small></blockquote>"
                      for i in p.get("quotes", []) if i in q) + "</li>"
            for cls, lst in (("pro", d["pros"]), ("con", d["cons"])) for p in lst)
        asp = ", ".join(f"{a['label']} {a['posPct']}%↑ {a['negPct']}%↓ ({a['mentions']})" for a in d["aspects"])
        j = judged.get(str(s["id"]), {})
        rows.append(f"""<section><h2>{html.escape(name)} <small>#{s['id']} · {html.escape(s['stratum'])} · {s.get('how', '')}</small></h2>
<p class='meta'>{d['reviewCount']} bài · tích cực {d['sentimentPct']['pos']}% · tiêu cực {d['sentimentPct']['neg']}% ·
nghi vấn {d.get('suspicious', 0)} · khen nổi bật: {', '.join(d.get('praise', [])) or '—'} · chê đáng kể: {', '.join(d.get('complaints', [])) or '—'}</p>
<p class='meta'>{html.escape(asp)}</p><p class='sum'>{html.escape(d['summary'])}</p><ul>{pts}</ul>
<p class='judge'>Đúng ý chính: {j.get('dung_y_chinh', '?')} · Không bịa: {j.get('khong_bia', '?')} · Đủ điểm chê: {j.get('du_diem_che', '?')}
{html.escape(j.get('ghi_chu', ''))}</p></section>""")
    page = f"""<!doctype html><meta charset="utf-8"><title>Đánh giá tóm tắt AI</title>
<style>body{{font:15px/1.5 system-ui;max-width:900px;margin:24px auto;padding:0 16px}}section{{border-top:1px solid #ddd;padding:12px 0}}
small,.meta{{color:#666}}.sum{{font-size:16px}}li.pro::marker{{content:"✓ ";color:#16a34a}}li.con::marker{{content:"✕ ";color:#dc2626}}
blockquote{{margin:2px 0 6px 12px;color:#555;font-style:italic}}.judge{{background:#f5f5f5;padding:6px}}</style>
<h1>Đánh giá tóm tắt AI</h1><pre>{html.escape(chr(10).join(lines))}</pre>{''.join(rows)}"""
    (OUT / HTML).write_text(page, encoding="utf-8")
    print("bảng chấm:", OUT / HTML)


def main():
    global SAMPLE, JUDGE, HTML
    OUT.mkdir(exist_ok=True)
    exclude = set()
    if "--set" in sys.argv:  # bộ mẫu khác, không trùng nơi đã dùng để chỉnh quy tắc: --set new
        name = sys.argv[sys.argv.index("--set") + 1]
        # không trùng nơi nào trong các mẫu trước (đã dùng để chỉnh quy tắc)
        exclude = {s["id"] for f in OUT.glob("sample*.json") for s in json.loads(f.read_text(encoding="utf-8"))}
        SAMPLE, JUDGE, HTML = OUT / f"sample_{name}.json", OUT / f"judgments_{name}.json", f"summaries_eval_{name}.html"
    if SAMPLE.exists():
        sample = json.loads(SAMPLE.read_text(encoding="utf-8"))
    else:
        n = int(sys.argv[sys.argv.index("--n") + 1]) if "--n" in sys.argv else 30
        sample = pick_sample(connect().cursor(), n=n, seed=11 if exclude else 7, exclude=exclude)
        SAMPLE.write_text(json.dumps(sample, ensure_ascii=False, indent=1), encoding="utf-8")
    if "--run" in sys.argv:
        run(sample)
    report(sample)


if __name__ == "__main__":
    main()
