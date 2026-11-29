"""Viết tóm tắt cho một địa điểm bằng Qwen3.5-4B (Ollama, chạy trên máy) từ số liệu + câu tiêu biểu.

Kiểm tra đầu ra trước khi dùng:
  - mọi con số trong tóm tắt phải có trong số liệu (không bịa số);
  - mỗi điểm cộng / điểm trừ phải dẫn ít nhất một câu gốc (Q1, Q2…) đúng chiều cảm xúc;
  - từng vế câu nói về một khía cạnh (vệ sinh, giá, phục vụ…) phải đúng chiều với dữ liệu: chỉ được nói khách chê
    khía cạnh có đủ bài chê, khen khía cạnh có đủ bài khen (chiều khen/chê của vế câu do chính mô hình phân loại chấm).
Sai thì sinh lại một lần kèm lỗi; vẫn sai thì dùng bản chỉ ghép câu trích (không qua LLM).
"""
import json
import re
import sys
import unicodedata

import httpx

from analyze import numbers_in
from common import ASPECTS, LLM_MODEL, OLLAMA_URL, aspects_of, fold, looks_opposite, split_clauses, split_sentences

SCHEMA = {
    "type": "object",
    "properties": {
        "summary": {"type": "string"},
        "pros": {"type": "array", "items": {"type": "object", "properties": {
            "text": {"type": "string"}, "quotes": {"type": "array", "items": {"type": "string"}}},
            "required": ["text", "quotes"]}},
        "cons": {"type": "array", "items": {"type": "object", "properties": {
            "text": {"type": "string"}, "quotes": {"type": "array", "items": {"type": "string"}}},
            "required": ["text", "quotes"]}},
    },
    "required": ["summary", "pros", "cons"],
}

# Toàn bộ hướng dẫn nằm ở system prompt, dữ liệu từng nơi ở sau: các lượt gọi dùng chung phần đầu dài
# nên Ollama tái dùng bộ đệm prompt thay vì chép trạng thái ra RAM (bước từng làm GPU laptop treo với qwen3.5).
SYSTEM = """Bạn là trợ lý tóm tắt đánh giá địa điểm (ăn uống, lưu trú, vui chơi giải trí, mua sắm) cho ứng dụng RestNDine.
Chỉ dùng thông tin trong dữ liệu được cung cấp, không thêm chi tiết bên ngoài. Viết tiếng Việt tự nhiên, khách quan.

Dữ liệu gồm: tên địa điểm, số bài đánh giá đã phân tích, tỷ lệ cảm xúc, các khía cạnh được nhắc tới
(số lượt nhắc, % khen, % chê), danh sách điểm được khen nổi bật và điểm bị chê đáng kể, và các câu trích từ bài
đánh giá, mỗi câu có mã (Q1, Q2…), khía cạnh, chiều khen/chê và số khách nói ý tương tự.
Các bài có dấu hiệu bất thường và các bài cũ đã được giảm trọng số trong số liệu; không cần nhắc tới chúng.
Dữ liệu còn có khoảng thời gian của các bài và "Thay đổi trong 12 tháng gần đây" (nếu có).

Yêu cầu:
1. summary: 3–4 câu tóm tắt cảm nhận chung của khách, nêu điểm nổi bật nhất và điều hay bị phàn nàn nhất.
   Chỉ khen những khía cạnh trong "Điểm được khen nổi bật" và chỉ nói khách phàn nàn về khía cạnh trong
   "Điểm bị chê đáng kể". Nếu danh sách chê trống thì không nói khách phàn nàn về khía cạnh cụ thể nào.
   Ưu tiên ý có nhiều khách nói tương tự. Nếu dùng con số thì chỉ dùng đúng các con số có trong dữ liệu.
2. pros: 2–4 điểm cộng ngắn gọn (mỗi ý dưới 15 từ), mỗi ý ghi mã câu trích 'khen' làm bằng chứng.
   Nếu "Điểm được khen nổi bật" trống thì chỉ 0–2 ý và viết rõ là ý kiến của một vài khách.
3. cons: 0–3 điểm trừ, mỗi ý ghi mã câu trích 'chê' làm bằng chứng. Không có câu chê thì để mảng rỗng.
4. Không viết rằng không có ý kiến tiêu cực khi tỷ lệ tiêu cực lớn hơn 0%.
5. Không chép nguyên văn câu trích vào pros/cons; viết lại ngắn gọn.
6. Thay đổi theo thời gian: chỉ được nói một khía cạnh "gần đây tốt hơn / kém hơn / cải thiện / không còn như trước"
   khi khía cạnh đó có trong "Thay đổi trong 12 tháng gần đây", và phải đúng chiều. Nếu có thay đổi thì nên nêu
   một câu về thay đổi quan trọng nhất. Nếu không có mục đó thì không viết gì về thay đổi theo thời gian.
Trả về JSON đúng schema."""


def build_prompt(name, kind, facts):
    lines = [f"Địa điểm: {name} ({kind})",
             f"Số bài đánh giá đã phân tích: {facts['reviewCount']}",
             "Tỷ lệ cảm xúc (theo số sao khách chấm): tích cực {pos}%, trung lập {neu}%, tiêu cực {neg}%".format(**facts["sentimentPct"]),
             ]
    per = facts.get("period")
    if per:
        lines.append(f"Thời gian các bài: {per['fromYear']}–{per['toYear']}, "
                     f"{per['recent2yPct']}% số bài trong 2 năm gần đây")
    lines += ["", "Khía cạnh được nhắc tới (số lượt nhắc, % khen, % chê):"]
    for a in facts["aspects"]:
        lines.append(f"- {a['label']}: {a['mentions']} lượt, khen {a['posPct']}%, chê {a['negPct']}%")
    label = {a["key"]: a["label"] for a in facts["aspects"]}
    lines += ["", "Điểm được khen nổi bật: " + (", ".join(label[k] for k in facts["praise"]) or "không có"),
              "Điểm bị chê đáng kể: " + (", ".join(label[k] for k in facts["complaints"]) or "không có")]
    if facts.get("trends"):
        lines += ["", "Thay đổi trong 12 tháng gần đây (so với trước đó):"]
        for t in facts["trends"]:
            lines.append(f"- {t['label']}: {'tốt hơn' if t['direction'] == 'up' else 'kém hơn'} "
                         f"(gần đây khen {t['recentPosPct']}%, chê {t['recentNegPct']}% trên {t['recentN']} bài; "
                         f"trước đó khen {t['olderPosPct']}%, chê {t['olderNegPct']}% trên {t['olderN']} bài)")
    lines += ["", "Câu trích từ bài đánh giá (mã · khía cạnh · khen/chê · số khách nói tương tự · nội dung):"]
    by_id = {q["id"]: q for q in facts["quotes"]}
    for q in facts["quotes"]:
        lines.append(f"{q['id']} · {ASPECTS.get(q['aspect'], q['aspect'])} · {'khen' if q['polarity'] == 'pos' else 'chê'}"
                     f" · {q.get('support', 1)} khách · \"{q['text']}\"")
    return "\n".join(lines), by_id


def call_llm(messages, timeout=180):
    r = httpx.post(f"{OLLAMA_URL}/api/chat", timeout=timeout, json={
        "model": LLM_MODEL, "messages": messages, "stream": False, "format": SCHEMA, "think": False,
        "options": {"temperature": 0.1, "num_ctx": 4096, "num_predict": 900}, "keep_alive": "30m"})
    r.raise_for_status()
    return json.loads(r.json()["message"]["content"])


# Từ nói rõ là chê, dù câu văn trung tính ("một ít khách vẫn phàn nàn về vấn đề này")
COMPLAINT_WORDS = [" phan nan", " che ", " chua hai long", " khong hai long", " that vong", " bat man", " kem ",
                   " te ", " khieu nai", " hoi dat", " kha dat", " qua dat", " dat do", " gia cao", " chat chem",
                   " khong dang tien", " cham tre", " cho lau", " on ao", " ban thiu"]


# Câu phủ định ("không có khía cạnh nào bị phàn nàn") không phải lời chê
NEGATED = [" khong co ", " khong bi ", " khong ai ", " chua co ", " khong he "]
# Từ khẳng định đa số: chỉ dùng khi đúng là đa số khách nói vậy
MAJORITY_WORDS = [" da so", " phan lon", " moi nguoi", " tat ca", " hau het", " dong thuan", " ai cung"]

# Từ nói "nhiều": cần ít nhất 10% tổng số khách
MANY_WORDS = [" nhieu nguoi", " nhieu khach", " nhieu y kien", " nghiem trong", " rat nhieu"]

# Câu ghi rõ là ý của số ít khách thì được nêu cả ý không phổ biến (miễn có câu gốc)
MINORITY_WORDS = [" mot so it", " mot vai", " so it", " it khach", " vai khach", " mot so khach", " thieu so"]


# Câu nói về thay đổi theo thời gian: phải khớp "trends" (12 tháng gần đây so với trước đó)
TREND_WORDS = [" gan day", " cai thien", " hon truoc", " so voi truoc", " truoc day", " ngay cang", " di xuong",
               " khong con nhu truoc", " sa sut", " tien bo"]
TREND_UP = [" cai thien", " tot hon", " tien bo", " khen nhieu hon", " hai long hon"]
TREND_DOWN = [" kem hai long", " kem hon", " te hon", " di xuong", " sa sut", " khong con nhu truoc", " che nhieu hon", " phan nan nhieu hon"]


def trend_errors(out, facts, name, polarity_fn=None):
    """Mỗi vế câu nói "gần đây tốt hơn / kém hơn…" phải có xu hướng tương ứng (đúng khía cạnh, đúng chiều)."""
    tmap = {t["key"]: t["direction"] for t in facts.get("trends") or []}
    label = {t["key"]: t["label"].lower() for t in facts.get("trends") or []}
    fname = fold(name).strip()
    all_words = TREND_WORDS + TREND_UP + TREND_DOWN

    def clean(text):
        f = fold(text)
        if fname:
            f = f.replace(fname, " ")  # tên quán có chữ "Gần Đây" ("Coffee Gần Đây") không phải nói về thời gian
        # góp ý "cần (được) cải thiện", "nên cải thiện" không phải nói đã thay đổi
        return re.sub(r" (?:can|nen|chua|van chua|can duoc|chua duoc|nen duoc)(?: \S+)? cai thien", " ", f)

    def claimed_aspects(f, following=""):
        """Khía cạnh được nói là thay đổi: đứng trước từ chỉ thay đổi trong vế câu ("dịch vụ gần đây kém hơn,
        cùng với vấn đề phòng" -> chỉ dịch vụ); vế chỉ có "Gần đây," thì lấy vế ngay sau."""
        cut = min(f.index(w) + len(w) for w in all_words if w in f)
        return aspects_of(f[:cut]) or aspects_of(f) or aspects_of(following)

    units = []  # (văn bản gốc, văn bản đã chuẩn hoá, khía cạnh)
    for sent in split_sentences(out.get("summary", ""), min_len=4):
        cls = split_clauses(sent)
        for i, cl in enumerate(cls):
            f = clean(cl)
            if any(w in f for w in all_words):
                units.append((cl, f, claimed_aspects(f, cls[i + 1] if i + 1 < len(cls) else "")))
    for p in out.get("pros", []) + out.get("cons", []):
        f = clean(p.get("text", ""))
        if any(w in f for w in all_words):
            units.append((p.get("text", ""), f, claimed_aspects(f)))
    errs = []
    for text, f, asp in units:
        keys = [a for a in asp if a in tmap] or (["overall"] if "overall" in tmap and not asp else [])
        missing = [a for a in asp if a not in tmap]
        if keys and missing:  # "dịch vụ, đồ ăn và giá đều kém hơn" khi chỉ giá cả có thay đổi
            errs.append(f"'{text[:60]}' nói {'/'.join(ASPECTS.get(a, a).lower() for a in missing)} thay đổi gần đây "
                        f"nhưng số liệu chỉ cho thấy thay đổi ở {'/'.join(label[k] for k in keys)}")
            continue
        if not keys:
            what = "/".join(ASPECTS.get(a, a).lower() for a in asp) or "cảm nhận chung"
            errs.append(f"'{text[:60]}' nói {what} thay đổi gần đây nhưng số liệu không cho thấy thay đổi; bỏ ý này")
            continue
        # xét chiều đi xuống trước: "kém hài lòng hơn" có chứa "hài lòng hơn"
        claimed = "down" if any(w in f for w in TREND_DOWN) else "up" if any(w in f for w in TREND_UP) else None
        if claimed is None and polarity_fn is not None:
            pr = polarity_fn([text])[0]
            claimed = "down" if int(pr.argmax()) == 0 else "up" if int(pr.argmax()) == 2 else None
        if claimed and all(tmap[k] != claimed for k in keys):
            k = keys[0]
            errs.append(f"'{text[:60]}' nói {label[k]} gần đây {'tốt hơn' if claimed == 'up' else 'kém hơn'}, "
                        f"nhưng số liệu cho thấy {'tốt hơn' if tmap[k] == 'up' else 'kém hơn'}")
    return errs


# Âm tiết "hiếm": xuất hiện trong dưới 2,5% số bình luận (ai/data/syllable_df.json, do build_vocab.py tạo)
RARE_PCT = 2.5
# Lỗi "nhẹ": từ hiếm không có trong câu trích. Nhiều khi chỉ là diễn đạt lại ("xinh xắn", "vượt trội") nên chỉ bắt viết
# lại một lần; lần hai nếu chỉ còn lỗi nhẹ thì vẫn nhận bản của Qwen thay vì rơi về bản ghép câu
SOFT = "[nhẹ] "
_df_cache = {}
# Từ ngữ của người viết tóm tắt (ít gặp trong bài của khách nhưng không phải chi tiết về địa điểm)
META_WORDS = """khen ngợi phàn nàn chê tỷ lệ cảm xúc tích cực tiêu cực trung lập khía cạnh nổi bật đáng kể ý kiến rằng nhờ
tạo mức vấn đề ghi nhận mô tả trải nghiệm hài lòng đánh giá cao thấp kém thiếu đồng thuận trái chiều tổng thể phân tích
bài cụ thể mặc dù tuy nhiên đặc biệt hương vị tình trạng giữ gìn phản ánh đề cập tập trung chiếm khiến gây bất tiện
phần lớn đa số một số vài nhiều ít khoảng nửa hơn kể cả chung nhìn nhận định xu hướng dấu hiệu suy giảm sút cải thiện
tháng năm gần đây trước đó qua thay đổi rõ rệt mạnh nhẹ ổn định đồng đều nghiêm trọng hạn chế yếu điểm mạnh ưu tiên
lưu ý cân nhắc xứng đáng tương xứng so với kỳ vọng mong đợi ấn tượng tuyệt vời thoải mái dễ chịu thân thiện chuyên
nghiệp chu đáo tận tâm nhiệt tình niềm nở hời hợt thái độ chất lượng dịch vụ phục vụ tiện nghi tiện lợi thuận tiện
khách hàng người dùng thực khách lưu trú địa điểm cơ sở cửa hàng tiệm quán nhà hàng khách sạn đa dạng phong phú
ngon miệng hợp khẩu vị sạch sẽ thoáng đãng mát mẻ yên tĩnh rộng rãi đẹp mắt sang trọng ấm cúng chỉ trích nặng nề
phân hóa dao động trung bình đạt cung cấp sự việc trường hợp nhận được cho là coi được xem
rạp phim chiếu trung tâm thương mại mua sắm khu vui chơi giải trí quầy bar pub karaoke phòng hát""".split()


def _rare_vocab():
    if "rare" not in _df_cache:
        from build_vocab import OUT as DF_PATH
        try:
            d = json.loads(DF_PATH.read_text(encoding="utf-8"))
            cut = d["reviews"] * RARE_PCT / 100
            _df_cache["rare"] = (lambda w, df=d["df"]: df.get(w, 0) < cut)
        except FileNotFoundError:  # chưa chạy build_vocab.py: bỏ qua kiểm tra này
            _df_cache["rare"] = None
    return _df_cache["rare"]


def _vocab(texts):
    """Âm tiết có dấu (từ câu viết có dấu) và âm tiết bỏ dấu (từ câu viết không dấu: "phong sach se")."""
    from build_vocab import syllables
    accented, folded = set(), set()
    for t in texts:
        syl = syllables(t)
        if any(fold(w).strip() != w for w in syl):
            accented |= set(syl)
        else:
            folded |= {fold(w).strip() for w in syl}
    return accented, folded


def grounding_errors(out, facts, by_id, name):
    """Chi tiết phải có trong câu gốc:
    (a) điểm cộng/trừ nhắc khía cạnh nào thì câu gốc được dẫn phải nói về khía cạnh đó ("chưa xứng với giá" khi câu gốc
        chỉ nói "không xứng với vị trí");
    (b) từ hiếm (ít khách dùng) trong điểm cộng/trừ phải có trong câu gốc được dẫn, trong tóm tắt phải có trong một câu
        trích nào đó ("khăn tắm" khi câu gốc nói "chai xà phòng", "thiếu sách báo" từ chữ "không sách sẽ")."""
    from build_vocab import syllables
    rare = _rare_vocab()
    labels = " ".join(ASPECTS.values()) + " " + " ".join(t["label"] for t in facts.get("trends") or [])
    errs = []

    def novel(text, sources):
        if rare is None:
            return []
        acc, fol = _vocab(sources + [name, labels, SYSTEM, " ".join(META_WORDS)])
        return sorted({w for w in syllables(text) if rare(w) and w not in acc and fold(w).strip() not in fol})

    for key in ("pros", "cons"):
        for p in out.get(key, []):
            text = p.get("text", "")
            cited = [by_id[q] for q in p.get("quotes", []) if q in by_id]
            if not cited:
                continue
            have = {q["aspect"] for q in cited} | {a for q in cited for a in aspects_of(q["text"])}
            # chỉ xét giá cả: khía cạnh hay bị gán nhầm nhất ("chưa xứng với giá" khi câu gốc chỉ nói vị trí);
            # các khía cạnh khác trùng từ khoá quá nhiều ("mát mẻ" -> không gian) nên dễ báo nhầm
            extra = [a for a in aspects_of(text) if a == "price" and a not in have]
            if extra:
                errs.append(f"ý '{text[:50]}' nhắc {'/'.join(ASPECTS.get(a, a).lower() for a in extra)} "
                            "nhưng câu trích được dẫn không nói về điều đó")
                continue
            words = novel(text, [q["text"] for q in cited])
            if words:
                errs.append(f"{SOFT}ý '{text[:50]}' có chi tiết không có trong câu trích: {', '.join(words)}")
    words = novel(out.get("summary", ""), [q["text"] for q in facts["quotes"]])
    if words:
        errs.append(f"{SOFT}tóm tắt có chi tiết không có trong các câu trích: {', '.join(words)}; chỉ dùng thông tin trong dữ liệu")
    return errs


def without_name(text, name):
    """Bỏ tên quán khỏi câu trước khi tìm khía cạnh: "Quán Bia Nam Đô" không phải đang nói về đồ uống."""
    if not name:
        return text
    text = unicodedata.normalize("NFC", text)
    words = unicodedata.normalize("NFC", name).split()
    lo = min(len(words), max(3, len(words) - 2))  # bớt tối đa 2 từ cuối, còn ít nhất 3 từ ("Cà Phê" thì không bỏ)
    for k in range(len(words), lo - 1, -1):  # cả tên, rồi bớt dần từ cuối ("Quán Bia Nam Đô 4" -> "Quán Bia Nam Đô")
        text = re.sub(re.escape(" ".join(words[:k])), " ", text, flags=re.IGNORECASE)
    return text


def claim_errors(out, facts, polarity_fn, name=""):
    """Từng vế câu nói về một khía cạnh phải đúng chiều với dữ liệu (chấm chiều bằng mô hình phân loại)."""
    known = {a["key"]: a for a in facts["aspects"]}
    neg_ok = set(facts["complaints"]) | {k for k, a in known.items() if a["quotes"]["neg"]}
    pos_ok = set(facts["praise"]) | {k for k, a in known.items() if a["quotes"]["pos"] and a["posPct"] >= 40}
    pos_any = {k for k, a in known.items() if a["quotes"]["pos"]}  # có câu khen thật, dù là số ít
    units = []  # (vế câu, khía cạnh, nơi xuất hiện)
    prev = []  # câu sau có thể nói "vấn đề này" về khía cạnh của câu trước
    for sent in split_sentences(out.get("summary", ""), min_len=4):
        for cl in split_clauses(sent):
            asp = aspects_of(without_name(cl, name)) or prev  # "…nhưng một ít khách phàn nàn về vấn đề này" -> khía cạnh của vế trước
            units.append((cl, asp, "summary"))
            prev = asp
    for key in ("pros", "cons"):
        for p in out.get(key, []):
            units.append((p.get("text", ""), aspects_of(without_name(p.get("text", ""), name)), key))
    units = [u for u in units if u[1]]
    if not units:
        return []
    probs = polarity_fn([u[0] for u in units])
    errs = []
    for (text, asp, where), p in zip(units, probs):
        f = re.sub(r" danh gia cao\b", " khen", fold(text))  # "đánh giá cao" không phải "giá cao"
        if where == "summary" and any(w in f for w in NEGATED) and any(w in f for w in COMPLAINT_WORDS):
            continue  # "không có … bị phàn nàn"
        neg = int(p.argmax()) == 0 or any(w in f for w in COMPLAINT_WORDS)
        pos = not neg and int(p.argmax()) == 2
        if where == "pros" and neg:
            errs.append(f"điểm cộng '{text[:60]}' lại mang nghĩa chê")
            continue
        if where == "cons" and int(p.argmax()) == 2 and not any(w in f for w in COMPLAINT_WORDS):
            errs.append(f"điểm trừ '{text[:60]}' lại mang nghĩa khen")
            continue
        if any(w in f for w in MAJORITY_WORDS):
            # tỷ lệ trên toàn bộ khách: 3/3 bài nhắc giá đều khen vẫn không phải "đa số khách" của 29 bài.
            # Vế câu bị chấm trung lập thì lấy chiều có tỷ lệ cao hơn (vẫn phải dưới 50% mới báo lỗi)
            n = facts["reviewCount"] or 1
            keys = ("negPct",) if neg else ("posPct",) if pos else ("posPct", "negPct")
            share = max((round(known[a][k] * known[a]["mentions"] / n) for a in asp if a in known for k in keys),
                        default=0)
            if share < 50:
                errs.append(f"'{text[:60]}' nói là đa số / mọi người nhưng chỉ {share}% khách nói vậy")
                continue
        if any(w in f for w in MANY_WORDS) and (neg or pos) and not any(w in f for w in MINORITY_WORDS):
            # "nhiều người phàn nàn", "phàn nàn nghiêm trọng" cần ít nhất 10% tổng số khách
            n = facts["reviewCount"] or 1
            share = max((round(known[a]["negPct" if neg else "posPct"] * known[a]["mentions"] / n)
                         for a in asp if a in known), default=0)
            if share < 10:
                errs.append(f"'{text[:60]}' nói là nhiều khách / nghiêm trọng nhưng chỉ khoảng {share}% khách nói vậy; "
                            "hãy viết 'một số khách'")
                continue
        if where == "summary" and (neg or pos) and not any(a in known for a in asp):
            errs.append(f"'{text[:60]}' nhắc {'/'.join(ASPECTS[a].lower() for a in asp)} nhưng dữ liệu không có khía cạnh này")
            continue
        if where == "cons" or (where == "summary" and neg):
            if not any(a in neg_ok for a in asp):
                errs.append(f"'{text[:60]}' nói khách chê {'/'.join(ASPECTS[a].lower() for a in asp)} "
                            "nhưng dữ liệu không có đủ bài chê khía cạnh này")
        elif where == "pros" or (where == "summary" and pos):
            ok = pos_any if where == "pros" or any(w in f for w in MINORITY_WORDS) else pos_ok
            if not any(a in ok for a in asp):
                errs.append(f"'{text[:60]}' khen {'/'.join(ASPECTS[a].lower() for a in asp)} "
                            "nhưng dữ liệu không có đủ bài khen khía cạnh này")
    return errs


FOREIGN = re.compile(r"[぀-ヿ㐀-鿿가-힯Ѐ-ӿ]+")


QUOTE_CODE = r"\s*\(?\bQ\d+\b(?:\s*,\s*Q\d+)*\)?"

# So sánh tỷ lệ cảm xúc ("tiêu cực cao hơn tích cực") phải đúng với số liệu
_MORE = r"(?:cao hon|nhieu hon|vuot|lon hon|chiem uu the|cao nhat|ap dao)"


FRACTIONS = [("hai phan ba", 67), ("ba phan tu", 75), ("mot phan tu", 25), ("mot phan ba", 33),
             ("mot phan nam", 20), ("mot nua", 50)]


def sentiment_claim_errors(summary, pct):
    f = fold(summary)
    errs = []
    for side, other in (("tieu cuc", "tich cuc"), ("tich cuc", "tieu cuc")):
        if re.search(rf"{side}\S*(?: \S+){{0,4}} {_MORE}", f) or re.search(rf"{_MORE}(?: \S+){{0,3}} {other}", f):
            a, b = ("neg", "pos") if side == "tieu cuc" else ("pos", "neg")
            if pct[a] <= pct[b]:
                errs.append(f"tóm tắt nói {side.replace('tieu cuc', 'tiêu cực').replace('tich cuc', 'tích cực')} nhiều hơn, "
                            f"nhưng tích cực {pct['pos']}%, tiêu cực {pct['neg']}%")
            break
    # phân số viết bằng chữ ("chỉ khoảng một phần tư khách tiêu cực" khi thực tế 78%) phải gần đúng tỷ lệ
    for frac, val in FRACTIONS:
        for m in re.finditer(rf"{frac}((?: \S+){{0,12}})", f):
            near = f[max(0, m.start() - 60):m.start()] + m.group(1)
            side = ("neg" if re.search(r"tieu cuc|khong hai long|phan nan|\bche\b", near)
                    else "pos" if re.search(r"tich cuc|hai long|\bkhen\b", near) else None)
            if side and not (val - 15 <= pct[side] <= val + 15):
                errs.append(f"tóm tắt nói khoảng {val}% khách {'tiêu cực' if side == 'neg' else 'tích cực'} "
                            f"nhưng thực tế là {pct[side]}%")
    # "hơn một nửa số người không hài lòng" phải đúng với tỷ lệ cảm xúc
    for m in re.finditer(r"(?:hon|qua|vuot) (?:mot )?nua((?: \S+){0,8})", f):
        tail = m.group(1)
        if re.search(r"khong hai long|phan nan|tieu cuc|that vong|\bche\b", tail) and pct["neg"] <= 50:
            errs.append(f"tóm tắt nói hơn một nửa khách không hài lòng, nhưng tiêu cực chỉ {pct['neg']}%")
        elif re.search(r"hai long|\bkhen\b|tich cuc|thich", tail) and not re.search(r"khong hai long", tail) and pct["pos"] <= 50:
            errs.append(f"tóm tắt nói hơn một nửa khách hài lòng, nhưng tích cực chỉ {pct['pos']}%")
    return errs


def name_errors(summary, name):
    """Tên địa điểm phải viết đúng hoặc không nhắc; Qwen đôi khi viết sai ("Nha Hàng Quán Cuỹ")."""
    name, summary = unicodedata.normalize("NFC", name), unicodedata.normalize("NFC", summary)
    words = re.sub(r"[^\w ]+", " ", name.lower()).split()
    if len(words) < 2 or " ".join(words) in re.sub(r"[^\w ]+", " ", summary.lower()):
        return []
    fs, low = fold(summary), summary.lower()
    for i in range(len(words) - 1):
        pair = words[i:i + 2]
        if f" {' '.join(fold(w).strip() for w in pair)} " in fs and " ".join(pair) not in low:
            return [f"tên địa điểm bị viết sai, hãy viết đúng '{name}' hoặc không nhắc tên"]
    return []


def validate(out, facts, by_id, polarity_fn=None, name=""):
    errs = []
    # bỏ mã câu trích lọt vào chữ: "… nhiệt tình (Q1)."
    for p in out.get("pros", []) + out.get("cons", []):
        p["text"] = re.sub(QUOTE_CODE, "", p.get("text", "")).strip()
    out["summary"] = re.sub(QUOTE_CODE, "", out.get("summary", "")).strip()
    known_words = {w.lower() for t in [name] + [q["text"] for q in facts["quotes"]] for w in re.findall(r"[a-zA-Z]+", t)}
    known_words |= {"buffet", "rooftop", "decor", "cocktail", "espresso", "smoothie", "checkin", "checkout", "homestay",
                    "resort", "seafood", "takeaway", "website"}
    allowed = {1, 2, 3, 4, 5, facts["reviewCount"], *facts["sentimentPct"].values(), *facts["sentiment"].values(),
               *numbers_in(name)}  # số trong tên quán ("OYO 619", "GS25")
    for a in facts["aspects"]:
        allowed |= {a["mentions"], a["posPct"], a["negPct"], a["pos"], a["neg"]}
    for q in facts["quotes"]:  # số khách tự viết trong câu trích ("350k", "17h") không phải số bịa
        allowed |= numbers_in(q["text"])
    for t in facts.get("trends") or []:
        allowed |= {t["recentPosPct"], t["recentNegPct"], t["recentN"], t["olderPosPct"], t["olderNegPct"], t["olderN"], 12}
    if facts.get("period"):
        per = facts["period"]
        allowed |= {per["fromYear"], per["toYear"], per["recent2yPct"], per["recent2y"]}
    texts = [out.get("summary", "")] + [p.get("text", "") for p in out.get("pros", []) + out.get("cons", [])]
    stray = {n for t in texts for n in numbers_in(t)} - allowed
    if stray:
        errs.append(f"có con số không có trong dữ liệu: {sorted(stray)}")
    for t in texts:
        if FOREIGN.search(t):
            errs.append(f"có chữ không phải tiếng Việt: '{FOREIGN.search(t).group(0)}'")
        for w in re.findall(r"\b[a-zA-Z]{7,}\b", t):
            if w.lower() not in known_words:
                errs.append(f"có từ tiếng Anh '{w}', hãy viết bằng tiếng Việt")
    if not 40 <= len(out.get("summary", "")) <= 900:
        errs.append("summary phải dài 3–4 câu")
    for key, pol in (("pros", "pos"), ("cons", "neg")):
        for p in out.get(key, []):
            ok = [q for q in p.get("quotes", []) if q in by_id and by_id[q]["polarity"] == pol
                  and not looks_opposite(by_id[q]["text"], pol)]
            if not ok:
                errs.append(f"ý '{p.get('text', '')[:40]}' trong {key} không dẫn câu trích '{'khen' if pol == 'pos' else 'chê'}' hợp lệ")
            p["quotes"] = ok
    if facts["sentimentPct"]["neg"] > 0 and denies_complaints(out.get("summary", "")):
        errs.append(f"có {facts['sentimentPct']['neg']}% khách chấm 1–2 sao nên không được nói là không có phàn nàn / "
                    "ý kiến tiêu cực; bỏ ý này")
    if not out.get("pros") and facts["praise"]:
        errs.append("thiếu pros")
    if not facts["praise"] and len(out.get("pros", [])) > 2:
        errs.append("nơi này không có điểm được khen nổi bật nên chỉ được tối đa 2 điểm cộng")
    errs += sentiment_claim_errors(out.get("summary", ""), facts["sentimentPct"])
    if name:
        errs += name_errors(out.get("summary", ""), name)
    if polarity_fn is not None:
        errs += claim_errors(out, facts, polarity_fn, name)
    errs += trend_errors(out, facts, name, polarity_fn)
    errs += grounding_errors(out, facts, by_id, name)
    return errs


LEAD_CONJ = re.compile(r"^(?:nhưng|mà|và|còn|tuy nhiên|song|riêng|nói chung|nhìn chung|thì)\b[\s,]*", re.IGNORECASE)


def extractive(facts):
    """Bản dự phòng không dùng LLM: ghép số liệu và câu trích."""
    pct = facts["sentimentPct"]
    by_key = {a["key"]: a for a in facts["aspects"]}
    top = [by_key[k] for k in facts["praise"]][:2]
    low = sorted((by_key[k] for k in facts["complaints"]), key=lambda a: -a["neg"])[:1]
    if facts["reviewCount"] >= 10:
        s = f"Trong {facts['reviewCount']} bài đánh giá, {pct['pos']}% mang cảm xúc tích cực và {pct['neg']}% tiêu cực."
    else:  # ít bài: phần trăm dễ gây hiểu lầm
        s = f"Tóm tắt từ {facts['reviewCount']} bài đánh giá."
    if top:
        s += " Khách thường khen " + " và ".join(a["label"].lower() for a in top) + "."
    if low:
        s += f" Điểm hay bị phàn nàn là {low[0]['label'].lower()}."
    if facts.get("trends"):
        t = facts["trends"][0]  # cảm nhận chung đứng đầu nếu có
        if t["key"] == "overall":
            s += (" Trong 12 tháng gần đây, khách hài lòng hơn trước." if t["direction"] == "up"
                  else " Trong 12 tháng gần đây, khách kém hài lòng hơn trước.")
        else:
            s += (f" Trong 12 tháng gần đây, {t['label'].lower()} được khen nhiều hơn trước." if t["direction"] == "up"
                  else f" Trong 12 tháng gần đây, {t['label'].lower()} bị chê nhiều hơn trước.")
    by_id = {q["id"]: q for q in facts["quotes"]}
    seen = set()

    def best(a, pol, min_support):
        """Câu trích nhiều khách nói nhất của khía cạnh; ưu tiên câu đủ ý (từ 4 chữ), bỏ liên từ đầu câu."""
        cands = []
        for qid in a["quotes"][pol]:
            q = by_id[qid]
            text = LEAD_CONJ.sub("", q["text"].strip(" ,.;-")).strip(" ,.;-")
            if fold(text) in seen or q.get("support", 1) < min_support or looks_opposite(text, pol):
                continue
            cands.append((len(text.split()) >= 4, q.get("support", 1), qid, text))
        if not cands:
            return None
        _, _, qid, text = max(cands)
        seen.add(fold(text))
        return {"text": text[:1].upper() + text[1:], "quotes": [qid]}

    # điểm cộng: khía cạnh được khen nổi bật trước; nơi không có thì chỉ lấy ý có ít nhất 2 khách cùng nói
    pro_aspects = [by_key[k] for k in facts["praise"]] or facts["aspects"]
    pros = [p for p in (best(a, "pos", 1 if facts["praise"] else 2) for a in pro_aspects) if p][:3 if facts["praise"] else 2]
    # điểm trừ: chỉ khía cạnh bị chê đáng kể, chê nhiều nhất trước
    cons = [c for c in (best(a, "neg", 1) for a in sorted((by_key[k] for k in facts["complaints"]),
                                                          key=lambda a: -a["neg"])) if c][:2]
    return {"summary": s, "pros": pros, "cons": cons}


# "Chưa có phản ánh tiêu cực đáng kể nào", "không có khía cạnh nào bị phàn nàn"… (cho phép "không có nhiều phàn nàn")
_DENY = re.compile(r"\b(?:khong|chua)\s+(?:co|ai|bi|ghi nhan|thay)\b"
                   r"(?:\s+(?!nhieu\b|qua\b|lam\b)[^\s,;]+){0,9}?\s+(?:tieu cuc|phan nan|bi che|che bai)")


def denies_complaints(summary):
    return any(_DENY.search(fold(sent)) for sent in re.split(r"(?<=[.!?])\s+", summary or ""))


def _hard(errs):
    return [e for e in errs if not e.startswith(SOFT)]


def repair(out, facts, by_id, polarity_fn, name, max_cuts=3):
    """Bỏ bớt những câu sai (thường là câu bịa xu hướng / nói quá "đa số") thay vì bỏ cả bản Qwen viết.
    Mỗi lượt thử bỏ từng câu tóm tắt / điểm cộng / điểm trừ, giữ cách bỏ làm giảm nhiều lỗi nhất; dừng khi hết lỗi nặng.
    Không bỏ câu tóm tắt cuối cùng, không bỏ hết điểm cộng khi có điểm được khen, không bỏ hết điểm trừ khi có điểm bị chê.
    Trả về bản đã sửa, hoặc None nếu không sửa được trong max_cuts lần bỏ."""
    cur = {**out, "summary": out.get("summary", ""), "pros": list(out.get("pros", [])), "cons": list(out.get("cons", []))}
    errs = _hard(validate(cur, facts, by_id, polarity_fn, name))
    for _ in range(max_cuts):
        if not errs:
            return cur
        sents = [x for x in re.split(r"(?<=[.!?])\s+", cur["summary"].strip()) if x]
        options = []
        if len(sents) > 1:
            options += [{**cur, "summary": " ".join(sents[:i] + sents[i + 1:])} for i in range(len(sents))]
        for key, keep in (("pros", 1 if facts["praise"] else 0), ("cons", 1 if facts["complaints"] else 0)):
            if len(cur[key]) > keep:
                options += [{**cur, key: cur[key][:i] + cur[key][i + 1:]} for i in range(len(cur[key]))]
        best = None
        for cand in options:
            e = _hard(validate(cand, facts, by_id, polarity_fn, name))
            if best is None or len(e) < len(best[1]):
                best = (cand, e)
        if best is None or len(best[1]) >= len(errs):
            return None
        cur, errs = best
    return cur if not errs else None


class LlmUnavailable(RuntimeError):
    """Ollama không trả lời (tắt, GPU lỗi, quá giờ): không ghi bản dự phòng, để lần chạy sau làm lại."""


def summarize(name, kind, facts, polarity_fn=None):
    """Trả về (kết quả, cách sinh): 'llm', 'llm-retry', 'llm-repaired' (bỏ bớt câu sai) hoặc 'extractive'.
    Ném LlmUnavailable khi không gọi được Qwen; chỉ dùng bản trích câu khi Qwen trả lời nhưng sai hai lần."""
    if facts["reviewCount"] < 3 or not facts["quotes"]:
        return extractive(facts), "extractive"
    prompt, by_id = build_prompt(name, kind, facts)
    messages = [{"role": "system", "content": SYSTEM}, {"role": "user", "content": prompt}]
    out = None
    for attempt in range(2):
        try:
            out = call_llm(messages)
        except httpx.HTTPError as e:
            raise LlmUnavailable(f"{type(e).__name__}: {e}") from e
        except (json.JSONDecodeError, KeyError):
            continue
        errs = validate(out, facts, by_id, polarity_fn, name)
        if not errs or (attempt == 1 and all(e.startswith(SOFT) for e in errs)):
            return out, "llm" if attempt == 0 else "llm-retry"
        print(f"    [{name[:30]}] lần {attempt + 1} chưa đạt: " + " | ".join(errs), file=sys.stderr, flush=True)
        messages += [{"role": "assistant", "content": json.dumps(out, ensure_ascii=False)},
                     {"role": "user", "content": "Kết quả chưa đạt: " + "; ".join(e.removeprefix(SOFT) for e in errs)
                      + ". Hãy sửa và trả lại JSON."}]
    if out is not None:  # Qwen viết lần 2 vẫn sai: bỏ bớt câu sai trước khi phải dùng bản trích câu
        fixed = repair(out, facts, by_id, polarity_fn, name)
        if fixed is not None:
            return fixed, "llm-repaired"
    return extractive(facts), "extractive"
