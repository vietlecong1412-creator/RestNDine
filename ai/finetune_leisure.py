"""Huấn luyện tiếp bộ phân loại cho nhóm địa điểm vui chơi (Giải trí, Mua sắm, Bar & pub).

Xuất phát từ mô hình đã fine-tune (models/review-cls, không cần mô hình gốc), LoRA với tốc độ học thấp, trên:
  - toàn bộ bài train của nhóm vui chơi (cân bằng lại nhãn),
  - trộn thêm một phần bài train cũ (ăn uống, lưu trú) để mô hình không quên cái đã học.
Đánh giá trước / sau trên HAI tập test chia theo địa điểm: nhóm vui chơi và nhóm cũ.
Lưu vào thư mục mới (mặc định models/review-cls-v2), KHÔNG ghi đè mô hình đang dùng.

  python export_dataset.py                       # xuất lại data/reviews.jsonl sau khi nhập dữ liệu mới
  python finetune_leisure.py [--replay 20000] [--epochs 1] [--out models/review-cls-v2] [--limit 300]
Sau đó: AI_MODEL_DIR=models/review-cls-v2 python calibrate.py, rồi đổi tên thư mục nếu kết quả tốt hơn.
"""
import json
import random
import sys
from pathlib import Path

import numpy as np
import torch

from common import ROOT, connect
from model import load_for_finetune, save
from train_review_model import (DEVICE, SEED, TEST_LIMIT, aspect_targets, balanced_train, load_rows, predict, score,
                                step_b)

LEISURE_CATS = (4, 5, 6)


def opt(name, default):
    a = sys.argv
    return type(default)(a[a.index(name) + 1]) if name in a else default


REPLAY = opt("--replay", 20000)       # số bài train cũ trộn vào
LIMIT = opt("--limit", 0)             # chạy thử nhanh: giới hạn số bài mỗi tập
OUT = Path(opt("--out", str(ROOT / "models" / "review-cls-v2")))
LR_LORA, LR_HEAD = 5e-5, 2e-4         # thấp hơn lần đầu (2e-4, 1e-3): chỉnh nhẹ, không học lại từ đầu


def leisure_places():
    if "--fake-leisure" in sys.argv:  # chạy thử khi chưa có dữ liệu: coi 150 nơi đầu là nhóm vui chơi
        return set(range(1, 151))
    cur = connect().cursor()
    cur.execute(f"SELECT DISTINCT PlacesId FROM PlaceCategoryAssignments WHERE CategoriesId IN {LEISURE_CATS}")
    return {r[0] for r in cur.fetchall()}


def evaluate(model, tok, sets):
    out = {}
    for name, rows in sets.items():
        if not rows:
            continue
        ov, asp = predict(model, tok, rows)
        out[name] = score(np.array([r["label"] for r in rows]), ov, aspect_targets(rows), asp)
    return out


def main():
    random.seed(SEED)
    torch.manual_seed(SEED)
    rnd = random.Random(SEED)
    lp = leisure_places()
    rows = load_rows()
    split = {k: ([r for r in v if r["place"] in lp], [r for r in v if r["place"] not in lp]) for k, v in rows.items()}
    (l_train, o_train), (l_val, o_val), (l_test, o_test) = split["train"], split["val"], split["test"]
    if not l_train:
        sys.exit(f"Chưa có bài đánh giá nào của nhóm vui chơi trong data/reviews.jsonl ({len(lp)} nơi trong DB). "
                 "Nhập dữ liệu rồi chạy lại export_dataset.py.")

    # nhóm vui chơi: giữ hết bài tiêu cực / trung lập, bài tích cực tối đa gấp đôi số đó
    lab = np.bincount([r["label"] for r in l_train], minlength=3)
    train_l = balanced_train(l_train, int(2 * (lab[0] + lab[1])), rnd)
    train_o = balanced_train(rnd.sample(o_train, min(len(o_train), REPLAY * 3)), REPLAY // 2, rnd)[:REPLAY]
    train = train_l + train_o
    rnd.shuffle(train)
    val = rnd.sample(l_val, min(1500, len(l_val))) + rnd.sample(o_val, min(1500, len(o_val)))
    tests = {"vui_choi": l_test, "cu": o_test[:TEST_LIMIT]}
    if LIMIT:
        train, val = train[:LIMIT], val[:LIMIT]
        tests = {k: v[:LIMIT] for k, v in tests.items()}
    print(f"nơi vui chơi trong DB: {len(lp)} · train {len(train)} (vui chơi {len(train_l)}, cũ {len(train_o)}; "
          f"nhãn {np.bincount([r['label'] for r in train], minlength=3).tolist()}) · test vui chơi "
          f"{len(tests['vui_choi'])}, cũ {len(tests['cu'])}", flush=True)

    tok, model = load_for_finetune(torch.bfloat16)
    model.to(DEVICE)
    before = evaluate(model, tok, tests)
    print("TRƯỚC:", before, flush=True)
    step_b(model, tok, train, val, tests["vui_choi"] or tests["cu"], lr_lora=LR_LORA, lr_head=LR_HEAD)
    after = evaluate(model, tok, tests)
    print("SAU:  ", after, flush=True)

    model.encoder.to(torch.float16)
    save(model, tok, {"from": "review-cls (huấn luyện tiếp)", "before": before, "after": after,
                      "train_size": len(train), "train_leisure": len(train_l), "train_replay": len(train_o),
                      "lr": {"lora": LR_LORA, "head": LR_HEAD}}, OUT)
    d_new = after.get("vui_choi", {}).get("overall_macro_f1", 0) - before.get("vui_choi", {}).get("overall_macro_f1", 0)
    d_old = after["cu"]["overall_macro_f1"] - before["cu"]["overall_macro_f1"]
    ok = d_new > 0 and d_old >= -0.01
    print(f"Macro-F1 cảm xúc chung: vui chơi {d_new:+.4f}, nhóm cũ {d_old:+.4f} -> "
          f"{'NÊN dùng mô hình mới' if ok else 'GIỮ mô hình cũ'} · đã lưu {OUT}")
    json.dump({"before": before, "after": after, "use_new": ok}, open(OUT / "compare.json", "w", encoding="utf-8"),
              ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
