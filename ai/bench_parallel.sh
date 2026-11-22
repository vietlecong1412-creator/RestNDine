#!/usr/bin/env bash
# Đo tốc độ viết tóm tắt với 1 / 2 / 3 tiến trình song song (mỗi cấu hình một nhóm 24 nơi khác nhau,
# eval/bench_sets.json). Ghi thời gian từng cấu hình + bộ nhớ / nhiệt độ GPU mỗi 5 giây.
#   bash bench_parallel.sh            -> eval/bench_parallel.txt, eval/bench_gpu.csv
cd "$(dirname "$0")"
export PYTHONIOENCODING=utf-8
PY=.venv/Scripts/python
OUT=eval/bench_parallel.txt
GPU=eval/bench_gpu.csv
: > "$OUT"
echo "time,config,temp_c,mem_mib,util_pct" > "$GPU"
CONFIG=none
( while true; do
    echo "$(date +%H:%M:%S),$(cat eval/.bench_cfg 2>/dev/null),$(nvidia-smi --query-gpu=temperature.gpu,memory.used,utilization.gpu --format=csv,noheader,nounits | tr -d ' ')" >> "$GPU"
    sleep 5
  done ) &
MON=$!

for cfg in "1 A" "2 B" "3 C"; do
  set -- $cfg; n=$1; set_name=$2
  echo "$n" > eval/.bench_cfg
  ids=$($PY -c "import json;print(','.join(map(str,json.load(open('eval/bench_sets.json'))['$set_name'])))")
  t0=$(date +%s)
  pids=()
  for k in $(seq 0 $((n - 1))); do
    $PY batch_analyze.py --summarize --places "$ids" --force --shard "$k/$n" > "eval/bench_${n}_${k}.log" 2>&1 &
    pids+=($!)
  done
  wait "${pids[@]}"
  t=$(( $(date +%s) - t0 ))
  hows=$(cat eval/bench_${n}_*.log | grep -oE "· (llm|llm-retry|llm-repaired|extractive|insufficient) ·" | sort | uniq -c | tr '\n' ' ')
  errs=$(cat eval/bench_${n}_*.log | grep -ciE "không trả lời|lỗi ở nơi|Traceback")
  echo "$n tiến trình · 24 nơi · ${t}s · $(awk "BEGIN{printf \"%.1f\", $t/24}") giây/nơi · lỗi $errs · $hows" | tee -a "$OUT"
  curl -s localhost:11434/api/ps | head -c 400 >> "$OUT"; echo >> "$OUT"
done
echo none > eval/.bench_cfg
kill $MON
echo XONG >> "$OUT"
