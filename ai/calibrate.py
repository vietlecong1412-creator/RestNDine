"""Hiệu chỉnh đầu cảm xúc sau huấn luyện (không huấn luyện lại).

Tập huấn luyện đã cân bằng lại (giữ hết bài chê/trung lập, chỉ lấy một phần bài khen) nên mô hình "tưởng" bài trung lập
và bài chê phổ biến hơn thực tế -> gán thừa "trung lập". Ở đây cộng một độ lệch log vào từng lớp, dò trên tập val để
macro-F1 cao nhất, rồi kiểm tra trên tập test. Kết quả: ai/models/review-cls/calibration.json (analyze.py tự áp dụng).

  python calibrate.py
"""
import json
import time

import numpy as np
import torch
from sklearn.metrics import classification_report, f1_score

from analyze import Analyzer, CALIB_PATH
from common import DATA_DIR

LIMIT = 25000
NEG_RECALL_DROP = 0.01  # không đổi bắt bài chê lấy macro-F1: recall tiêu cực trên val giảm tối đa 1 điểm


def rows_of(split):
    out = []
    with open(DATA_DIR / "reviews.jsonl", encoding="utf-8") as f:
        for line in f:
            r = json.loads(line)
            if r["split"] == split:
                out.append(r)
    return out[:LIMIT]


def apply(p, bias):
    q = p * np.exp(np.asarray(bias, dtype=np.float32))
    return q / q.sum(1, keepdims=True)


def main():
    CALIB_PATH.unlink(missing_ok=True)  # đo trên đầu ra gốc
    an = Analyzer("cuda" if torch.cuda.is_available() else "cpu")
    t = time.time()
    val, test = rows_of("val"), rows_of("test")
    pv = an.probs([r["text"] for r in val])
    pt = an.probs([r["text"] for r in test])
    yv = np.array([r["label"] for r in val])
    yt = np.array([r["label"] for r in test])
    print(f"suy luận xong {len(val)} + {len(test)} bài trong {time.time() - t:.0f}s")

    def neg_recall(pred):
        return float((pred[yv == 0] == 0).mean())

    floor = neg_recall(pv.argmax(1)) - NEG_RECALL_DROP
    grid = np.round(np.arange(-3.0, 1.01, 0.1), 2)
    best = (f1_score(yv, pv.argmax(1), average="macro"), (0.0, 0.0, 0.0))
    for bn in grid:
        for bu in grid:
            pred = apply(pv, (bn, bu, 0.0)).argmax(1)
            if neg_recall(pred) < floor:
                continue
            f = f1_score(yv, pred, average="macro")
            if f > best[0] + 1e-6:
                best = (f, (float(bn), float(bu), 0.0))
    bias = best[1]
    res = {"bias_log": bias, "val_macro_f1_before": round(f1_score(yv, pv.argmax(1), average="macro"), 4),
           "val_macro_f1_after": round(best[0], 4)}
    for name, p in (("test_before", pt), ("test_after", apply(pt, bias))):
        pred = p.argmax(1)
        res[name] = {"macro_f1": round(f1_score(yt, pred, average="macro"), 4),
                     "accuracy": round(float((yt == pred).mean()), 4),
                     "pred_counts": np.bincount(pred, minlength=3).tolist()}
        print(f"\n== {name}: {res[name]}")
        print(classification_report(yt, pred, target_names=["tiêu cực", "trung lập", "tích cực"], digits=3))
    print("độ lệch (chê, trung lập, khen):", bias, "· nhãn thật test:", np.bincount(yt, minlength=3).tolist())
    CALIB_PATH.write_text(json.dumps(res, ensure_ascii=False, indent=1), encoding="utf-8")
    print("đã lưu", CALIB_PATH)


if __name__ == "__main__":
    main()
