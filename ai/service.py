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
    from search import INDEX, Encoder, Searcher
    mtime = INDEX.stat().st_mtime
    if _state.get("search_mtime") != mtime:  # dựng lại chỉ mục (search.py build) thì nạp lại, khỏi khởi động lại dịch vụ
        old = _state.get("search")
        _state["search"] = Searcher(old.enc if old else Encoder())
        _state["search_mtime"] = mtime
    return _state["search"]


def analyzer():
    if "an" not in _state:
        _state["an"] = Analyzer(os.environ.get("AI_DEVICE", "cpu"))
    return _state["an"]


@app.on_event("startup")
async def warm():
    await asyncio.to_thread(analyzer)
    # Nạp sẵn chỉ mục tìm kiếm: không thì câu tìm đầu tiên sau khi bật chờ hơn 10 giây
    try:
        await asyncio.to_thread(searcher)
    except OSError:
        pass  # chưa dựng chỉ mục hoặc máy đang thiếu bộ nhớ: câu tìm đầu tiên sẽ nạp lại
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


@app.post("/search")
async def search_in(request: Request):
    """Nơi gần nghĩa với câu hỏi nhất trong [allowed] (id nơi trong bán kính phương tiện, web lọc sẵn),
    kèm điểm cộng AI sát câu hỏi nhất làm lý do (ai/search.py)."""
    body = await request.json()
    q = str(body.get("q", "")).strip()[:300]
    allowed = {int(i) for i in body.get("allowed") or []}
    if not q:
        raise HTTPException(400, "Thiếu câu hỏi")
    try:
        s = await asyncio.to_thread(searcher)
    except FileNotFoundError as e:
        raise HTTPException(503, "Chưa dựng chỉ mục tìm kiếm: chạy python search.py build") from e
    k = max(1, min(int(body.get("k", 40)), 100))
    return {"results": await asyncio.to_thread(s.search, q, allowed, k), "specific": s.specific(q)}


# Trợ lý chat (ai/assistant.py): Qwen hiểu câu hỏi, web chọn quán, Qwen viết lời tư vấn
@app.post("/chat/understand")
async def chat_understand(request: Request):
    import assistant
    body = await request.json()
    try:
        return await asyncio.to_thread(assistant.understand, body.get("messages") or [], body.get("profile"))
    except (httpx.HTTPError, ValueError) as e:
        raise HTTPException(503, f"Qwen chưa trả lời được: {e}") from e


@app.post("/chat/reply")
async def chat_reply(request: Request):
    import assistant
    body = await request.json()
    try:
        text = await asyncio.to_thread(assistant.reply, body.get("messages") or [], body.get("picks") or [],
                                       str(body.get("note") or ""), body.get("radius"))
    except (httpx.HTTPError, ValueError) as e:
        raise HTTPException(503, f"Qwen chưa trả lời được: {e}") from e
    return {"text": text}
