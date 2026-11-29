"""So mô hình đang dùng và mô hình huấn luyện tiếp (cả hai đã hiệu chỉnh) trên tập test nhóm vui chơi, theo từng loại.
  python eval_leisure.py                                    (models/review-cls)
  AI_MODEL_DIR=models/review-cls-v2 python eval_leisure.py
"""
import sys

import numpy as np
from sklearn.metrics import f1_score

from analyze import Analyzer
from common import MODEL_DIR, connect
from train_review_model import load_rows

cur = connect().cursor()
cur.execute("SELECT PlacesId, CategoriesId FROM PlaceCategoryAssignments WHERE CategoriesId IN (4,5,6)")
cat = dict(cur.fetchall())
test = load_rows()["test"]
groups = {"Giải trí": 4, "Mua sắm": 5, "Bar & pub": 6}
an = Analyzer()
leis = [r for r in test if r["place"] in cat]
pred = an.probs([r["text"] for r in leis]).argmax(1)
y = np.array([r["label"] for r in leis])
print(MODEL_DIR.name, f"vui chơi n={len(leis)} macro-F1 {f1_score(y, pred, average='macro'):.4f}")
for name, c in groups.items():
    m = np.array([cat[r["place"]] == c for r in leis])
    print(f"  {name}: n={m.sum()} macro-F1 {f1_score(y[m], pred[m], average='macro', labels=[0, 1, 2], zero_division=0):.4f}")
sys.stdout.flush()
