"""Tìm địa điểm theo câu hỏi tự nhiên ("lẩu cho nhóm 5 người, yên tĩnh, dưới 200k").

Mỗi nơi được ghép thành một đoạn văn (tên, loại, mô tả, tóm tắt AI, điểm cộng, tiện ích) rồi mã hoá bằng
bộ mã hoá Vietnamese_Embedding_v2 (bản đã tinh chỉnh trong models/review-cls). Câu hỏi được mã hoá
cùng cách, xếp hạng theo cosine. Lý do gợi ý là điểm cộng AI của nơi đó gần nghĩa với câu hỏi nhất.

  .venv\\Scripts\\python search.py build        # dựng lại data/search_index.npz (~5 phút GPU: thêm cuda; ~2 giờ CPU)
  .venv\\Scripts\\python search.py "lẩu yên tĩnh"
"""
import collections
import json
import os
import re
import sys
import unicodedata
from functools import lru_cache

import numpy as np
import pyodbc
import torch
from transformers import AutoModel, AutoTokenizer

from common import DATA_DIR, MODEL_DIR, connect, fold

INDEX = DATA_DIR / "search_index.npz"
RRF_K = 60
PAIR_SHARE = 0.3  # câu có dấu: cụm chiếm từ chừng này số nơi của một âm tiết thì âm tiết đó chỉ được tính trong cụm
COVER_MIN, COVER_POW = 0.2, 2.0  # chọn trên 71 câu của eval_search/ (danh_gia.py)
MIN_IDF = 1.6  # từ có trong hơn ~20% số nơi ("ngon", "quán", "không gian") không đủ để coi là hiểu câu hỏi


# Từ đệm hay gặp; bỏ dấu còn trùng với từ có nghĩa ("có"/"cỗ" -> co, "chỗ"/"chợ" -> cho) nên chỉ dùng trong cặp
STOP = set("co cho o la va voi cua cac mot nhung duoc khong rat toi minh ban nao gi de thi ma nhe a"
           " duoi tren gan day"  # "dưới 200k", "gần đây": giá và khoảng cách do web lọc riêng (nhiều quán nhồi "Gần Đây" vào tên)
           # câu xã giao / hỏi chung chung, không tả nơi nào ("xin chào", "giúp tôi", "hôm nay thời tiết thế nào")
           " xin chao giup hom nay the nao gi vay oi biet on hello hi ai bao nhieu can tim kiem thoi tiet bang may"
           " khoe bay gio quan an".split())  # "bạn khỏe không", "tìm quán", "ăn gì bây giờ": cụm "quán nhậu", "ăn vặt" vẫn giữ

# Tên món bỏ dấu thì trùng từ đệm (dê/để, cua/của, cháo/chào): câu có dấu vẫn giữ
FOOD = set("dê cua cháo chao giò nhúng gân lá tỏi".split())

MEALTIME = {"sáng", "trưa", "tối"}

# Cách viết khác nhau của cùng một thứ (người hỏi "bi-a", dữ liệu ghi "Bida" / "Billiards")
SYNONYMS = {"bi_a": {"bida", "billiards"}, "bida": {"bi_a", "billiards"}, "billiards": {"bida", "bi_a"}}


@lru_cache(maxsize=None)
def _bare(word):
    return fold(word).strip()


def _terms(text, marks=False):
    """Âm tiết (trừ từ đệm) + cặp âm tiết liền nhau, bỏ số (giá do web lọc riêng): "bún bò", "ổ cắm" khớp đúng cụm.
    [marks]: giữ dấu (câu hỏi gõ có dấu) để "phở bò" không lẫn "phố bờ"; không thì bỏ dấu (câu gõ không dấu)."""
    if marks:
        syl = re.findall(r"[^\W\d_]+", unicodedata.normalize("NFC", str(text).lower()))
    else:
        syl = re.findall(r"[a-z]+", fold(text))
    # "đà" đứng một mình không có nghĩa, chỉ tính trong cụm: "đà điểu" không khớp "Đà Lạt", "đà lạt" vẫn khớp
    stop = [w == "đà" or (_bare(w) in STOP and not (marks and w in FOOD)) for w in syl]
    return ([w for w, st in zip(syl, stop) if not st and len(w) > 1]
            + [a + "_" + b for a, b, sa, sb in zip(syl, syl[1:], stop, stop[1:]) if not (sa and sb)])  # "có ổ" ≠ "cỗ ở"


class Encoder:
    def __init__(self, device="cpu"):
        self.tok = AutoTokenizer.from_pretrained(MODEL_DIR / "encoder")
        self.model = AutoModel.from_pretrained(MODEL_DIR / "encoder").to(device).eval()
        self.device = device

    @torch.no_grad()
    def __call__(self, texts, max_len=256, bs=32, label=None):
        if not texts:
            return np.zeros((0, 1024), dtype=np.float32)
        # Mã hoá theo thứ tự độ dài để mỗi lô ít phần đệm (nhanh gấp vài lần), rồi trả về đúng thứ tự cũ
        order = sorted(range(len(texts)), key=lambda i: len(texts[i]))
        out = np.zeros((len(texts), 1024), dtype=np.float32)
        for k in range(0, len(order), bs):
            idx = order[k:k + bs]
            enc = self.tok([texts[i] for i in idx], truncation=True, max_length=max_len, padding=True,
                           return_tensors="pt").to(self.device)
            v = self.model(**enc).last_hidden_state[:, 0]  # bge-m3 dùng vector [CLS]
            out[idx] = torch.nn.functional.normalize(v.float(), dim=-1).cpu().numpy()
            if label and (k // bs) % 20 == 0:
                print(f"{label}: {k + len(idx)}/{len(texts)}", flush=True)
        return out


def _places():
    cn = connect()
    try:
        cur = cn.cursor()
        cur.execute("""
            SELECT p.Id, p.Name, p.GoogleCategory, p.Description, p.GoogleSummary, p.Amenities, p.AiAnalysisJson,
                   STRING_AGG(c.Name, ', ')
            FROM Places p
            LEFT JOIN PlaceCategoryAssignments a ON a.PlacesId = p.Id
            LEFT JOIN PlaceCategories c ON c.Id = a.CategoriesId
            WHERE p.IsApproved = 1
            GROUP BY p.Id, p.Name, p.GoogleCategory, p.Description, p.GoogleSummary, p.Amenities, p.AiAnalysisJson""")
        return cur.fetchall()
    finally:
        cn.close()


@lru_cache(maxsize=1)
def _comments():
    """[(id nơi, bình luận không chê viết thường)] giữ trong bộ nhớ (~140 MB): quét bằng SQL mất 7 s mỗi câu hỏi khi máy thiếu RAM.
    shortcut: bình luận mới chỉ được tính sau khi dựng lại chỉ mục hoặc bật lại dịch vụ, đủ dùng vì chỉ đếm số khách nhắc món."""
    cn = connect()
    try:
        rows = cn.cursor().execute("SELECT PlaceId, Content FROM PlaceComments WHERE ISNULL(Sentiment, 0) >= 0 AND Content <> N''")
        return [(int(p), unicodedata.normalize("NFC", t).lower()) for p, t in rows]
    finally:
        cn.close()


def _mentions(phrase):
    """{id nơi: số bình luận không chê có nhắc cụm này}, từ 2 bình luận trở lên (~0,1 s)."""
    try:
        n = collections.Counter(p for p, t in _comments() if phrase in t)
    except pyodbc.Error:
        return {}  # mất CSDL thì vẫn tìm được bằng chỉ mục
    return {p: c for p, c in n.items() if c >= 2}


def _pros(ai_json):
    try:
        a = json.loads(ai_json or "")
    except ValueError:
        return "", []
    pros = [p.get("text", "").strip() for p in a.get("pros") or a.get("Pros") or [] if p.get("text", "").strip()]
    return (a.get("summary") or a.get("Summary") or "").strip(), pros


def build(device="cpu"):
    enc = Encoder(device)
    ids, texts, pro_owner, pro_texts = [], [], [], []
    for pid, name, gcat, desc, gsum, amen, ai, cats in _places():
        summary, pros = _pros(ai)
        parts = [name, gcat, cats, desc, gsum, summary, " ".join(pros), amen]
        ids.append(pid)
        texts.append(". ".join(p.strip() for p in parts if p and p.strip())[:1500])
        for p in pros:
            pro_owner.append(pid)
            pro_texts.append(p)
    tmp = INDEX.with_suffix(".tmp.npz")  # ghi tạm rồi thay: dịch vụ đang chạy tự nạp lại, không đọc phải file dở
    np.savez_compressed(tmp, ids=np.array(ids), vecs=enc(texts, label="nơi").astype(np.float16), names=np.array(texts),
                        pro_owner=np.array(pro_owner),
                        pro_vecs=enc(pro_texts, max_len=96, label="điểm cộng").astype(np.float16),
                        pro_texts=np.array(pro_texts))
    os.replace(tmp, INDEX)
    print(f"{len(ids)} nơi, {len(pro_texts)} điểm cộng -> {INDEX}")


def _rrf(values):
    rank = np.empty(len(values), dtype=np.float32)
    rank[np.argsort(-values)] = np.arange(len(values))
    return 1 / (RRF_K + rank)


class BM25:
    def __init__(self, docs, k1=1.2, b=0.75):
        self.tf = [{} for _ in docs]
        df = {}
        for d, terms in enumerate(docs):
            for t in terms:
                self.tf[d][t] = self.tf[d].get(t, 0) + 1
            for t in self.tf[d]:
                df[t] = df.get(t, 0) + 1
        n = len(docs)
        self.df = df
        self.idf = {t: np.log(1 + (n - c + 0.5) / (c + 0.5)) for t, c in df.items()}
        lens = np.array([len(t) for t in docs], dtype=np.float32)
        self.norm = k1 * (1 - b + b * lens / max(lens.mean(), 1))
        self.k1 = k1

    def query_terms(self, query, marks):
        # Cụm có "ngon" không phải tên món: "phở bò ngon" không được lấy "bò ngon" của quán bò né
        terms = {t for t in _terms(query, marks) if "_" not in t or "ngon" not in t.split("_")}
        terms |= {w for t in terms for w in SYNONYMS.get(t, ())}
        for t in [t for t in terms if "_" in t and t in self.df]:
            # Không dấu: cụm có trong dữ liệu thì bỏ hai âm tiết lẻ ("lang man" không khớp "Làng Nướng").
            # Có dấu: bỏ âm tiết hầu như chỉ đi trong cụm ("lãng" ngoài "lãng mạn" là tên đường "Yên Lãng") và âm tiết
            # phổ biến hơn của cụm: "phở bò" cần "phở" (không lấy quán bò né), "thịt dê" cần "dê"; trừ buổi ("cơm trưa" cần "cơm")
            a, b = t.split("_")
            common = {max(a, b, key=lambda w: self.df.get(w, 0))} if a in terms and b in terms and not {a, b} & MEALTIME else set()
            terms -= {w for w in (a, b) if not marks or w in common or self.df[t] >= PAIR_SHARE * self.df.get(w, 0)}
        return terms

    def score(self, terms):
        out = np.zeros(len(self.tf), dtype=np.float32)
        for t in terms:
            idf = self.idf.get(t)
            if idf is None:
                continue
            for d, tf in enumerate(self.tf):
                f = tf.get(t)
                if f:
                    out[d] += idf * f * (self.k1 + 1) / (f + self.norm[d])
        return out


class Searcher:
    """Nạp chỉ mục một lần; mỗi câu hỏi chỉ mã hoá một câu (~0,1 s trên CPU)."""

    def __init__(self, encoder):
        _comments.cache_clear()
        _mentions("")  # nạp bình luận ngay lúc khởi động thay vì ở câu hỏi đầu tiên
        z = np.load(INDEX)
        self.enc = encoder
        self.ids, self.vecs, self.texts = z["ids"], z["vecs"].astype(np.float32), z["names"]
        self.pro_owner, self.pro_vecs = z["pro_owner"], z["pro_vecs"].astype(np.float32)
        self.pro_texts = z["pro_texts"]
        # Nơi chưa có điểm cộng AI (ít bình luận) dễ lên đầu vì đoạn văn ngắn; hạ nhẹ để nơi có đánh giá thật đứng trước
        self.prior = np.where(np.isin(self.ids, self.pro_owner), 1.0, 0.6).astype(np.float32)
        # Từ khoá (BM25) trên cả đoạn văn và riêng phần tên + loại hình: bù cho bộ mã hoá vốn được tinh chỉnh
        # để phân loại khen/chê nên tìm thuần vector hay ra nơi sai loại (hỏi lẩu ra khách sạn)
        # Hai bộ: có dấu (câu hỏi gõ có dấu, không lẫn "phở"/"phố") và bỏ dấu (câu gõ không dấu)
        heads = [". ".join(str(t).split(". ")[:3]) for t in self.texts]
        self.lex = {m: (BM25([_terms(t, m) for t in self.texts]), BM25([_terms(h, m) for h in heads]))
                    for m in (True, False)}

    @staticmethod
    def _marks(query):
        return any(ord(c) > 127 for c in query) or query.strip().lower() == "cua"  # món "cua" vốn không có dấu

    def specific(self, query):
        """Câu nêu thứ cụ thể (có từ phân biệt được nơi, hoặc từ dữ liệu không có như "đà điểu"), không phải "quán ăn ngon"."""
        marks = self._marks(query)
        lex = self.lex[marks][0]
        return any(lex.idf[t] >= MIN_IDF if t in lex.idf else "_" not in t for t in lex.query_terms(query, marks))

    def _dish(self, query):
        """(cụm 2-3 chữ để tìm trong bình luận, cụm có chữ mà mô tả các nơi không hề có hay không)."""
        syl = re.findall(r"[^\W\d_]+", unicodedata.normalize("NFC", query.lower()))
        def filler(w):
            return (_bare(w) in STOP and w not in FOOD) or w in ("ngon", "rẻ", "món")
        while syl and filler(syl[0]):
            syl.pop(0)
        while syl and filler(syl[-1]):
            syl.pop()
        df = self.lex[True][0].df
        for i, w in enumerate(syl):
            if i and len(w) > 1 and w not in df and w != "đà" and not filler(w):
                return f"{syl[i - 1]} {w}", True  # "thịt đà điểu" -> "đà điểu"
        return (" ".join(syl), False) if 2 <= len(syl) <= 3 else (None, False)

    def _cover(self, terms):
        """Phần yêu cầu mà mỗi nơi đáp ứng (0–1), từ hiếm nặng hơn từ phổ biến: "cà phê có mèo" cần "mèo", không phải quán cà phê bất kỳ.
        Đáp ứng = mô tả có ghi, hoặc khách nhắc trong bình luận (3 bình luận là chắc)."""
        n, got, total = len(self.ids), np.zeros(len(self.ids), dtype=np.float32), 0.0
        for t in terms:
            said = _mentions(t.replace("_", " "))
            has = np.array([1.0 if t in tf else min(said.get(int(i), 0) / 3, 1) for i, tf in zip(self.ids, self.lex[True][0].tf)], dtype=np.float32)
            df = int((has > 0).sum())
            if df:  # cụm không ở đâu có ("hình sống" trong "chụp hình sống ảo") không phải yêu cầu
                w = float(np.log(1 + n / df))
                got, total = got + w * has, total + w
        return got / total if total else np.ones(n, dtype=np.float32)

    def search(self, query, allowed=None, k=20):
        # "món chay" / "ăn chay" bị ghép thành tên món, chỉ khớp nơi ghi nguyên cụm đó và sót hơn nửa số quán chay
        query = re.sub(r"\b(món|mon|ăn|an) chay\b", "đồ chay", unicodedata.normalize("NFC", query), flags=re.I)
        # Gõ không dấu: "com chay" trùng "cơm cháy", mà người hỏi thường muốn ăn chay
        query = re.sub(r"\bdo chay\b", "đồ chay", re.sub(r"\bcom chay\b", "cơm chay", query, flags=re.I), flags=re.I)
        # Ăn chay là điều kiện bắt buộc: "quán cơm chay" không được khớp "Quán Cơm Nga" chỉ vì có cụm "quán cơm"
        veg = re.search(r"(?<!không )(?<!không đồ )\bchay\b(?! (?:bộ|bo|xe))", query.lower()) is not None
        q = self.enc([query])[0]
        # Gộp các bảng xếp hạng (reciprocal rank fusion): không phải cân thang điểm giữa các cách
        score = _rrf(self.vecs @ q)
        marks = self._marks(query)
        lex_all, lex_head = self.lex[marks]
        terms = lex_all.query_terms(query, marks)
        for lex in (lex_all.score(terms), lex_head.score(terms)):
            score += np.where(lex > 0, _rrf(lex), 0)
        # Nơi chứa đúng cụm của câu hỏi ("bún bò") đứng trên nơi chỉ có từng chữ ("bún riêu", "bò lá lốt"):
        # thêm một bảng xếp hạng chỉ theo cụm, trọng số 2
        pairs = {t for t in terms if "_" in t and t in lex_all.df}
        if pairs:
            pair = lex_all.score(pairs) + lex_head.score(pairs)
            score += 2 * np.where(pair > 0, _rrf(pair), 0)
        # Món quán có bán nhưng mô tả không ghi: đếm trong bình luận ("đà điểu"; "phở bò" đứng trên quán chỉ có phở gà)
        phrase, unknown = self._dish(query) if marks else (None, False)
        found = _mentions(phrase) if phrase else {}
        said = np.array([found.get(int(i), 0) for i in self.ids], dtype=np.float32)
        score += 2 * np.where(said > 0, _rrf(said), 0)
        score *= self.prior
        # Nơi "khớp" = chứa ít nhất một từ có nghĩa của câu hỏi (không phải từ quán nào cũng có như "ngon", "quán").
        # Không nơi nào khớp thì web nói thật là chưa rõ, thay vì đưa 3 nơi chỉ "gần nghĩa" theo vector.
        informative = {t for t in terms if lex_all.idf.get(t, 0) >= MIN_IDF}
        matched = (lex_all.score(informative) > 0) | (lex_head.score(informative) > 0)
        matched = said > 0 if unknown and found else matched | (said > 0)
        if marks and terms:
            cover = self._cover(terms)
            score *= cover ** COVER_POW
            matched &= cover >= COVER_MIN
        if veg:  # mô tả ghi "chay" (có dấu, không lẫn "chạy", "cháy") hoặc từ 2 khách nhắc trong bình luận
            chay = _mentions(" chay")
            matched = np.array([int(i) in chay or "chay" in tf for i, tf in zip(self.ids, self.lex[True][0].tf)])
        best = float(score[matched].max()) if matched.any() else 1.0  # trên mọi nơi, không chỉ [allowed]
        order = np.argsort(-score)
        out = []
        for i in order:
            pid = int(self.ids[i])
            if allowed is not None and pid not in allowed:
                continue
            if veg and not matched[i]:
                continue
            out.append({"id": pid, "score": round(float(score[i]), 4), "fit": round(float(score[i]) / best, 3), "matched": bool(matched[i]),
                        "reason": f"{found[pid]} khách nhắc tới “{phrase}” trong bình luận" if unknown and pid in found
                        else self._reason(pid, q, terms, marks)})
            if len(out) == k:
                break
        return out

    def _reason(self, pid, q, terms, marks):
        idx = np.nonzero(self.pro_owner == pid)[0]
        if len(idx) == 0:
            return None
        # Điểm cộng nhắc đúng từ trong câu hỏi ("phở", "hẹn hò") được ưu tiên, sau đó mới tới gần nghĩa
        hits = np.array([len(terms & set(_terms(str(self.pro_texts[i]), marks))) for i in idx], dtype=np.float32)
        best = idx[int(np.argmax(self.pro_vecs[idx] @ q + 0.2 * hits))]
        return str(self.pro_texts[best])


CLEAR = ["dê", "cua", "cháo", "bi-a", "bida", "ăn vặt", "quán nhậu", "phở", "lãng mạn hẹn hò", "phở bò ngon gần đây", "pho bo", "lau yen tinh", "lẩu yên tĩnh dưới 200k", "chỗ hẹn hò lãng mạn", "cà phê làm việc có ổ cắm", "bún bò ngon rẻ",
         "quán nhậu view sông", "chỗ cho trẻ em vui chơi cuối tuần", "karaoke cho nhóm bạn", "khách sạn gần biển"]
VAGUE = ["bạn khỏe không", "tìm quán", "ăn gì bây giờ", "asdfgh", "xin chào", "hôm nay thời tiết thế nào", "abc xyz 123", "giúp tôi với", "bạn là ai",
         "cảm ơn nhé", "1 + 1 bằng mấy"]


def selfcheck():
    """Câu rõ phải có nơi khớp, câu mơ hồ thì không (để web trả lời "chưa rõ"). Chạy: python search.py selfcheck"""
    s = Searcher(Encoder())
    bad = [q for q in CLEAR if not any(r["matched"] for r in s.search(q, k=40))]
    bad += [q for q in VAGUE if any(r["matched"] for r in s.search(q, k=40))]
    bad += [q for q in ["đà điểu", "quán đà điểu"]  # không được khớp Đà Lạt / Đà Nẵng
            if any(r["matched"] and "đà điểu" not in (r["reason"] or "") for r in s.search(q))]
    bad += [q for q in ["món chay", "ăn chay"] if sum(r["matched"] for r in s.search(q, k=100)) < 45]
    veg = _mentions(" chay")  # hỏi đồ chay thì mọi nơi trả về đều phải có dấu hiệu bán món chay
    bad += [q for q in ["quán cơm chay", "com chay", "lẩu chay", "cà phê có đồ chay"]
            if not (rs := s.search(q, k=40)) or any(r["id"] not in veg and "chay" not in _terms(s.texts[list(s.ids).index(r["id"])], True) for r in rs)]
    bad += [q for q in ["com chay"] if "chay" not in str(s.texts[list(s.ids).index(s.search(q, k=1)[0]["id"])]).lower().split(". ")[0]]
    bad += [q for q in ["đà điểu", "ăn cua", "thịt dê"] if not s.specific(q)]
    bad += [q for q in ["quán ăn ngon", "ăn gì bây giờ"] if s.specific(q)]
    bad += [q for q in ["phở bò ngon"] if "phở" not in str(s.texts[list(s.ids).index(s.search(q, k=1)[0]["id"])]).lower()]
    bad += [q for q, w in [("phở bò", "phở"), ("thịt dê", "dê"), ("cá sấu", "sấu")]  # không lấy nơi chỉ có "bò", "thịt", "cá"
            if any(r["matched"] and r["id"] not in _mentions(q) and w not in str(s.texts[list(s.ids).index(r["id"])]).lower() for r in s.search(q, k=40))]
    print("OK" if not bad else f"Sai: {bad}")
    return not bad


if __name__ == "__main__":
    if sys.argv[1:2] == ["build"]:
        build(sys.argv[2] if len(sys.argv) > 2 else "cpu")
    elif sys.argv[1:] == ["selfcheck"]:
        sys.exit(0 if selfcheck() else 1)
    else:
        s = Searcher(Encoder())
        for r in s.search(" ".join(sys.argv[1:]), k=5):
            print(r["score"], r["id"], s.texts[list(s.ids).index(r["id"])][:90], "|", r["reason"])
