#!/usr/bin/env bash
# Thử 1 tiến trình (phân loại trên GPU) + 1 tiến trình (phân loại trên CPU) chạy cùng lúc trong 8 phút,
# đếm số nơi xong. Dừng sớm nếu driver NVIDIA ghi lỗi (nvlddmkm). Kết quả: eval/bench_parallel.txt, eval/bench_gpu3.csv
cd "$(dirname "$0")"
export PYTHONIOENCODING=utf-8
PY=.venv/Scripts/python
DUR=480
ids() { $PY -c "import json;print(','.join(map(str,json.load(open('eval/bench_sets.json'))['$1'])))"; }
nv_errors() { powershell -NoProfile -Command "(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='nvlddmkm'; StartTime=[datetime]'$START'} -ErrorAction SilentlyContinue | Measure-Object).Count"; }

START=$(date '+%Y-%m-%d %H:%M:%S')
echo "time,temp_c,mem_mib,util_pct" > eval/bench_gpu3.csv
AI_SUMMARY_DEVICE=cuda $PY batch_analyze.py --summarize --places "$(ids G)" --force > eval/bench_hyb_gpu.log 2>&1 &
P1=$!
AI_SUMMARY_DEVICE=cpu $PY batch_analyze.py --summarize --places "$(ids H)" --force > eval/bench_hyb_cpu.log 2>&1 &
P2=$!
t0=$(date +%s); stop=""
while [ $(( $(date +%s) - t0 )) -lt $DUR ]; do
  echo "$(date +%H:%M:%S),$(nvidia-smi --query-gpu=temperature.gpu,memory.used,utilization.gpu --format=csv,noheader,nounits | tr -d ' ')" >> eval/bench_gpu3.csv
  if [ $(( ($(date +%s) - t0) % 30 )) -lt 5 ] && [ "$(nv_errors)" != "0" ]; then stop="lỗi driver NVIDIA"; break; fi
  sleep 5
done
kill $P1 $P2 2>/dev/null; wait $P1 $P2 2>/dev/null
t=$(( $(date +%s) - t0 ))
count() { grep -cE "· (llm|llm-retry|llm-repaired|extractive|insufficient) ·" "$1"; }
g=$(count eval/bench_hyb_gpu.log); c=$(count eval/bench_hyb_cpu.log)
echo "GPU+CPU · ${t}s · GPU xong $g nơi, CPU xong $c nơi · tổng $((g + c)) · $(awk "BEGIN{printf \"%.1f\", $t/($g+$c)}") giây/nơi · lỗi driver $(nv_errors) ${stop:+· DỪNG SỚM: $stop}" | tee -a eval/bench_parallel.txt
awk -F, 'NR>1 {n++; t+=$2; if($2>mt)mt=$2; if($3>mm)mm=$3; u+=$4} END{printf "nhiệt tb %.0f max %d | VRAM max %d MiB | GPU dùng tb %.0f%%\n",t/n,mt,mm,u/n}' eval/bench_gpu3.csv | tee -a eval/bench_parallel.txt
