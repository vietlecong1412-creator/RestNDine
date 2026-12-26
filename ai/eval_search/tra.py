"""tra.py "<regex>" id,id,... : số bình luận nhắc tới + trích; hoặc tra.py gio id,id: giờ mở cửa"""
import sys, re, json, unicodedata; sys.path.insert(0, "..")
from common import connect
c = connect().cursor(); a = sys.argv[1:]
for pat, ids in zip(a[::2], a[1::2]):
    print("##", pat)
    for i in ids.split(","):
        n, h = c.execute("select Name,HoursJson from Places where Id=?", i).fetchone()
        if pat == "gio":
            try: j = json.loads(h or "null"); print(i, n[:30], json.dumps(j, ensure_ascii=False)[:110])
            except ValueError: print(i, n[:30], h)
            continue
        t = [unicodedata.normalize("NFC", r[0] or "").lower() for r in c.execute("select Content from PlaceComments where PlaceId=?", i)]
        m = [x for s in t if (x := re.search(r".{0,25}(?:" + pat + r").{0,25}", s))]
        print(i, n[:30], f"{len(m)}/{len(t)}", *[f"«{x.group(0)}»" for x in m[:1]])
