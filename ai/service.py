"""Dịch vụ AI chạy trên máy: phân tích lại một địa điểm khi có bình luận mới.

Backend (Services/ReviewAnalysisWorker.cs) gọi POST /analyze/place/{id} sau khi người dùng gửi bình luận.
Bộ phân loại chạy trên CPU theo mặc định (đặt AI_DEVICE=cuda để dùng GPU) để nhường GPU cho Qwen trong Ollama.

  .venv\\Scripts\\python -m uvicorn service:app --host 127.0.0.1 --port 8008
"""
import asyncio
import os
import time

import httpx
from fastapi import FastAPI, HTTPException

from analyze import Analyzer
from common import LLM_MODEL, OLLAMA_URL
from pipeline import classify, open_db, summarize_place
from summarize import summarize

app = FastAPI(title="RestNDine AI")
_lock = asyncio.Lock()  # mỗi lúc một việc: tránh hai lượt cùng giành CPU/GPU
_state = {}


def analyzer():
    if "an" not in _state:
        _state["an"] = Analyzer(os.environ.get("AI_DEVICE", "cpu"))
    return _state["an"]


@app.on_event("startup")
async def warm():
    await asyncio.to_thread(analyzer)
    # Nạp sẵn Qwen lên GPU (yêu cầu không có prompt chỉ nạp mô hình): bình luận đầu tiên sau khi bật
    # không phải chờ vài phút nạp từ ổ đĩa. Ollama chưa chạy thì bỏ qua.
    try:
        async with httpx.AsyncClient(timeout=300) as c:
            await c.post(f"{OLLAMA_URL}/api/generate", json={"model": LLM_MODEL, "keep_alive": "30m"})
    except httpx.HTTPError:
        pass


@app.get("/health")
async def health():
    try:
        async with httpx.AsyncClient(timeout=3) as c:
            tags = (await c.get(f"{OLLAMA_URL}/api/tags")).json().get("models", [])
        llm = any(m.get("name", "").startswith(LLM_MODEL) for m in tags)
    except httpx.HTTPError:
        llm = False
    return {"ok": True, "classifier": analyzer().device, "llm": LLM_MODEL if llm else None}


def _run(place_id):
    t0 = time.time()
    cn = open_db()
    try:
        n = classify(analyzer(), cn, [place_id], log=lambda m: None)
        name, how = summarize_place(cn, place_id, summarize, analyzer())
    finally:
        cn.close()
    return {"placeId": place_id, "name": name, "classified": n, "summary": how, "seconds": round(time.time() - t0, 1)}


@app.post("/analyze/place/{place_id}")
async def analyze_place(place_id: int):
    async with _lock:
        try:
            return await asyncio.to_thread(_run, place_id)
        except TypeError as e:  # không tìm thấy nơi
            raise HTTPException(404, str(e)) from e
