"""Suy luận: chấm cảm xúc từng bình luận và từng vế câu theo khía cạnh, gộp lại theo địa điểm.

Bình luận -> Sentiment (-1/0/1), SentimentScore (P(tích cực) − P(tiêu cực)),
            AspectsJson {khía cạnh: {"s": -1/0/1, "c": độ tin, "q": vế câu tiêu biểu}}.
Gộp theo địa điểm: facts.py.
"""
import json
import re

import numpy as np
import torch

from common import MODEL_DIR, aspects_of, split_clauses, split_sentences
from model import load_trained

CALIB_PATH = MODEL_DIR / "calibration.json"  # độ lệch log theo lớp, do calibrate.py dò trên tập val

class Analyzer:
    def __init__(self, device=None):
        self.tok, self.model, self.device = load_trained(device)
        self.bias = None
        if CALIB_PATH.exists():
            self.bias = torch.tensor(json.loads(CALIB_PATH.read_text(encoding="utf-8"))["bias_log"])

    @torch.no_grad()
    def probs(self, texts, max_len=256, bs=64):
        """Xác suất [tiêu cực, trung lập, tích cực] của đầu cảm xúc chung cho từng đoạn văn."""
        out = np.zeros((len(texts), 3), dtype=np.float32)
        order = sorted(range(len(texts)), key=lambda i: len(texts[i]))
        for k in range(0, len(order), bs):
            idx = order[k:k + bs]
            enc = self.tok([texts[i] for i in idx], truncation=True, max_length=max_len, padding=True,
                           return_tensors="pt").to(self.device)
            logits, _, _ = self.model(enc["input_ids"], enc["attention_mask"])
            logits = logits.float().cpu()
            if self.bias is not None:
                logits = logits + self.bias
            out[idx] = torch.softmax(logits, -1).numpy()
        return out

    @torch.no_grad()
    def embed(self, texts, max_len=96, bs=128):
        """Vector [CLS] đã chuẩn hoá (để gom các câu cùng ý)."""
        out = np.zeros((len(texts), self.model.encoder.config.hidden_size), dtype=np.float32)
        order = sorted(range(len(texts)), key=lambda i: len(texts[i]))
        for k in range(0, len(order), bs):
            idx = order[k:k + bs]
            enc = self.tok([texts[i] for i in idx], truncation=True, max_length=max_len, padding=True,
                           return_tensors="pt").to(self.device)
            cls = self.model.embed(enc["input_ids"], enc["attention_mask"]).float()
            out[idx] = torch.nn.functional.normalize(cls, dim=-1).cpu().numpy()
        return out

    def analyze_reviews(self, texts):
        """Phân tích nhiều bình luận một lượt; trả về list (sentiment, score, aspects_dict)."""
        review_p = self.probs(texts)
        clauses, owner = [], []
        for i, t in enumerate(texts):
            for sent in split_sentences(t):
                for cl in split_clauses(sent):
                    asp = aspects_of(cl)
                    if asp:
                        clauses.append((cl, asp))
                        owner.append(i)
        clause_p = self.probs([c for c, _ in clauses], max_len=96, bs=128) if clauses else np.zeros((0, 3))

        per_review = [dict() for _ in texts]
        for (cl, asp), i, p in zip(clauses, owner, clause_p):
            lab = int(p.argmax())
            conf = float(p.max())
            for a in asp:
                cur = per_review[i].get(a)
                if cur is None or conf > cur["c"]:
                    per_review[i][a] = {"s": lab - 1, "c": round(conf, 3), "q": cl[:240]}

        results = []
        for p, asp in zip(review_p, per_review):
            results.append((int(p.argmax()) - 1, round(float(p[2] - p[0]), 4), asp))
        return results


def numbers_in(text):
    return {int(x.replace(".", "")) for x in re.findall(r"\d[\d.]*", text or "") if x.replace(".", "").isdigit()}
