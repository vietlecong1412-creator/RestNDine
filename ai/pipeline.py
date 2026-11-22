"""Đọc / ghi SQL Server cho phân tích bình luận (dùng chung cho batch_analyze.py và service.py)."""
import datetime as dt
import json

from common import LLM_MODEL, connect
from facts import duplicate_hashes, load_rows, place_facts

KIND = {True: "khách sạn / nơi lưu trú", False: "quán ăn / quán cafe"}


def utcnow():
    return dt.datetime.now(dt.timezone.utc).replace(tzinfo=None, microsecond=0)


def comments_to_classify(cur, place_ids=None, redo=False):
    sql = "SELECT Id, Content FROM PlaceComments WHERE LEN(Content) >= 2"
    if not redo:
        sql += " AND AnalyzedAt IS NULL"
    if place_ids:
        sql += f" AND PlaceId IN ({','.join(str(int(p)) for p in place_ids)})"
    cur.execute(sql + " ORDER BY PlaceId, Id")
    return cur.fetchall()


def classify(analyzer, cn, place_ids=None, redo=False, chunk=2000, log=print):
    cur = cn.cursor()
    rows = comments_to_classify(cur, place_ids, redo)
    log(f"phân loại {len(rows)} bình luận")
    done = 0
    for k in range(0, len(rows), chunk):
        part = rows[k:k + chunk]
        res = analyzer.analyze_reviews([" ".join(c.split()) for _, c in part])
        now = utcnow()
        params = [(s, sc, json.dumps(a, ensure_ascii=False) if a else None, now, cid)
                  for (cid, _), (s, sc, a) in zip(part, res)]
        cur.executemany("UPDATE PlaceComments SET Sentiment = ?, SentimentScore = ?, AspectsJson = ?, AnalyzedAt = ? "
                        "WHERE Id = ?", params)
        cn.commit()
        done += len(part)
        log(f"  {done}/{len(rows)}")
    return len(rows)


def places_to_summarize(cur, place_ids=None, force=False):
    sql = ("SELECT p.Id FROM Places p WHERE p.IsApproved = 1 AND EXISTS (SELECT 1 FROM PlaceComments c "
           "WHERE c.PlaceId = p.Id AND c.AnalyzedAt IS NOT NULL)")
    if place_ids:
        sql += f" AND p.Id IN ({','.join(str(int(p)) for p in place_ids)})"
    elif not force:
        # chưa có tóm tắt, hoặc có bình luận được phân tích sau lần tóm tắt trước
        sql += (" AND (p.AiAnalyzedAt IS NULL OR EXISTS (SELECT 1 FROM PlaceComments c WHERE c.PlaceId = p.Id "
                "AND c.AnalyzedAt > p.AiAnalyzedAt))")
    cur.execute(sql + " ORDER BY p.Id")
    return [r[0] for r in cur.fetchall()]


_dup_cache = {}

MIN_REVIEWS = 5


def enough_info(facts):
    """Đủ thông tin để tóm tắt: ít nhất 5 bài đã phân tích và ít nhất một khía cạnh có câu trích làm bằng chứng."""
    return facts["reviewCount"] >= MIN_REVIEWS and bool(facts["aspects"]) and bool(facts["quotes"])


def summarize_place(cn, pid, summarize_fn, analyzer=None):
    """Tính số liệu (độ tin cậy, câu gốc theo cụm), gọi Qwen, kiểm tra từng ý, ghi Places.AiAnalysisJson.
    analyzer (mô hình phân loại) dùng để gom câu cùng ý và chấm chiều khen/chê của câu Qwen viết.
    Trả về (tên, cách sinh)."""
    cur = cn.cursor()
    if "dup" not in _dup_cache:
        _dup_cache["dup"] = duplicate_hashes(cur)
    cur.execute("SELECT Name, CASE WHEN EXISTS (SELECT 1 FROM PlaceCategoryAssignments a JOIN PlaceCategories c "
                "ON c.Id = a.CategoriesId WHERE a.PlacesId = p.Id AND c.Slug = 'hotel') THEN 1 ELSE 0 END "
                "FROM Places p WHERE Id = ?", pid)
    name, is_hotel = cur.fetchone()
    facts = place_facts(load_rows(cur, pid), is_hotel=bool(is_hotel), dup_hashes=_dup_cache["dup"],
                        embed=analyzer.embed if analyzer else None)
    if not enough_info(facts):
        # quá ít bài hoặc không khía cạnh nào được nhắc đủ: không tóm tắt, thẻ AI hiện "chưa đủ thông tin".
        # Vẫn ghi AiAnalyzedAt để không bị chọn lại cho tới khi có bình luận mới.
        cur.execute("UPDATE Places SET AiAnalysisJson = NULL, AiAnalyzedAt = ? WHERE Id = ?", utcnow(), pid)
        cn.commit()
        return name, "insufficient"
    out, how = summarize_fn(name, KIND[bool(is_hotel)], facts, analyzer.probs if analyzer else None)
    doc = {
        "version": 2,
        "reviewCount": facts["reviewCount"],
        "period": facts["period"],
        "trends": facts["trends"],
        "sentiment": facts["sentiment"],
        "sentimentPct": facts["sentimentPct"],
        "aspects": facts["aspects"],
        "quotes": facts["quotes"],
        "praise": facts["praise"],
        "complaints": facts["complaints"],
        "suspicious": facts["suspicious"],
        "suspiciousReasons": facts["suspiciousReasons"],
        "summary": out["summary"].strip(),
        "pros": out["pros"],
        "cons": out["cons"],
        "generatedBy": LLM_MODEL if how.startswith("llm") else "extractive",
        "classifier": "Vietnamese_Embedding_v2 (fine-tuned)",
        "analyzedAt": utcnow().isoformat() + "Z",
    }
    cur.execute("UPDATE Places SET AiAnalysisJson = ?, AiAnalyzedAt = ? WHERE Id = ?",
                json.dumps(doc, ensure_ascii=False), utcnow(), pid)
    cn.commit()
    return name, how


def open_db():
    return connect()
