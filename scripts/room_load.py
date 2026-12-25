"""Đo tải phòng chọn quán cho cả nhóm: nhiều phòng chạy cùng lúc, mỗi người một kết nối SignalR thật.

    python scripts/room_load.py [http://localhost:5229] [số phòng, tối đa 20 mỗi phút] [số người mỗi phòng]

Người dùng gửi nhu cầu trống nên không gọi AI: bài này đo web, CSDL và cập nhật tức thì.
Các phòng thử tự hết hạn sau 24 giờ. Cần: pip install httpx websockets
"""
import asyncio, json, statistics, sys, time
import httpx, websockets

BASE = (sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5229").rstrip("/")
ROOMS = int(sys.argv[2]) if len(sys.argv) > 2 else 20
PEOPLE = int(sys.argv[3]) if len(sys.argv) > 3 else 5
times, errors, wrong = {}, [], []


async def call(c, name, method, path, token=None, body=None):
    t = time.perf_counter()
    r = await c.request(method, BASE + "/api/rooms" + path, json=body, headers={"X-Room-Token": token} if token else {})
    times.setdefault(name, []).append((time.perf_counter() - t) * 1000)
    if r.status_code != 200:
        errors.append((name, r.status_code, r.text[:120]))
    return r.json()


async def listen(code, token, joined, heard):
    """Ghi lại thời điểm nhận từng tin "changed" (giao thức JSON của SignalR, tin cách nhau bằng ký tự 0x1e)."""
    async with websockets.connect(BASE.replace("http", "ws", 1) + "/roomHub") as ws:
        await ws.send('{"protocol":"json","version":1}\x1e')
        await ws.recv()
        await ws.send(json.dumps({"type": 1, "invocationId": "1", "target": "Join", "arguments": [code, token]}) + "\x1e")
        async for raw in ws:
            for m in filter(None, raw.split("\x1e")):
                m = json.loads(m)
                if m["type"] == 3:
                    joined.set()
                elif m.get("target") == "changed":
                    heard.append(time.perf_counter())


async def room(c, i):
    host = await call(c, "tạo phòng", "POST", "", body={"title": f"[đo tải] {i}", "name": "N0"})
    code, tokens = host["code"], [host["token"]]
    others = await asyncio.gather(*[call(c, "vào phòng", "POST", f"/{code}/join", body={"name": f"N{k}"}) for k in range(1, PEOPLE)])
    tokens += [o["token"] for o in others]
    joined, heard = [asyncio.Event() for _ in tokens], [[] for _ in tokens]
    tasks = [asyncio.create_task(listen(code, t, j, h)) for t, j, h in zip(tokens, joined, heard)]
    await asyncio.wait_for(asyncio.gather(*[j.wait() for j in joined]), 20)
    await asyncio.gather(*[call(c, "gửi nhu cầu", "PUT", f"/{code}/need", t,
                                {"text": "", "transport": "motorbike", "lat": 10.77 + k * .004, "lng": 106.69}) for k, t in enumerate(tokens)])
    s = await call(c, "tìm quán", "POST", f"/{code}/suggest", tokens[0])
    pick = s["picks"][i % len(s["picks"])]["place"]["placeId"]
    await asyncio.sleep(.5)
    for h in heard:
        h.clear()
    t = time.perf_counter()
    await call(c, "bỏ phiếu", "POST", f"/{code}/vote", tokens[1], {"placeId": pick, "round": s["round"]})
    await asyncio.sleep(2)
    times.setdefault("người khác nhận tin", []).extend((h[0] - t) * 1000 for h in heard if h)
    if not all(heard):
        errors.append(("nhận tin", code, f"{sum(not h for h in heard)} người không nhận được"))
    # Tất cả bỏ phiếu cùng lúc: không được mất phiếu nào
    await asyncio.gather(*[call(c, "bỏ phiếu", "POST", f"/{code}/vote", x, {"placeId": pick, "round": s["round"]}) for x in tokens])
    end = await call(c, "chốt quán", "POST", f"/{code}/close", tokens[0], {"round": s["round"]})
    votes = next(p["votes"] for p in end["picks"] if p["place"]["placeId"] == pick)
    if votes != PEOPLE or end["chosenPlaceId"] != pick:
        wrong.append((code, votes))
    for x in tasks:
        x.cancel()


async def main():
    async with httpx.AsyncClient(timeout=60, limits=httpx.Limits(max_connections=200)) as c:
        t = time.perf_counter()
        for r in await asyncio.gather(*[room(c, i) for i in range(ROOMS)], return_exceptions=True):
            if isinstance(r, BaseException):
                errors.append(("phòng hỏng", type(r).__name__, str(r)[:120]))
        print(f"{ROOMS} phòng x {PEOPLE} người, {time.perf_counter() - t:.1f} s")
    print(f"{'thao tác':<22}{'số lần':>7}{'trung vị':>10}{'p95':>8}{'max':>8}  (ms)")
    for k, v in times.items():
        v.sort()
        print(f"{k:<22}{len(v):>7}{statistics.median(v):>10.0f}{v[int(.95 * (len(v) - 1))]:>8.0f}{v[-1]:>8.0f}")
    print("lỗi:", len(errors), errors[:5], "| phòng sai số phiếu:", len(wrong), wrong[:5])
    sys.exit(bool(errors or wrong))


asyncio.run(main())
