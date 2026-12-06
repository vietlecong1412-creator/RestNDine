"""Dịch vụ AI chạy trên máy: phân tích lại một địa điểm khi có bình luận mới.

Backend (Services/ReviewAnalysisWorker.cs) gọi POST /analyze/place/{id} sau khi người dùng gửi bình luận.
Bộ phân loại chạy trên CPU theo mặc định (đặt AI_DEVICE=cuda để dùng GPU) để nhường GPU cho Qwen trong Ollama.

  .venv\\Scripts\\python -m uvicorn service:app --host 127.0.0.1 --port 8008
"""
import asyncio
import hmac
import os
import time

import httpx
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse

from analyze import Analyzer
from common import LLM_MODEL, OLLAMA_URL
from pipeline import classify, open_db, summarize_place
from summarize import summarize

app = FastAPI(title="RestNDine AI")
# Mở ra ngoài qua tunnel (ngrok / Cloudflare, cho bản trên Render): yêu cầu qua tunnel luôn có header
# X-Forwarded-For (Cloudflare thêm Cf-Connecting-IP) và phải kèm X-Ai-Key = AI_KEY.
# Web chạy trên máy gọi thẳng 127.0.0.1 nên không có các header này, không cần khoá.
AI_KEY = os.environ.get("AI_KEY", "")


def _from_tunnel(request: Request) -> bool:
    return "x-forwarded-for" in request.headers or "cf-connecting-ip" in request.headers


@app.middleware("http")
async def require_key_from_tunnel(request: Request, call_next):
    if _from_tunnel(request) and not (
            AI_KEY and hmac.compare_digest(request.headers.get("x-ai-key", ""), AI_KEY)):
        return JSONResponse({"detail": "Thiếu hoặc sai X-Ai-Key"}, status_code=401)
    return await call_next(request)


_lock = asyncio.Lock()  # mỗi lúc một việc: tránh hai lượt cùng giành CPU/GPU
_state = {}


def searcher():
    # Nạp chậm: lần hỏi đầu mất vài giây nạp bộ mã hoá; chưa dựng chỉ mục (search.py build) thì báo lỗi
    if "search" not in _state:
        from search import Encoder, Searcher
        _state["search"] = Searcher(Encoder())
    return _state["search"]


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
async def analyze_place(place_id: int, request: Request):
    # Phân tích đọc/ghi CSDL trên máy (SQL Server). Bản trên Render dùng Supabase nên gọi qua tunnel chỉ ghi đè
    # nhầm dữ liệu máy và chiếm GPU giữa buổi demo: chỉ nhận yêu cầu gọi thẳng trên máy.
    if _from_tunnel(request):
        raise HTTPException(403, "Phân tích bình luận chỉ chạy cho web trên máy (CSDL SQL Server cục bộ)")
    async with _lock:
        try:
            return await asyncio.to_thread(_run, place_id)
        except TypeError as e:  # không tìm thấy nơi
            raise HTTPException(404, str(e)) from e


@app.get("/search")
async def search(q: str, k: int = 30):
    """Nơi gần nghĩa với câu hỏi nhất, kèm điểm cộng AI sát câu hỏi nhất làm lý do (ai/search.py)."""
    q = q.strip()[:300]
    if not q:
        raise HTTPException(400, "Thiếu câu hỏi")
    try:
        s = await asyncio.to_thread(searcher)
    except FileNotFoundError as e:
        raise HTTPException(503, "Chưa dựng chỉ mục tìm kiếm: chạy python search.py build") from e
    return {"results": await asyncio.to_thread(s.search, q, None, max(1, min(k, 50)))}
