# Khởi động AI của RestNDine trên máy: Ollama (Qwen3.5-4B) + dịch vụ phân tích (cổng 8008).
# Chạy: powershell -ExecutionPolicy Bypass -File ai\start_ai.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

# Ollama thường tự chạy nền sau khi cài; chưa chạy thì bật
try { Invoke-RestMethod http://localhost:11434/api/tags -TimeoutSec 3 | Out-Null }
catch { Start-Process ollama -ArgumentList 'serve' -WindowStyle Hidden; Start-Sleep -Seconds 3 }

Push-Location $here
try {
    & "$here\.venv\Scripts\python.exe" -m uvicorn service:app --host 127.0.0.1 --port 8008
} finally {
    Pop-Location
}
