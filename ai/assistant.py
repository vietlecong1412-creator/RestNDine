"""Trợ lý chat tư vấn quán: Qwen đọc cả đoạn hội thoại, rút ra yêu cầu (JSON), rồi viết lời tư vấn cho các quán
mà web đã chọn. Việc chọn quán (bán kính theo phương tiện, chấm điểm, cá nhân hoá) nằm ở web
(Controllers/AssistantController.cs) vì dữ liệu người dùng ở CSDL của web.

  .venv\\Scripts\\python assistant.py selfcheck     # cần Ollama đang chạy
"""
import json
import re
import sys

import httpx

from common import LLM_MODEL, OLLAMA_URL, fold
from diacritics import restore

TRANSPORTS = ["walk", "bike", "motorbike", "car"]
TYPES = ["restaurant", "cafe", "hotel", "bar", "entertainment", "shopping"]

PLAY = re.compile(r"\b(choi|giai tri|karaoke|hat|bida|bi ?-?a|billiards?|bowling|phim|game|cong vien|bao tang|kich|tre em)\b")
DRINKING = re.compile(r"\b(di|quan) nhau\b")   # đã bỏ dấu: "nhau" đứng riêng có thể là "cùng nhau"
WHAT_TO_EAT, WHAT_TO_DRINK = re.compile(r"\ban (mon )?gi\b"), re.compile(r"\buong (mon )?gi\b")

# Phần không tả món / không gian: bỏ khi phải tìm bằng nguyên lời người dùng
NOT_WANT = re.compile(r"\b(?:(?:mình|tôi|em|tớ) )?(?:sẽ )?(?:đi|chạy)(?: bằng)? (?:bộ|xe máy|xe đạp|xe hơi|ô tô|taxi|grab)(?: thôi)?\b"
                      r"|\b(?:dưới|tối đa|không quá|tầm|khoảng) \d[\d.,]*\s?(?:k|nghìn|ngàn|tr|triệu|đồng|đ)?\b"
                      r"|\b(?:mình|tôi|em|muốn|thèm|tìm|cần|cho mình|giúp mình|có chỗ nào|quán nào|nhé|ạ|với ạ)\b", re.I)

INTENT_SCHEMA = {
    "type": "object",
    "properties": {
        "transport": {"type": ["string", "null"], "enum": TRANSPORTS + [None]},
        "query": {"type": "string"},
        "types": {"type": "array", "items": {"type": "string", "enum": TYPES}},
        "max_price": {"type": ["integer", "null"]},
        "open_now": {"type": "boolean"},
        "people": {"type": ["integer", "null"]},
        "mode": {"type": "string", "enum": ["mix", "new", "familiar"]},
        "remember": {"type": "array", "items": {"type": "string"}},
        "chitchat": {"type": "boolean"},
    },
    "required": ["transport", "query", "types", "max_price", "open_now", "people", "mode", "remember", "chitchat"],
}

UNDERSTAND_SYSTEM = """Bạn là bộ phân tích yêu cầu cho trợ lý tư vấn quán ăn, cà phê, chỗ chơi ở TP.HCM.
Đọc CẢ đoạn hội thoại (người dùng có thể bổ sung dần qua nhiều tin) và hồ sơ người dùng, trả về JSON:
- transport: phương tiện người dùng sẽ đi: walk (đi bộ), bike (xe đạp), motorbike (xe máy, xe máy điện, grab bike), car (ô tô, taxi, grab car). Chưa nói thì lấy trong hồ sơ; vẫn không có thì null.
- query: cụm từ tìm kiếm ngắn gọn tả MÓN / LOẠI QUÁN / KHÔNG GIAN muốn tìm, gộp mọi tin của người dùng, áp sở thích trong hồ sơ (vd. ăn chay -> thêm "chay"). Không ghi giá, khoảng cách, phương tiện. Người dùng chưa nói muốn gì thì "".
- types: loại nơi nếu người dùng nói rõ (restaurant = quán ăn/nhà hàng, cafe = cà phê/trà sữa, hotel, bar, entertainment = karaoke/bi-a/vui chơi, shopping), không thì [].
- max_price: giá tối đa mỗi người (đồng) nếu có nói, vd "dưới 100k" -> 100000; không thì null.
- people: số người đi nếu có nói.
- mode: mặc định "mix". Chỉ "new" khi người dùng nói rõ muốn thử quán mới / quán lạ / chỗ chưa đi; chỉ "familiar" khi nói rõ muốn quán quen / quán cũ.
- remember: điều người dùng tự kể về BẢN THÂN trong TIN CUỐI (thói quen, chế độ ăn, dị ứng, phương tiện hay dùng), viết ngắn, vd "mình ăn chay" -> ["Ăn chay"], "tôi không ăn được cay" -> ["Không ăn cay"], "mình hay đi xe máy" -> ["Thường đi xe máy"]. Yêu cầu chỉ cho lần này ("hôm nay muốn ăn phở", "đi bộ thôi") KHÔNG ghi. Điều đã có trong hồ sơ KHÔNG ghi lại. Không có thì [].
- open_now: chỉ true khi người dùng nói rõ "bây giờ", "ngay", "đang mở", "giờ này".
- chitchat: true nếu tin cuối chỉ là chào hỏi / cảm ơn / hỏi linh tinh, không liên quan tới việc tìm chỗ."""

REPLY_SYSTEM = """Bạn là trợ lý tư vấn quán thân thiện của RestNDine, nói tiếng Việt tự nhiên, xưng "mình", gọi "bạn".
Viết 2-4 câu ngắn giới thiệu các nơi trong danh sách: vì sao hợp với yêu cầu, dựa ĐÚNG vào thông tin được cho
(khoảng cách, điểm, điểm cộng khách khen, giá). Nơi người dùng chưa đến thì mời thử (KHÔNG nói là quán mới mở). Không bịa món, giá, địa chỉ. Không dùng markdown, không liệt kê gạch đầu dòng.
Không chào lại (đang giữa cuộc trò chuyện), không đoán chỗ ở của người dùng ("gần nhà", "gần công ty").
Số thập phân viết dấu phẩy (3,1 km). Có thể kết bằng một câu hỏi ngắn gợi ý bạn nói thêm (vd. muốn yên tĩnh hơn hay rẻ hơn)."""
# Chỉ thêm khi có quán quen: để sẵn trong lời dặn thì Qwen chép theo, gọi cả quán chưa đến là "chỗ quen của bạn"
REPLY_FAMILIAR = '\nNơi ghi "quán quen" là nơi bạn từng lưu / chấm / xem: nói kiểu "chỗ quen của bạn". Nơi khác thì không gọi là quen.'


def _chat(messages, fmt=None, temperature=0.2, num_predict=300, timeout=60):
    body = {"model": LLM_MODEL, "messages": messages, "stream": False, "think": False,
            "options": {"temperature": temperature, "num_ctx": 4096, "num_predict": num_predict}, "keep_alive": "30m"}
    if fmt:
        body["format"] = fmt
    r = httpx.post(f"{OLLAMA_URL}/api/chat", timeout=timeout, json=body)
    r.raise_for_status()
    return r.json()["message"]["content"]


def _transcript(messages):
    # 10 tin gần nhất là đủ ngữ cảnh; tin trợ lý cắt ngắn vì chỉ cần biết đã hỏi gì
    lines = []
    for m in messages[-10:]:
        who = "Người dùng" if m.get("role") == "user" else "Trợ lý"
        text = str(m.get("text", "")).strip()[:300 if who == "Người dùng" else 160]
        if text:
            if who == "Người dùng":
                text = restore(text)  # gõ không dấu thì thêm dấu: Qwen tự đoán hay sai món
            lines.append(f"{who}: {text}")
    return "\n".join(lines)


def _own_words(messages):
    """Lời người dùng, bỏ phương tiện / giá / từ đệm."""
    texts = [NOT_WANT.sub(" ", restore(str(m.get("text", "")))) for m in messages if m.get("role") == "user"]
    return " ".join(re.sub(r"[^\w\s-]", " ", " ".join(texts)).split())[:200]


def checked_query(query, messages, prefs):
    """Qwen đôi khi đổi món ("phá lấu" -> "quán phở") hoặc bỏ sót ("chỗ tổ chức sinh nhật" -> ""): từ nào trong câu tìm
    người dùng không hề nói thì không tin, tìm bằng chính lời người dùng."""
    known = set(re.findall(r"[a-z]+", fold(" ".join([str(m.get("text", "")) for m in messages if m.get("role") == "user"] + prefs))))
    words = set(re.findall(r"[a-z]+", fold(query)))
    return query if words and words <= known | {"quan", "mon", "do", "nha", "hang", "an"} else _own_words(messages) or query


def understand(messages, profile=None):
    prefs = (profile or {}).get("prefs") or []
    user = (f"Hồ sơ người dùng: {'; '.join(prefs) if prefs else '(trống)'}\n\n"
            f"Hội thoại:\n{_transcript(messages)}")
    out = json.loads(_chat([{"role": "system", "content": UNDERSTAND_SYSTEM}, {"role": "user", "content": user}],
                           fmt=INTENT_SCHEMA, temperature=0.1))
    # Qwen đôi khi trả ngoài danh sách: giữ đúng kiểu để web khỏi phải đoán
    if out.get("transport") not in TRANSPORTS:
        out["transport"] = None
    out["types"] = [t for t in out.get("types") or [] if t in TYPES]
    # Qwen gắn "vui chơi" cho cả "hẹn hò lãng mạn" -> chỉ ra karaoke: chỉ nhận khi người dùng thật sự nói tới vui chơi
    said = fold(" ".join(str(m.get("text", "")) for m in messages if m.get("role") == "user"))
    if not PLAY.search(said):
        out["types"] = [t for t in out["types"] if t != "entertainment"]
    out["remember"] = [str(r).strip()[:80] for r in out.get("remember") or [] if str(r).strip()][:3]
    if out.get("mode") not in ("mix", "new", "familiar"):
        out["mode"] = "mix"
    out["query"] = str(out.get("query") or "").strip()[:200]
    if out["query"] or not (out["types"] or out.get("chitchat") or DRINKING.search(said) or WHAT_TO_EAT.search(said) or WHAT_TO_DRINK.search(said)):
        out["query"] = checked_query(out["query"], messages, prefs)
    # Câu ngắn như "Trưa nay ăn gì?", "Đi nhậu với bạn" đôi khi bị Qwen trả rỗng làm trợ lý hỏi lại điều vừa được nói
    if not out["query"] and not out["types"]:
        if DRINKING.search(said):
            out["query"] = "quán nhậu"
        elif WHAT_TO_EAT.search(said):
            out["types"] = ["restaurant"]
        elif WHAT_TO_DRINK.search(said):
            out["types"] = ["cafe"]
        out["chitchat"] = bool(out.get("chitchat")) and not out["query"] and not out["types"]
    return out


def _km(v):
    return f"{v:g}".replace(".", ",")


def reply_errors(text, picks, radius=None):
    """Lỗi hay gặp của Qwen 4B: bịa số km, gọi quán chưa đến là "quán quen". Rỗng = đạt."""
    allowed = {_km(p["km"]) for p in picks if p.get("km") is not None} | ({_km(radius)} if radius else set())
    errs = [f"sai khoảng cách {k} km" for k in re.findall(r"(\d+(?:[.,]\d+)?)\s*km", text)
            if k.replace(".", ",") not in allowed]
    if not any(p.get("tag") == "quen" for p in picks) and re.search(r"\bquen\b", text.lower()):
        errs.append("nói quán quen khi không có")
    return errs


def reply(messages, picks, note="", radius=None):
    """picks: [{name, km, rating, reviews, price, pros, tag: quen|mới}] đã chọn sẵn; note: điều cần nói thêm.
    Trả "" nếu 2 lần viết đều sai (web dùng câu ghép sẵn)."""
    lines = []
    for p in picks:
        bits = ["quán quen của bạn" if p.get("tag") == "quen" else "bạn chưa đến",
                f"cách {_km(p['km'])} km" if p.get("km") is not None else None,
                f"{p['rating']}★ ({p['reviews']} lượt)" if p.get("rating") else None,
                f"giá {p['price']}" if p.get("price") else None,
                f"khách khen: {'; '.join(p['pros'][:3])}" if p.get("pros") else None]
        lines.append(f"- {p['name']} | " + " | ".join(b for b in bits if b))
    user = (f"Hội thoại:\n{_transcript(messages)}\n\nCác nơi đã chọn (chỉ dùng đúng số liệu này):\n" + "\n".join(lines)
            + (f"\n\nLưu ý: {note}" if note else ""))
    system = REPLY_SYSTEM + (REPLY_FAMILIAR if any(p.get("tag") == "quen" for p in picks) else "")
    for temperature in (0.4, 0.1):
        text = " ".join(_chat([{"role": "system", "content": system}, {"role": "user", "content": user}],
                              temperature=temperature, num_predict=260).replace("**", "").split())
        if not reply_errors(text, picks, radius):
            return text
    return ""


def selfcheck():
    picks = [{"name": "A", "km": 3.1, "tag": "mới"}, {"name": "B", "km": 11.2, "tag": "mới"}]
    assert not reply_errors("A cách 3,1 km, B xa hơn 11,2 km, đều trong 15 km.", picks, 15)
    assert reply_errors("A chỉ cách 3,1 km, B cách 3,4 km", picks, 15)
    assert reply_errors("Chỗ quen của bạn là A", picks, 15)
    assert not reply_errors("Chỗ quen của bạn là A", [dict(picks[0], tag="quen")], 15)
    def u(*texts, prefs=None):
        msgs = [{"role": "user" if i % 2 == 0 else "assistant", "text": t} for i, t in enumerate(texts)]
        return understand(msgs, {"prefs": prefs or []})

    a = u("mình muốn ăn phở, đi bộ thôi")
    b = u("tìm quán cà phê yên tĩnh", "Bạn đi bằng gì?", "xe máy")
    c = u("mình ăn chay, tối nay ăn gì dưới 100k")
    d = u("xin chào")
    e = u("ăn lẩu", prefs=["Thường đi xe máy"])
    f = u("muốn thử quán mới, đi ô tô, ăn nướng")
    g = u("Đi nhậu với bạn, xe máy")
    h = u("Trưa nay ăn gì?", "Bạn đi bằng gì?", "đi bộ")
    checks = [a["transport"] == "walk", "phở" in a["query"],
              b["transport"] == "motorbike", "cafe" in b["types"] or "cà phê" in b["query"],
              c["max_price"] == 100000, any("chay" in r.lower() for r in c["remember"]),
              d["chitchat"], e["transport"] == "motorbike", f["mode"] == "new" and f["transport"] == "car",
              "nhậu" in g["query"] or "bar" in g["types"], h["transport"] == "walk" and "restaurant" in h["types"] and not h["chitchat"]]
    for x in (a, b, c, d, e, f, g, h):
        print(x)
    print("OK" if all(checks) else f"Sai: {[i for i, ok in enumerate(checks) if not ok]}")
    return all(checks)


if __name__ == "__main__":
    if sys.argv[1:] == ["selfcheck"]:
        sys.exit(0 if selfcheck() else 1)
