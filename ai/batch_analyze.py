"""Chạy phân tích hàng loạt trên CSDL (GPU).

  python batch_analyze.py --classify                 phân loại bình luận chưa phân tích
  python batch_analyze.py --classify --redo          phân loại lại toàn bộ
  python batch_analyze.py --summarize                viết tóm tắt cho nơi chưa có / có bình luận mới
  python batch_analyze.py --summarize --places 2997,1104 --force
  python batch_analyze.py --classify --summarize --limit 50
  python batch_analyze.py --summarize --pause 3        nghỉ 3 giây giữa các nơi (GPU laptop đỡ nóng)
  python batch_analyze.py --summarize --shard 0/3     chạy 3 tiến trình song song (0/3, 1/3, 2/3); Ollama cần
                                                     OLLAMA_NUM_PARALLEL >= 3 mới xử lý cùng lúc

Bước phân loại xong thì giải phóng GPU trước khi Qwen (Ollama) chạy, để vừa 6 GB.
"""
import gc
import os
import sys
import time
from collections import Counter


def opt(name, default=None):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def main():
    from pipeline import classify, open_db, places_to_summarize, summarize_place

    places = [int(x) for x in (opt("--places") or "").split(",") if x.strip()] or None
    cn = open_db()
    if "--classify" in sys.argv:
        import torch
        from analyze import Analyzer
        t0 = time.time()
        an = Analyzer()
        print(f"mô hình phân loại trên {an.device}", flush=True)
        n = classify(an, cn, places, redo="--redo" in sys.argv, log=lambda m: print(m, flush=True))
        print(f"phân loại xong {n} bình luận sau {(time.time() - t0) / 60:.1f} phút", flush=True)
        del an
        gc.collect()
        torch.cuda.empty_cache()

    if "--summarize" in sys.argv:
        from summarize import LlmUnavailable, summarize
        from analyze import Analyzer
        # mô hình phân loại chỉ gom câu cùng ý + kiểm tra chiều từng ý (vài chục câu mỗi nơi): để trên CPU,
        # GPU chỉ còn Qwen. GPU laptop từng mất kết nối nhiều lần khi torch và Ollama cùng dùng GPU.
        an = Analyzer(os.environ.get("AI_SUMMARY_DEVICE", "cpu"))
        print(f"mô hình phân loại trên {an.device}", flush=True)
        ids = places_to_summarize(cn.cursor(), places, force="--force" in sys.argv)
        limit = int(opt("--limit", 0))
        if limit:
            ids = ids[:limit]
        if opt("--shard"):  # chạy n tiến trình song song, mỗi tiến trình một phần không trùng: --shard 0/3, 1/3, 2/3
            k, n = (int(x) for x in opt("--shard").split("/"))
            ids = ids[k::n]
        print(f"viết tóm tắt cho {len(ids)} địa điểm", flush=True)
        stats, t0 = Counter(), time.time()
        down = 0
        pause = float(opt("--pause", 0))
        for i, pid in enumerate(ids, 1):
            try:
                name, how = summarize_place(cn, pid, summarize, an)
                stats[how] += 1
                down = 0
            except LlmUnavailable as e:
                # Qwen/GPU không trả lời: không ghi gì, chạy lại lệnh sau sẽ làm tiếp từ nơi chưa có tóm tắt
                down += 1
                stats["qwen không trả lời"] += 1
                print(f"  Qwen không trả lời ở nơi {pid}: {e}", flush=True)
                if down >= 3:
                    print("Dừng: Qwen không trả lời 3 lần liên tiếp (kiểm tra Ollama / GPU rồi chạy lại).", flush=True)
                    break
                time.sleep(30)
                continue
            except Exception as e:  # noqa: BLE001  một nơi lỗi không dừng cả lô
                stats["lỗi"] += 1
                print(f"  lỗi ở nơi {pid}: {e}", flush=True)
                continue
            if pause:
                time.sleep(pause)  # cho GPU laptop nghỉ giữa các nơi khi chạy qua đêm
            if i % 20 == 0 or i == len(ids) or places:
                el = time.time() - t0
                print(f"  {i}/{len(ids)} · {name[:40]} · {how} · {dict(stats)} · còn ~{el / i * (len(ids) - i) / 60:.0f} phút",
                      flush=True)
        print("xong:", dict(stats))


if __name__ == "__main__":
    main()
