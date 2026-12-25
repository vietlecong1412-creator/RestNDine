"""Cấu hình và tiện ích dùng chung cho các script AI (phân tích bình luận RestNDine)."""
import os
import re
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent
DATA_DIR = ROOT / "data"
# AI_MODEL_DIR: thử mô hình khác (vd. models/review-cls-v2 sau khi huấn luyện tiếp) mà không ghi đè bản đang dùng
MODEL_DIR = Path(os.environ["AI_MODEL_DIR"]) if os.environ.get("AI_MODEL_DIR") else ROOT / "models" / "review-cls"

BASE_MODEL = "AITeamVN/Vietnamese_Embedding_v2"
# 127.0.0.1 chứ không phải localhost: Windows thử IPv6 trước, mỗi lần gọi chậm thêm 2 giây
OLLAMA_URL = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
LLM_MODEL = os.environ.get("AI_LLM_MODEL", "qwen3.5:4b")

# Chuỗi kết nối: đặt AI_MSSQL để trỏ CSDL khác; mặc định SQL Server Express trên máy, đăng nhập Windows
MSSQL = os.environ.get("AI_MSSQL", "DRIVER={ODBC Driver 18 for SQL Server};SERVER=.\\SQLEXPRESS;DATABASE=RestNDine;"
                                   "Trusted_Connection=yes;TrustServerCertificate=yes")

# Cảm xúc: 0 = tiêu cực, 1 = trung lập, 2 = tích cực; lưu vào DB là -1 / 0 / 1
SENTIMENTS = ["neg", "neu", "pos"]

# Khía cạnh có nhãn từ điểm thành phần Google (1–5 sao) + khía cạnh chỉ nhận diện bằng từ khoá
LABELED_ASPECTS = {"food": "Đồ ăn", "service": "Dịch vụ", "ambience": "Bầu không khí", "room": "Phòng", "location": "Vị trí"}
ASPECTS = {**LABELED_ASPECTS, "price": "Giá cả", "clean": "Vệ sinh", "drink": "Đồ uống", "parking": "Gửi xe",
           "fun": "Trải nghiệm giải trí", "crowd": "Độ đông đúc"}  # fun, crowd: nhóm vui chơi (28/11/2026)
SUBRATING_KEYS = {"Đồ ăn": "food", "Dịch vụ": "service", "Bầu không khí": "ambience", "Phòng": "room", "Vị trí": "location"}

# Từ khoá (đã bỏ dấu) để biết một câu nói về khía cạnh nào
ASPECT_KEYWORDS = {
    "food": ["mon", "mon an", "do an", "thuc an", "an ngon", "huong vi", "ngon", "thuc don", "menu", "nuong", "pho bo", "pho ga", "to pho", "nuoc pho", "quan pho",
             "bun", "com", "banh", "hai san", "thit", "tom", "muc", "oc", "rau", "nuoc dung", "nuoc sot", "khai vi",
             "trang mieng", "buffet", "an sang", "bua sang", "dam da", "nhat nheo", "tuoi ngon", "tuoi song", "food", "dish"],
    "drink": ["ca phe", "cafe", "coffee", "tra sua", "nuoc ep", "sinh to", "cocktail", "bia", "ruou", "do uong", "nuoc uong",
              "matcha", "latte", "cacao", "smoothie", "espresso"],
    "service": ["phuc vu", "nhan vien", "thai do", "nhiet tinh", "than thien", "chu quan", "quan ly", "le tan", "dich vu",
                "tu van", "cham soc", "ho tro", "staff", "service", "len mon", "goi mon", "cho lau", "doi lau", "chu dao",
                "lich su", "kho chiu", "niem no"],
    "ambience": ["khong gian", "khong khi", "view", "trang tri", "decor", "am cung", "rong rai", "chat hep", "on ao",
                 "yen tinh", "tieng nhac", "nhac", "anh sang", "thoang mat", "song ao", "ban ghe", "san thuong", "rooftop",
                 "vibe", "ambience", "chill"],
    "price": ["gia ca", "gia tien", "muc gia", "gia hop ly", "gia re", "gia hoi", "gia cao", "gia mem", "gia dat", "hoi dat",
              "kha dat", "qua dat", "re hon", "kha re", "phai chang", "chat chem", "hoa don", "bill", "dang dong tien",
              "dang tien", "xung dang", "price", "expensive", "cheap"],
    "location": ["vi tri", "trung tam", "de tim", "kho tim", "dia chi", "mat tien", "trong hem", "hem nho",
                 "di bo", "gan bien", "gan cho", "location"],
    "room": ["phong", "giuong", "chan ga", "phong tam", "nha tam", "voi sen", "dieu hoa", "may lanh", "ban cong", "cach am",
             "tien nghi", "room", "bed", "nhan phong", "tra phong", "check in", "checkin"],
    "clean": ["sach", "sach se", "ve sinh", "ban thiu", "rat ban", "qua ban", "mui hoi", "boc mui", "con gian", "chuot", "nha ve sinh",
              "toilet", "wc", "bui", "clean", "dirty"],
    "parking": ["gui xe", "dau xe", "do xe", "bai xe", "giu xe", "cho de xe", "parking"],
    # nhóm vui chơi: rạp phim, karaoke, bowling / bi-a, khu trò chơi, bar có nhạc
    "fun": ["phong hat", "phong chieu", "man hinh", "am thanh", "loa", "micro", "suat chieu", "xem phim", "bo phim",
            "tro choi", "may game", "choi game", "ban bida", "ban bi a", "lan bowling", "choi bowling", "khu vui choi",
            "do choi", "dj", "nhac song", "ban nhac", "live music", "san khau"],
    "crowd": ["dong nguoi", "dong duc", "chen chuc", "xep hang", "qua dong", "rat dong", "vang ve", "vang khach",
              "it nguoi", "chat cho", "het cho", "het ban"],
}


def fold(s):
    """Bỏ dấu tiếng Việt, chữ thường, gom khoảng trắng (khớp với bộ tìm kiếm của app)."""
    s = unicodedata.normalize("NFD", (s or "").lower()).replace("đ", "d")
    s = "".join(ch for ch in s if unicodedata.category(ch) != "Mn")
    return " " + re.sub(r"\s+", " ", s).strip() + " "


_SENT_SPLIT = re.compile(r"(?<=[.!?…])\s+|\n+|(?<=[,;])\s+(?=(?:nhưng|tuy nhiên|còn|riêng|mà)\b)", re.IGNORECASE)


def split_sentences(text, min_len=8, max_len=400):
    """Tách bình luận thành câu; bỏ câu quá ngắn, cắt câu quá dài."""
    out = []
    for part in _SENT_SPLIT.split(text or ""):
        part = re.sub(r"\s+", " ", part).strip(" -•*·\t")
        if len(part) >= min_len:
            out.append(part[:max_len])
    return out


_CLAUSE_SPLIT = re.compile(r"\s*[,;]\s*|\s+(?=(?:nhưng|tuy nhiên|song|còn|riêng)\s)", re.IGNORECASE)


def split_clauses(sentence, min_len=6):
    """Tách câu thành vế ("Đồ ăn ngon, nhân viên thân thiện nhưng giá hơi đắt" -> 3 vế) để chấm từng khía cạnh."""
    parts = [p.strip() for p in _CLAUSE_SPLIT.split(sentence or "")]
    out = []
    for p in parts:
        # vế quá ngắn ("rất ngon") gộp vào vế trước
        if out and len(p) < min_len:
            out[-1] += ", " + p
        elif p:
            out.append(p)
    return out


# Cụm trùng chữ với từ khoá sau khi bỏ dấu ("phong phú" ≠ "phòng", "phong vị" ≠ "phòng"): bỏ đi trước khi khớp
NOT_KEYWORDS = ["danh gia", "phong phu", "phong cach", "phong canh", "phong vi", "phong thai", "phong tuc", "phong trao",
                "phong thuy", "phong su", "phong do", "phong tro", "phong chong", "cuc phong"]


def aspects_of(sentence):
    """Các khía cạnh một câu nhắc tới (theo từ khoá đã bỏ dấu)."""
    f = fold(sentence)
    f = re.sub(r"[^a-z0-9 ]+", " ", f)
    f = " " + re.sub(r"\s+", " ", f).strip() + " "
    for phrase in NOT_KEYWORDS:
        f = f.replace(f" {phrase} ", " | ")
    return [a for a, kws in ASPECT_KEYWORDS.items() if any(f" {k} " in f for k in kws)]


# Cụm khen / chê rõ nghĩa mà bộ phân loại hay chấm ngược ("giá cả phải chặng" bị gắn nhãn chê)
PRAISE_CUES = ["phai chang", "hop ly", "gia re", "re ma ngon", "binh dan", "xung dang", "dang dong tien"]
BLAME_CUES = ["qua te", "rat te", "hoi te", "kha te", "that te", "te qua", "toi te", "that vong", "khong ngon",
              "khong sach", "chat chem", "qua dat", "hoi dat", "rat dat", "thiu"]
_NEGATORS = {"khong", "ko", "k", "kg", "chua", "cha", "chang", "hok", "hong", "deo"}


def looks_opposite(text, polarity):
    """True khi câu có cụm khen rõ nghĩa mà lại mang nhãn chê (hoặc ngược lại), không tính cụm bị phủ định."""
    f = " " + re.sub(r"\s+", " ", re.sub(r"[^a-z0-9 ]+", " ", fold(text))).strip() + " "
    for cue in PRAISE_CUES if polarity in ("neg", -1) else BLAME_CUES:
        for m in re.finditer(f" {cue} ", f):
            if not set(f[:m.start()].split()[-2:]) & _NEGATORS:
                return True
    return False


def connect():
    import pyodbc
    return pyodbc.connect(MSSQL, timeout=20)


def place_split(place_id):
    """Chia tập theo địa điểm (không để bình luận cùng một nơi nằm ở cả train và test)."""
    h = (place_id * 2654435761) % 100
    return "test" if h < 10 else "val" if h < 20 else "train"
