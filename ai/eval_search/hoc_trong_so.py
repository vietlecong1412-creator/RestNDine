"""Bản nhẹ của "học xếp hạng": hồi quy logistic trên các điểm thành phần thay cho công thức, đo trong đúng bộ mô phỏng của danh_gia.py.
Chỉ dùng câu dev; kiểm chéo 7 phần theo câu hỏi: câu nào cũng được chấm bằng trọng số không học từ nó. In cả cặp chưa chấm."""
import functools
from danh_gia import *
import numpy as np, search as S
from search import Encoder, Searcher, _rrf


def memo(f):
    m = {}
    def g(self, x):
        k = (id(self), tuple(x) if isinstance(x, list) else frozenset(x))
        if k not in m: m[k] = f(self, x)
        return m[k]
    return g


qs = [q for q in load("cau_hoi.json") if not q.get("thi")]; cu, moi, noi, nhan = load("y_dinh.json"), load("y_dinh_moi.json"), places(), load("nhan.json", {})
s = Searcher(Encoder()); s.enc = functools.partial(memo(lambda enc, x: enc(x)), s.enc); s._reason = lambda *a: None
Searcher._cover, S.BM25.score, S._mentions = memo(Searcher._cover), memo(S.BM25.score), functools.lru_cache(None)(S._mentions)
pos = {int(i): n for n, i in enumerate(s.ids)}
names = ["gần nghĩa", "hạng gần nghĩa", "từ", "từ ở tên", "cụm", "bình luận", "đáp ứng", "có AI"]


def feats(d):
    cos = s.vecs @ s.enc([d])[0]; m = s._marks(d); la, lh = s.lex[m]; t = la.query_terms(d, m); p = {x for x in t if "_" in x and x in la.df}
    ph = s._dish(d)[0] if m else None; f = S._mentions(ph) if ph else {}; sd = np.array([f.get(int(i), 0) for i in s.ids], float)
    n = lambda x: x / max(x.max(), 1e-9)  # noqa: E731
    return np.stack([(cos - cos.mean()) / cos.std() / 4, _rrf(cos) * 60, n(la.score(t)), n(lh.score(t)), n(la.score(p) + lh.score(p)) if p else 0 * cos,
                     n(np.log1p(sd)), s._cover(t) if m and t else 0 * cos + 1, s.prior], 1)


def fit(ids, l2=1.0):  # mỗi câu hỏi nặng như nhau
    X, Y, c = [], [], []
    for q in ids:
        lab = nhan.get(str(q), {})
        for i, y in lab.items(): X.append(F[q][pos[int(i)]]); Y.append(y); c.append(1 / len(lab))
    A = np.c_[X, np.ones(len(X))]; Y = np.array(Y); c = np.array(c) / np.mean(c); w = np.zeros(A.shape[1])
    for _ in range(50):
        p = 1 / (1 + np.exp(-A @ w)); H = (A * (c * p * (1 - p))[:, None]).T @ A + np.diag([l2] * (len(w) - 1) + [1e-6])
        w -= np.linalg.solve(H, A.T @ (c * (p - Y)) + np.r_[l2 * w[:-1], 0])
    return w


res, new = {}, (S.COVER_MIN, S.COVER_POW)
S.COVER_MIN, S.COVER_POW = 0, 0; res["cũ"] = {q["id"]: draw(s, cu[str(q["id"])], noi) for q in qs}
S.COVER_MIN, S.COVER_POW = new; res["mới"] = {q["id"]: draw(s, moi[str(q["id"])], noi) for q in qs}
F = {q["id"]: feats(moi[str(q["id"])]["query"]) for q in qs if moi[str(q["id"])]["query"]}
u = np.array(list(F)); np.random.default_rng(0).shuffle(u); W = {}
for f in np.array_split(u, 7):
    w = fit([q for q in u if q not in f]); W.update({int(q): w for q in f})
goc = s.search


def search(d, allowed, k):  # như search() nhưng xếp theo xác suất đúng học được
    p = 1 / (1 + np.exp(-(F[now] @ W[now][:-1] + W[now][-1])))
    hits = [{**h, "score": float(p[pos[h["id"]]])} for h in goc(d, allowed, len(pos))]
    return sorted(hits, key=lambda h: -h["score"])[:k]


s.search = search; res["máy học"] = {}
for q in qs: now = q["id"]; res["máy học"][now] = draw(s, moi[str(now)], noi)
pts = {k: report(k, qs, r, nhan) for k, r in res.items()}
rnd = random.Random(1)
for a, b in (("cũ", "mới"), ("mới", "máy học")):
    d = [pts[b][q["id"]] - pts[a][q["id"]] for q in qs]; t = sorted(sum(rnd.choices(d, k=len(d))) / len(d) for _ in range(5000))
    print(f"{b} so với {a}: {sum(d) / len(d):+.1%}, khoảng tin cậy 95% {t[125]:+.1%} đến {t[4875]:+.1%}")
print("trọng số", {k: round(float(v), 2) for k, v in zip(names, fit(F))})
dump(qs, {q["id"]: list({i: 0 for r in res.values() for i, _ in r[q["id"]]}.items()) for q in qs}, nhan)
