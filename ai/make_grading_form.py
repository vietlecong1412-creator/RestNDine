"""Trang chấm tay độc lập: mỗi địa điểm hiện bản tóm tắt AI cạnh các bài đánh giá gốc của khách (không hiện điểm của
người chấm khác, không hiện số liệu trung gian của hệ thống), để người chấm đối chiếu với dữ liệu thật.

  python make_grading_form.py [--set big] [--reviews 40]   -> ai/eval/grading_form_<set>.html

Kết quả lưu trong trình duyệt (localStorage) và tải về bằng nút "Tải kết quả" (cham_tay_<set>.json).
So độ đồng thuận với điểm của người chấm kia: python make_grading_form.py --agree <file json tải về>
"""
import html
import json
import random
import sys

from common import ROOT, connect

OUT = ROOT / "eval"
CRITERIA = [
    ("dung_y_chinh", "Đúng ý chính", "Điểm khen và điểm chê lớn nhất trong tóm tắt khớp với những gì khách thật sự nói nhiều nhất."),
    ("khong_bia", "Không bịa", "Không có ý / chi tiết / mức độ ('đa số', 'nhiều người') nào sai so với các bài đánh giá."),
    ("du_diem_che", "Đủ điểm chê", "Không bỏ sót điều khách hay phàn nàn."),
]


def opt(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


def build(set_name, n_reviews):
    sample = json.loads((OUT / f"sample_{set_name}.json").read_text(encoding="utf-8"))
    order = sample[:]
    random.Random(2026).shuffle(order)  # xáo trộn: chấm 30 nơi đầu vẫn đủ đa dạng
    cur = connect().cursor()
    cards = []
    for i, s in enumerate(order, 1):
        cur.execute("SELECT Name, AiAnalysisJson FROM Places WHERE Id = ?", s["id"])
        name, j = cur.fetchone()
        cur.execute(f"""SELECT TOP {int(n_reviews)} Rating, CreatedAt, Content FROM PlaceComments
                        WHERE PlaceId = ? AND Content IS NOT NULL AND LEN(Content) > 0
                        ORDER BY CASE WHEN GoogleRank IS NULL THEN 1 ELSE 0 END, GoogleRank, CreatedAt DESC""", s["id"])
        reviews = cur.fetchall()
        cur.execute("SELECT COUNT(*) FROM PlaceComments WHERE PlaceId = ? AND Content IS NOT NULL", s["id"])
        total = cur.fetchone()[0]
        if j:
            d = json.loads(j)
            pts = "".join(f"<li class='{cls}'>{html.escape(p['text'])}</li>"
                          for cls, lst in (("pro", d["pros"]), ("con", d["cons"])) for p in lst)
            trends = "".join(f"<li class='{'pro' if t['direction'] == 'up' else 'con'}'>12 tháng gần đây: {html.escape(t['label'])} "
                             f"{'tốt hơn' if t['direction'] == 'up' else 'kém hơn'}</li>" for t in d.get("trends") or [])
            ai = f"<p class='sum'>{html.escape(d['summary'])}</p><ul>{trends}{pts}</ul>"
        else:
            ai = "<p class='sum muted'>Hiện chưa đủ thông tin để tóm tắt.</p>"
        revs = "".join(f"<li><b>{'★' * int(r[0] or 0)}</b> <small>{r[1].strftime('%m/%Y') if r[1] else ''}</small> {html.escape(r[2])}</li>" for r in reviews)
        radios = "".join(
            f"<div class='crit'><span title='{html.escape(tip)}'>{label}</span>"
            f"<label><input type='radio' name='{s['id']}_{key}' value='1'> Đạt</label>"
            f"<label><input type='radio' name='{s['id']}_{key}' value='0'> Không</label></div>"
            for key, label, tip in CRITERIA)
        cards.append(f"""<section data-id="{s['id']}"><h2>{i}. {html.escape(name)}</h2>
<div class="cols"><div><h3>Tóm tắt AI</h3>{ai}
<div class="grade">{radios}<textarea name="{s['id']}_note" placeholder="Ghi chú (ý nào sai, thiếu gì)"></textarea></div></div>
<div><h3>Bài đánh giá gốc ({len(reviews)} / {total} bài, phù hợp nhất trước)</h3><ol class="revs">{revs}</ol></div></div></section>""")
    crit_help = "".join(f"<li><b>{label}</b>: {html.escape(tip)}</li>" for _, label, tip in CRITERIA)
    page = f"""<!doctype html><html lang="vi"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Chấm tóm tắt AI</title>
<style>
:root{{--bg:#fff;--fg:#1f2328;--muted:#6b7280;--line:#e5e7eb;--card:#f8fafc;--pro:#16a34a;--con:#dc2626;--acc:#ea580c}}
@media (prefers-color-scheme:dark){{:root{{--bg:#111418;--fg:#e6e8eb;--muted:#9aa3ad;--line:#2b3138;--card:#181c21}}}}
body{{background:var(--bg);color:var(--fg);font:15px/1.55 system-ui,sans-serif;margin:0;padding:16px}}
header{{position:sticky;top:0;background:var(--bg);border-bottom:1px solid var(--line);padding:8px 0;z-index:2;display:flex;gap:12px;align-items:center;flex-wrap:wrap}}
button{{background:var(--acc);color:#fff;border:0;border-radius:8px;padding:8px 14px;font-weight:600;cursor:pointer}}
section{{border:1px solid var(--line);border-radius:12px;padding:12px 14px;margin:14px 0;background:var(--card)}}
section.done{{border-color:var(--pro)}} h2{{margin:0 0 8px;font-size:17px}} h3{{margin:4px 0;font-size:14px;color:var(--muted)}}
.cols{{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.3fr);gap:16px}}
@media (max-width:800px){{.cols{{grid-template-columns:1fr}}}}
.sum{{font-size:15.5px}} .muted{{color:var(--muted)}} li.pro::marker{{content:"✓ ";color:var(--pro)}} li.con::marker{{content:"✕ ";color:var(--con)}}
.revs{{max-height:420px;overflow:auto;padding-left:22px;font-size:13.5px}} .revs li{{margin-bottom:6px}} small{{color:var(--muted)}}
.crit{{display:flex;gap:12px;align-items:center;margin:4px 0}} .crit span{{min-width:110px;font-weight:600;border-bottom:1px dotted var(--muted);cursor:help}}
textarea{{width:100%;min-height:44px;background:var(--bg);color:var(--fg);border:1px solid var(--line);border-radius:8px;padding:6px}}
</style>
<h1>Chấm tóm tắt AI — {len(order)} địa điểm</h1>
<p>Đọc tóm tắt bên trái, đối chiếu với bài đánh giá gốc bên phải, rồi chấm 3 tiêu chí. Nên chấm <b>ít nhất 30 nơi đầu</b>
(đã xáo trộn ngẫu nhiên). Kết quả tự lưu trong trình duyệt; xong bấm <b>Tải kết quả</b> và gửi file cho Claude.</p>
<ul>{crit_help}</ul>
<header><button id="dl">Tải kết quả</button><span id="prog"></span></header>
{''.join(cards)}
<script>
const KEY = 'grading_{set_name}';
let state = {{}};
try {{ state = JSON.parse(localStorage.getItem(KEY) || '{{}}'); }} catch (e) {{}}
const save = () => {{ try {{ localStorage.setItem(KEY, JSON.stringify(state)); }} catch (e) {{}} }};
document.querySelectorAll('input[type=radio],textarea').forEach(el => {{
  if (el.type === 'radio') {{ if (state[el.name] === el.value) el.checked = true; }}
  else if (state[el.name]) el.value = state[el.name];
  el.addEventListener('input', () => {{ state[el.name] = el.value; save(); progress(); }});
  el.addEventListener('change', () => {{ state[el.name] = el.value; save(); progress(); }});
}});
function result() {{
  const out = {{}};
  document.querySelectorAll('section[data-id]').forEach(s => {{
    const id = s.dataset.id, r = {{}};
    {json.dumps([k for k, _, _ in CRITERIA])}.forEach(k => {{ if (state[id + '_' + k] !== undefined) r[k] = +state[id + '_' + k]; }});
    if (state[id + '_note']) r.ghi_chu = state[id + '_note'];
    if (Object.keys(r).length) out[id] = r;
  }});
  return out;
}}
function progress() {{
  let done = 0;
  document.querySelectorAll('section[data-id]').forEach(s => {{
    const ok = {json.dumps([k for k, _, _ in CRITERIA])}.every(k => state[s.dataset.id + '_' + k] !== undefined);
    s.classList.toggle('done', ok); done += ok;
  }});
  document.getElementById('prog').textContent = 'Đã chấm đủ: ' + done + ' / {len(order)}';
}}
document.getElementById('dl').onclick = () => {{
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify(result(), null, 1)], {{type: 'application/json'}}));
  a.download = 'cham_tay_{set_name}.json'; a.click();
}};
progress();
</script></html>"""
    path = OUT / f"grading_form_{set_name}.html"
    path.write_text(page, encoding="utf-8")
    print("trang chấm:", path)


def agreement(set_name, other_path):
    """% đồng ý và hệ số kappa của Cohen giữa hai người chấm trên các nơi cả hai đều chấm."""
    mine = json.loads((OUT / f"judgments_{set_name}.json").read_text(encoding="utf-8"))
    theirs = json.loads(open(other_path, encoding="utf-8").read())
    for key, label, _ in CRITERIA:
        pairs = [(mine[i][key], theirs[i][key]) for i in theirs if i in mine and key in theirs[i] and key in mine[i]]
        if not pairs:
            continue
        n = len(pairs)
        agree = sum(a == b for a, b in pairs) / n
        pa, pb = sum(a for a, _ in pairs) / n, sum(b for _, b in pairs) / n
        pe = pa * pb + (1 - pa) * (1 - pb)
        kappa = (agree - pe) / (1 - pe) if pe < 1 else 1.0
        print(f"{label}: {n} nơi · đồng ý {agree:.0%} · kappa {kappa:.2f} · "
              f"Claude đạt {sum(a for a, _ in pairs)}/{n} · người chấm kia đạt {sum(b for _, b in pairs)}/{n}")
        for i in theirs:
            if i in mine and key in theirs[i] and mine[i].get(key) != theirs[i][key]:
                print(f"   khác nhau ở #{i}: Claude {mine[i].get(key)} ({mine[i].get('ghi_chu', '')[:60]}) · "
                      f"kia {theirs[i][key]} ({theirs[i].get('ghi_chu', '')[:60]})")


if __name__ == "__main__":
    s = opt("--set", "big")
    if "--agree" in sys.argv:
        agreement(s, opt("--agree", ""))
    else:
        build(s, opt("--reviews", 40))
