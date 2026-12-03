"""Kiểm tra nhanh trước khi push lên main: trang chủ không lỗi JS và bản đồ có nền + ghim.

    python scripts/smoke_test.py                      # http://localhost:5229
    python scripts/smoke_test.py https://restndine.onrender.com

Cần: pip install playwright && playwright install chromium. Thoát mã 1 nếu hỏng.
"""
import sys

from playwright.sync_api import sync_playwright

sys.stdout.reconfigure(encoding="utf-8")  # console Windows mặc định cp1258, không in được tiếng Việt
url = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:5229/"
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1400, "height": 900})
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.goto(url, wait_until="networkidle", timeout=150_000)
    page.wait_for_timeout(2000)
    tiles = page.locator(".leaflet-tile-loaded").count()
    markers = page.locator(".leaflet-marker-icon").count()
    browser.close()

print(f"lỗi JS: {len(errors)}, ô bản đồ: {tiles}, ghim/cụm: {markers}")
for e in errors:
    print("  ", e)
sys.exit(0 if not errors and tiles and markers else 1)
