"""Huấn luyện bộ phân loại bình luận trên GPU 6 GB.

Bước A (đóng băng): lấy vector [CLS] của Vietnamese_Embedding_v2 gốc, huấn luyện hồi quy logistic -> mốc so sánh.
Bước B (fine-tune): LoRA trên bộ mã hoá (bf16) + đầu phân loại, 1 epoch trên tập cân bằng lại; gộp LoRA khi lưu.
Kết quả: ai/models/review-cls/ (encoder/, heads.pt, metrics.json). So sánh macro-F1 của A và B trên tập test.

  python train_review_model.py              # A rồi B
  python train_review_model.py --only-a     # chỉ chạy mốc A
  python train_review_model.py --pos 30000 --epochs 1 --batch 16 --max-len 256
"""
import json
import math
import random
import sys
import time

import numpy as np
import torch
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import classification_report, f1_score
from torch import nn

from common import DATA_DIR
from model import ASPECT_KEYS, ReviewClassifier, load_base, save


def opt(name, default):
    a = sys.argv
    return type(default)(a[a.index(name) + 1]) if name in a else default


SEED = 13
MAX_LEN = opt("--max-len", 256)
BATCH = opt("--batch", 16)
EPOCHS = opt("--epochs", 1)
POS_SAMPLE = opt("--pos", 30000)    # bình luận 5★/4★ lấy vào tập huấn luyện (tập gốc lệch về tích cực)
TEST_LIMIT = opt("--test", 25000)
A_TRAIN = opt("--a-train", 30000)
LIMIT = opt("--limit", 0)            # chạy thử: giới hạn số bài train/test
DEVICE = "cuda"


def load_rows():
    rows = {"train": [], "val": [], "test": []}
    with open(DATA_DIR / "reviews.jsonl", encoding="utf-8") as f:
        for line in f:
            r = json.loads(line)
            rows[r["split"]].append(r)
    return rows


def balanced_train(train, pos_n, rnd):
    by = {0: [], 1: [], 2: []}
    for r in train:
        by[r["label"]].append(r)
    rnd.shuffle(by[2])
    out = by[0] + by[1] + by[2][:pos_n]
    rnd.shuffle(out)
    return out


def aspect_targets(rows):
    t = np.full((len(rows), len(ASPECT_KEYS)), -100, dtype=np.int64)
    for i, r in enumerate(rows):
        for j, a in enumerate(ASPECT_KEYS):
            if a in r["aspects"]:
                t[i, j] = r["aspects"][a]
    return t


def batches(rows, size):
    for i in range(0, len(rows), size):
        yield rows[i:i + size]


def tokenize(tok, rows):
    enc = tok([r["text"] for r in rows], truncation=True, max_length=MAX_LEN, padding=True, return_tensors="pt")
    return enc["input_ids"].to(DEVICE), enc["attention_mask"].to(DEVICE)


@torch.no_grad()
def encode_cls(model, tok, rows, bs=64):
    model.eval()
    # sắp theo độ dài để ít đệm, rồi trả về đúng thứ tự
    order = sorted(range(len(rows)), key=lambda i: len(rows[i]["text"]))
    out = np.zeros((len(rows), model.encoder.config.hidden_size), dtype=np.float32)
    for k in range(0, len(order), bs):
        idx = order[k:k + bs]
        ids, mask = tokenize(tok, [rows[i] for i in idx])
        with torch.autocast("cuda", dtype=torch.bfloat16):
            cls = model.embed(ids, mask)
        out[idx] = torch.nn.functional.normalize(cls.float(), dim=-1).cpu().numpy()
    return out


@torch.no_grad()
def predict(model, tok, rows, bs=64):
    model.eval()
    order = sorted(range(len(rows)), key=lambda i: len(rows[i]["text"]))
    ov = np.zeros(len(rows), dtype=np.int64)
    asp = np.zeros((len(rows), len(ASPECT_KEYS)), dtype=np.int64)
    for k in range(0, len(order), bs):
        idx = order[k:k + bs]
        ids, mask = tokenize(tok, [rows[i] for i in idx])
        with torch.autocast("cuda", dtype=torch.bfloat16):
            o, a, _ = model(ids, mask)
        ov[idx] = o.argmax(-1).cpu().numpy()
        asp[idx] = a.argmax(-1).cpu().numpy()
    return ov, asp


def score(y_true, y_pred, asp_true=None, asp_pred=None):
    res = {"overall_macro_f1": round(f1_score(y_true, y_pred, average="macro"), 4)}
    if asp_true is not None:
        for j, a in enumerate(ASPECT_KEYS):
            m = asp_true[:, j] >= 0
            if m.sum() > 50:
                res[f"{a}_macro_f1"] = round(f1_score(asp_true[m, j], asp_pred[m, j], average="macro"), 4)
    return res


def step_a(model, tok, train, test):
    print(f"[A] mã hoá {len(train)} bài train + {len(test)} bài test bằng mô hình gốc (đóng băng)…", flush=True)
    t0 = time.time()
    xtr, xte = encode_cls(model, tok, train), encode_cls(model, tok, test)
    print(f"[A] mã hoá xong sau {time.time() - t0:.0f}s", flush=True)
    ytr, yte = np.array([r["label"] for r in train]), np.array([r["label"] for r in test])
    clf = LogisticRegression(max_iter=2000, class_weight="balanced").fit(xtr, ytr)
    pred = clf.predict(xte)
    atr, ate = aspect_targets(train), aspect_targets(test)
    apred = np.zeros_like(ate)
    for j in range(len(ASPECT_KEYS)):
        m = atr[:, j] >= 0
        if len(set(atr[m, j])) == 3:
            apred[:, j] = LogisticRegression(max_iter=2000, class_weight="balanced").fit(xtr[m], atr[m, j]).predict(xte)
    res = score(yte, pred, ate, apred)
    print("[A]", res, flush=True)
    print(classification_report(yte, pred, target_names=["tiêu cực", "trung lập", "tích cực"], labels=[0, 1, 2],
                                digits=3, zero_division=0))
    return res


def step_b(model, tok, train, val, test, lr_lora=2e-4, lr_head=1e-3):
    """lr_lora / lr_head: tốc độ học; huấn luyện tiếp từ mô hình đã fine-tune thì dùng mức thấp hơn."""
    from peft import LoraConfig, get_peft_model

    lora = LoraConfig(r=16, lora_alpha=32, lora_dropout=0.05,
                      target_modules=["query", "key", "value", "dense"], bias="none")
    model.encoder = get_peft_model(model.encoder, lora)
    model.encoder.print_trainable_parameters()
    model.encoder.enable_input_require_grads()
    model.encoder.gradient_checkpointing_enable(gradient_checkpointing_kwargs={"use_reentrant": False})
    model.overall.float()
    model.aspects.float()

    counts = np.bincount([r["label"] for r in train], minlength=3)
    w = torch.tensor(len(train) / (3 * counts), dtype=torch.float32, device=DEVICE) ** 0.5  # nửa mức cân bằng
    ce_overall = nn.CrossEntropyLoss(weight=w)
    ce_aspect = nn.CrossEntropyLoss(ignore_index=-100)

    params_lora = [p for n, p in model.encoder.named_parameters() if p.requires_grad]
    params_head = list(model.overall.parameters()) + list(model.aspects.parameters())
    optim = torch.optim.AdamW([{"params": params_lora, "lr": lr_lora}, {"params": params_head, "lr": lr_head}],
                              weight_decay=0.01)
    steps = EPOCHS * math.ceil(len(train) / BATCH)
    warm = int(steps * 0.06)
    # khởi động tuyến tính 6% số bước rồi giảm tuyến tính về 0
    sched = torch.optim.lr_scheduler.LambdaLR(
        optim, lambda s: (s + 1) / max(1, warm) if s < warm else max(0.0, (steps - s) / max(1, steps - warm)))

    atr = aspect_targets(train)
    step, t0 = 0, time.time()
    for ep in range(EPOCHS):
        model.train()
        idx = list(range(len(train)))
        random.Random(SEED + ep).shuffle(idx)
        for k in range(0, len(idx), BATCH):
            b = idx[k:k + BATCH]
            ids, mask = tokenize(tok, [train[i] for i in b])
            y = torch.tensor([train[i]["label"] for i in b], device=DEVICE)
            ya = torch.tensor(atr[b], device=DEVICE)
            with torch.autocast("cuda", dtype=torch.bfloat16):
                o, a, _ = model(ids, mask)
            loss = ce_overall(o.float(), y)
            if (ya >= 0).any():
                loss = loss + 0.5 * ce_aspect(a.float().reshape(-1, 3), ya.reshape(-1))
            loss.backward()
            torch.nn.utils.clip_grad_norm_(params_lora + params_head, 1.0)
            optim.step()
            sched.step()
            optim.zero_grad(set_to_none=True)
            step += 1
            if step % 200 == 0 or step == steps:
                el = time.time() - t0
                print(f"[B] bước {step}/{steps} · loss {loss.item():.3f} · {el / 60:.1f} phút "
                      f"· còn ~{el / step * (steps - step) / 60:.0f} phút", flush=True)

    model.encoder = model.encoder.merge_and_unload()
    vp, _ = predict(model, tok, val)
    print("[B] val", score(np.array([r["label"] for r in val]), vp), flush=True)
    ov, asp = predict(model, tok, test)
    yte = np.array([r["label"] for r in test])
    res = score(yte, ov, aspect_targets(test), asp)
    print("[B]", res, flush=True)
    print(classification_report(yte, ov, target_names=["tiêu cực", "trung lập", "tích cực"], labels=[0, 1, 2],
                                digits=3, zero_division=0))
    return res


def main():
    random.seed(SEED)
    torch.manual_seed(SEED)
    rnd = random.Random(SEED)
    rows = load_rows()
    train = balanced_train(rows["train"], POS_SAMPLE, rnd)
    val = rnd.sample(rows["val"], min(5000, len(rows["val"])))
    test = rows["test"][:TEST_LIMIT]
    if LIMIT:
        train, test = train[:LIMIT], rnd.sample(rows["test"], LIMIT)
    print(f"train {len(train)} (nhãn {np.bincount([r['label'] for r in train]).tolist()}), val {len(val)}, test {len(test)}")

    tok, enc = load_base(torch.bfloat16)
    model = ReviewClassifier(enc).to(DEVICE)
    a_train = rnd.sample(train, min(A_TRAIN, len(train)))
    res_a = step_a(model, tok, a_train, test)
    if "--only-a" in sys.argv:
        return
    res_b = step_b(model, tok, train, val, test)

    model.encoder.to(torch.float16)
    save(model, tok, {"A_frozen": res_a, "B_finetuned": res_b, "train_size": len(train), "test_size": len(test),
                      "max_len": MAX_LEN, "epochs": EPOCHS, "lora": {"r": 16, "alpha": 32}})
    better = res_b["overall_macro_f1"] > res_a["overall_macro_f1"]
    print(f"Macro-F1 cảm xúc chung: A {res_a['overall_macro_f1']} -> B {res_b['overall_macro_f1']} "
          f"({'B tốt hơn' if better else 'B KHÔNG tốt hơn A'})")


if __name__ == "__main__":
    main()
