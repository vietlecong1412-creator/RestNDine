#!/usr/bin/env bash
# Lô tóm tắt qua đêm: 1 tiến trình (phân loại trên GPU) + 1 tiến trình (phân loại trên CPU), mỗi tiến trình nửa danh sách.
# - Driver NVIDIA ghi lỗi (nvlddmkm) -> dừng ngay tiến trình CPU, chỉ còn tiến trình GPU (không hỏi lại).
# - Tiến trình GPU xong phần mình -> một lượt GPU nữa làm nốt nơi còn thiếu (phần CPU bỏ dở, nơi Qwen không trả lời).
# - Giữ máy không ngủ trong lúc chạy; ghi nhiệt độ / bộ nhớ GPU mỗi phút.
#   bash run_overnight.sh      -> logs/overnight_<thời gian>/
cd "$(dirname "$0")"
export PYTHONIOENCODING=utf-8
PY=.venv/Scripts/python
DIR=logs/overnight_$(date +%Y%m%d_%H%M)
mkdir -p "$DIR"
LOG=$DIR/main.log
START=$(date '+%Y-%m-%d %H:%M:%S')
say() { echo "$(date +%H:%M:%S) $*" | tee -a "$LOG"; }
nv_errors() { powershell -NoProfile -Command "(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='nvlddmkm'; StartTime=[datetime]'$START'} -ErrorAction SilentlyContinue | Measure-Object).Count"; }
remaining() { $PY -c "from pipeline import open_db, places_to_summarize; print(len(places_to_summarize(open_db().cursor())))" 2>/dev/null | tail -1; }

# giữ máy không ngủ (ES_CONTINUOUS | ES_SYSTEM_REQUIRED) cho tới khi script này kết thúc
powershell -NoProfile -Command "Add-Type -Name P -Namespace W -MemberDefinition '[DllImport(\"kernel32.dll\")] public static extern uint SetThreadExecutionState(uint f);'; [W.P]::SetThreadExecutionState([uint32]2147483649) | Out-Null; while (Get-Process -Id $$ -ErrorAction SilentlyContinue) { Start-Sleep 30 }" &
AWAKE=$!

say "bắt đầu · còn $(remaining) nơi cần tóm tắt"
$PY batch_analyze.py --classify >> "$DIR/classify.log" 2>&1   # bình luận chưa phân loại (nếu có)

echo "time,temp_c,mem_mib,util_pct,mode" > "$DIR/gpu.csv"
AI_SUMMARY_DEVICE=cuda $PY batch_analyze.py --summarize --shard 0/2 --pause 3 > "$DIR/gpu_proc.log" 2>&1 &
PG=$!
AI_SUMMARY_DEVICE=cpu $PY batch_analyze.py --summarize --shard 1/2 --pause 3 > "$DIR/cpu_proc.log" 2>&1 &
PC=$!
MODE="gpu+cpu"
say "chạy $MODE (GPU pid $PG, CPU pid $PC)"

tick=0
while kill -0 $PG 2>/dev/null; do
  sleep 30; tick=$((tick + 1))
  if [ "$MODE" = "gpu+cpu" ]; then
    e=$(nv_errors)
    if [ "$e" != "0" ]; then
      kill $PC 2>/dev/null; wait $PC 2>/dev/null
      MODE="gpu"
      say "driver NVIDIA ghi $e lỗi -> đã dừng tiến trình CPU, chỉ chạy GPU"
    elif ! kill -0 $PC 2>/dev/null; then
      MODE="gpu"; say "tiến trình CPU đã xong phần của nó"
    fi
  fi
  if [ $((tick % 2)) -eq 0 ]; then
    echo "$(date +%H:%M:%S),$(nvidia-smi --query-gpu=temperature.gpu,memory.used,utilization.gpu --format=csv,noheader,nounits | tr -d ' '),$MODE" >> "$DIR/gpu.csv"
  fi
done
say "tiến trình GPU xong phần mình"
if kill -0 $PC 2>/dev/null; then
  say "chờ tiến trình CPU làm xong phần mình"
  while kill -0 $PC 2>/dev/null; do
    sleep 30
    if [ "$(nv_errors)" != "0" ]; then kill $PC 2>/dev/null; say "driver NVIDIA ghi lỗi -> dừng tiến trình CPU"; break; fi
  done
fi

# lượt cuối chỉ dùng GPU: nơi còn thiếu (phần CPU bỏ dở, nơi Qwen không trả lời)
for pass in 1 2; do
  r=$(remaining)
  [ "$r" = "0" ] && break
  say "lượt GPU làm nốt $r nơi (lần $pass)"
  AI_SUMMARY_DEVICE=cuda $PY batch_analyze.py --summarize --pause 3 > "$DIR/gpu_finish_$pass.log" 2>&1
done

say "XONG · còn $(remaining) nơi chưa có tóm tắt · lỗi driver NVIDIA trong lúc chạy: $(nv_errors)"
awk -F, 'NR>1 {n++; t+=$2; if($2>mt)mt=$2; if($3>mm)mm=$3} END{if(n) printf "nhiệt tb %.0f max %d | VRAM max %d MiB\n",t/n,mt,mm}' "$DIR/gpu.csv" | tee -a "$LOG"
grep -h "xong:" "$DIR"/*_proc.log "$DIR"/gpu_finish_*.log 2>/dev/null | tee -a "$LOG"
kill $AWAKE 2>/dev/null
