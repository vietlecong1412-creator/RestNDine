"""Chấm cuối: bản cũ (không kiểm câu tìm, không tính độ đáp ứng) và bản mới trên câu thi. Chạy lần đầu in cặp chưa chấm (trộn hai bản)."""
from danh_gia import *
import time, search as S
from search import Encoder, Searcher
qs=[q for q in load("cau_hoi.json") if bool(q.get("thi")) == ("dev" not in sys.argv)]; noi,nhan=places(),load("nhan.json",{})
s=Searcher(Encoder()); new=(S.COVER_MIN,S.COVER_POW); out={}
for ten,yd,cv in (("cũ","y_dinh.json",(0,0)),("mới","y_dinh_moi.json",new)):
    S.COVER_MIN,S.COVER_POW=cv; yd=load(yd); t=time.time()
    out[ten]={q["id"]:draw(s,yd[str(q["id"])],noi) for q in qs}; print(ten,f"{(time.time()-t)/len(qs):.2f} s/câu",flush=True)
p={k:report(k,qs,r,nhan) for k,r in out.items()}
dump(qs,{q["id"]:list({**dict(out["cũ"][q["id"]]),**dict(out["mới"][q["id"]])}.items()) for q in qs},nhan)
rnd=random.Random(1); d=[p["mới"][q["id"]]-p["cũ"][q["id"]] for q in qs]
b=sorted(sum(rnd.choices(d,k=len(d)))/len(d) for _ in range(5000)); print(f"\n= chênh {sum(d)/len(d):+.1%}, khoảng tin cậy 95% {b[125]:+.1%} đến {b[4875]:+.1%}; câu tốt lên {sum(x>.02 for x in d)}, kém đi {sum(x<-.02 for x in d)}")
if "dev" in sys.argv or "--chitiet" in sys.argv:
    for q in qs: print(q["id"],q["q"],f"{p['cũ'][q['id']]:.0%} -> {p['mới'][q['id']]:.0%}")
