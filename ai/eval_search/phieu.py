"""Phiếu cho người thứ hai chấm lại, để biết nhãn đáng tin tới đâu.
  python phieu.py             # tạo phieu_cham.html: 200 cặp ngẫu nhiên (100 câu dev, 100 câu thi), không hiện nhãn đã có
  python phieu.py ket_qua.json  # so tệp tải về từ phiếu với nhan.json"""
import collections, html
from danh_gia import *
qs = {str(q["id"]): q for q in load("cau_hoi.json")}; nhan = load("nhan.json")
if len(sys.argv) > 1:
    kq = {k: v for k, v in json.load(open(sys.argv[1], encoding="utf-8")).items() if v in (0, 1)}  # 2 = không chắc
    cap = [(nhan[k.split("-")[0]][k.split("-")[1]], v) for k, v in kq.items()]; n = len(cap); c = collections.Counter(cap)
    po = (c[1, 1] + c[0, 0]) / n; a, b = sum(x for x, _ in cap) / n, sum(y for _, y in cap) / n; pe = a * b + (1 - a) * (1 - b)
    print(f"{n} cặp, trùng {po:.1%}, kappa {(po - pe) / (1 - pe) if pe < 1 else 1:.2f}; nhãn cũ đúng–bạn sai {c[1, 0]}, nhãn cũ sai–bạn đúng {c[0, 1]}")
    for k, v in kq.items():
        q, i = k.split("-")
        if nhan[q][i] != v: print(f"  {qs[q]['q']} | {i} | cũ {nhan[q][i]} bạn {v}")
    sys.exit()
import search as S
by = collections.defaultdict(list)
for p, t in S._comments(): by[p].append(t)
ten = {p["id"]: p for p in load("noi.json")}; mo_ta = {r[0]: r for r in S._places()}; rnd = random.Random(2612); e = html.escape; chon = []
for thi in (False, True): chon += rnd.sample([(q, i) for q, d in nhan.items() if bool(qs[q].get("thi")) == thi for i in d], 100)
chon.sort(key=lambda x: int(x[0])); rows, truoc = [], None
for q, i in chon:
    if q != truoc: rows.append(f"<h2>{e(qs[q]['q'])}</h2>"); truoc = q
    p, r = ten[int(i)], mo_ta[int(i)]; cm = [m[0].strip() for t in by[int(i)] if (m := re.search(r".{0,60}(?:" + qs[q]["ev"] + r").{0,60}", t))]
    k = f"{q}-{i}"; nut = "".join(f'<label><input type=radio name="{k}" value={v}> {t}</label>' for v, t in ((1, "Đúng"), (0, "Sai"), (2, "Không chắc")))
    rows.append(f"<fieldset><legend>{e(p['name'])}</legend><p>{e(str(r[2] or ''))}. {e(str(r[3] or '')[:300])}</p><p>{len(cm)}/{len(by[int(i)])} bình luận nhắc tới"
                + "".join(f"<br>– {e(x)}" for x in cm[:3]) + f"</p>{nut}</fieldset>")
open(os.path.join(HERE, "phieu_cham.html"), "w", encoding="utf-8").write("""<!DOCTYPE html><html lang=vi><meta charset=utf-8><meta name=viewport content="width=device-width"><title>Phiếu chấm lại</title>
<style>body{font:16px/1.5 system-ui;max-width:760px;margin:auto;padding:0 16px 80px}fieldset{margin:12px 0;border:1px solid #bbb}legend{font-weight:600}label{display:inline-block;padding:8px 16px 8px 0}p{margin:4px 0}
#thanh{position:fixed;bottom:0;left:0;right:0;background:#fff;border-top:1px solid #bbb;padding:10px;text-align:center}button{font:inherit;padding:6px 16px}</style>
<h1>Phiếu chấm lại 200 cặp</h1><p>Mỗi ô là một quán được gợi ý cho câu hỏi phía trên. Chọn Đúng nếu quán đáp ứng đúng điều người hỏi cần (có bán món đó, có đặc điểm đó), Sai nếu không. Ngon hay dở không tính. Trang tự lưu, có thể nghỉ giữa chừng.</p><form>"""
    + "\n".join(rows) + """</form><div id=thanh><span id=dem aria-live=polite></span> <button id=tai>Tải kết quả</button></div>
<script>const K='phieu_cham',d=JSON.parse(localStorage[K]||'{}'),f=document.forms[0],dem=()=>document.getElementById('dem').textContent=Object.keys(d).length+'/200';
for(const k in d){const x=f.querySelector(`[name="${k}"][value="${d[k]}"]`);if(x)x.checked=true}dem();
f.onchange=e=>{d[e.target.name]=+e.target.value;localStorage[K]=JSON.stringify(d);dem()};
document.getElementById('tai').onclick=()=>{const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([JSON.stringify(d)],{type:'application/json'}));a.download='ket_qua.json';a.click()}</script></html>""")
print("200 cặp ->", "phieu_cham.html")
