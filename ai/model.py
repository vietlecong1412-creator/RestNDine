"""Mô hình phân loại bình luận: Vietnamese_Embedding_v2 (bộ mã hoá) + đầu cảm xúc chung + đầu cảm xúc theo khía cạnh."""
import json

import torch
from torch import nn
from transformers import AutoModel, AutoTokenizer

from common import BASE_MODEL, LABELED_ASPECTS, MODEL_DIR

ASPECT_KEYS = list(LABELED_ASPECTS)  # thứ tự cố định của đầu khía cạnh


class ReviewClassifier(nn.Module):
    def __init__(self, encoder):
        super().__init__()
        self.encoder = encoder
        h = encoder.config.hidden_size
        self.dropout = nn.Dropout(0.1)
        self.overall = nn.Linear(h, 3)
        self.aspects = nn.Linear(h, 3 * len(ASPECT_KEYS))

    def embed(self, input_ids, attention_mask):
        out = self.encoder(input_ids=input_ids, attention_mask=attention_mask)
        return out.last_hidden_state[:, 0]  # bge-m3 dùng vector [CLS]

    def forward(self, input_ids, attention_mask):
        cls = self.dropout(self.embed(input_ids, attention_mask))
        return self.overall(cls), self.aspects(cls).view(-1, len(ASPECT_KEYS), 3), cls


def load_base(dtype=torch.bfloat16):
    tok = AutoTokenizer.from_pretrained(BASE_MODEL)
    enc = AutoModel.from_pretrained(BASE_MODEL, dtype=dtype)
    return tok, enc


def save(model, tok, metrics, out_dir=None):
    out_dir = out_dir or MODEL_DIR
    out_dir.mkdir(parents=True, exist_ok=True)
    model.encoder.save_pretrained(out_dir / "encoder", safe_serialization=True)
    tok.save_pretrained(out_dir / "encoder")
    torch.save({"overall": model.overall.state_dict(), "aspects": model.aspects.state_dict(),
                "aspect_keys": ASPECT_KEYS}, out_dir / "heads.pt")
    (out_dir / "metrics.json").write_text(json.dumps(metrics, ensure_ascii=False, indent=2), encoding="utf-8")


def load_for_finetune(dtype=torch.bfloat16):
    """Mô hình đã fine-tune (MODEL_DIR) làm điểm xuất phát để huấn luyện tiếp; không cần mô hình gốc."""
    tok = AutoTokenizer.from_pretrained(MODEL_DIR / "encoder")
    model = ReviewClassifier(AutoModel.from_pretrained(MODEL_DIR / "encoder", dtype=dtype))
    heads = torch.load(MODEL_DIR / "heads.pt", map_location="cpu")
    model.overall.load_state_dict(heads["overall"])
    model.aspects.load_state_dict(heads["aspects"])
    return tok, model


def load_trained(device=None, dtype=None):
    """Nạp mô hình đã fine-tune để suy luận (GPU fp16 nếu có, không thì CPU fp32)."""
    device = device or ("cuda" if torch.cuda.is_available() else "cpu")
    dtype = dtype or (torch.float16 if device == "cuda" else torch.float32)
    tok = AutoTokenizer.from_pretrained(MODEL_DIR / "encoder")
    enc = AutoModel.from_pretrained(MODEL_DIR / "encoder", dtype=dtype)
    model = ReviewClassifier(enc)
    heads = torch.load(MODEL_DIR / "heads.pt", map_location="cpu")
    model.overall.load_state_dict(heads["overall"])
    model.aspects.load_state_dict(heads["aspects"])
    model.overall.to(dtype)
    model.aspects.to(dtype)
    return tok, model.to(device).eval(), device
