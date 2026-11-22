"""So tóm tắt bộ 100 nơi trước / sau khi hiệu chỉnh đầu cảm xúc (calibrate.py).

Thước đo khách quan: tỷ lệ khen / trung lập / chê AI báo cho mỗi nơi so với tỷ lệ theo số sao thật
(4–5★ khen, 3★ trung lập, 1–2★ chê), và tỷ lệ lượt nhắc khía cạnh bị coi là trung lập (không khen, không chê).

  python compare_calib.py [tên nơi cần in trước/sau ...]
"""
import json
import sys

from common import ROOT, connect

EVAL = ROOT / "eval"


def star_pct(cur, pid):
    cur.execute("""SELECT SUM(CASE WHEN Rating >= 4 THEN 1 ELSE 0 END), SUM(CASE WHEN Rating = 3 THEN 1 ELSE 0 END),
                          SUM(CASE WHEN Rating <= 2 THEN 1 ELSE 0 END)
                   FROM PlaceComments WHERE PlaceId = ? AND Rating IS NOT NULL AND AnalyzedAt IS NOT NULL""", pid)
    p, u, n = (x or 0 for x in cur.fetchone())
    t = p + u + n
    return {"pos": 100 * p / t, "neu": 100 * u / t, "neg": 100 * n / t} if t else None


def aspect_neutral(d):
    m = sum(a["mentions"] for a in d["aspects"])
    pn = sum(a["pos"] + a["neg"] for a in d["aspects"])
    return 100 * (m - pn) / m if m else None


def main():
    before = json.loads((EVAL / "big_before_calib.json").read_text(encoding="utf-8"))
    sample = json.loads((EVAL / "sample_big.json").read_text(encoding="utf-8"))
    cur = connect().cursor()
    err = {"before": {"pos": [], "neu": [], "neg": []}, "after": {"pos": [], "neu": [], "neg": []}}
    neu_asp = {"before": [], "after": []}
    names = {}
    for s in sample:
        pid = s["id"]
        cur.execute("SELECT Name, AiAnalysisJson FROM Places WHERE Id = ?", pid)
        name, j = cur.fetchone()
        names[pid] = name
        b, a = before.get(str(pid)), json.loads(j) if j else None
        if not (a and b):
            continue
        truth = star_pct(cur, pid)
        for tag, d in (("before", b), ("after", a)):
            for k in ("pos", "neu", "neg"):
                err[tag][k].append(abs(d["sentimentPct"][k] - truth[k]))
            v = aspect_neutral(d)
            if v is not None:
                neu_asp[tag].append(v)
    n = len(err["before"]["pos"])
    print(f"{n} nơi có tóm tắt cả trước và sau\n")
    print("Sai lệch trung bình (điểm %) giữa tỷ lệ AI báo và tỷ lệ theo số sao thật:")
    for k, label in (("pos", "khen"), ("neu", "trung lập"), ("neg", "chê")):
        bb, aa = sum(err["before"][k]) / n, sum(err["after"][k]) / n
        print(f"  {label:10} trước {bb:5.1f} · sau {aa:5.1f}")
    print("Lượt nhắc khía cạnh bị coi là trung lập (trung bình mỗi nơi):"
          f" trước {sum(neu_asp['before']) / len(neu_asp['before']):.1f}% · sau {sum(neu_asp['after']) / len(neu_asp['after']):.1f}%")

    for q in sys.argv[1:]:
        for pid, name in names.items():
            if q.lower() in name.lower():
                cur.execute("SELECT AiAnalysisJson FROM Places WHERE Id = ?", pid)
                j = cur.fetchone()[0]
                for tag, d in (("TRƯỚC", before.get(str(pid))), ("SAU", json.loads(j) if j else None)):
                    print(f"\n== {name} · {tag}")
                    if not d:
                        print("  (chưa đủ thông tin)")
                        continue
                    print("  sao thật:", {k: round(v) for k, v in star_pct(cur, pid).items()}, "· AI:", d["sentimentPct"])
                    print("  " + d["summary"])
                    for p in d["pros"]:
                        print("  + " + p["text"])
                    for c in d["cons"]:
                        print("  - " + c["text"])


if __name__ == "__main__":
    main()
