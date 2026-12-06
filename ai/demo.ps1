# Bật AI trên máy + Cloudflare Tunnel để bản web trên Render dùng được trợ lý AI.
# Chạy: powershell -ExecutionPolicy Bypass -File ai\demo.ps1   (Ctrl+C để tắt cả hai)
# In ra Ai__ServiceUrl và Ai__Key để dán vào Environment của dịch vụ trên Render.
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

# Khoá bí mật dùng lại giữa các lần chạy (ai/.ai_key, không đưa lên git)
$keyFile = Join-Path $here '.ai_key'
if (-not (Test-Path $keyFile)) {
    $bytes = New-Object byte[] 24
    (New-Object Security.Cryptography.RNGCryptoServiceProvider).GetBytes($bytes)
    -join ($bytes | ForEach-Object { $_.ToString('x2') }) | Set-Content $keyFile -NoNewline
}
$env:AI_KEY = (Get-Content $keyFile -Raw).Trim()

$cloudflared = (Get-Command cloudflared -ErrorAction SilentlyContinue).Source
if (-not $cloudflared) { $cloudflared = Join-Path ${env:ProgramFiles(x86)} 'cloudflared\cloudflared.exe' }
if (-not (Test-Path $cloudflared)) { throw 'Chưa cài cloudflared: winget install --id Cloudflare.cloudflared' }

# Tunnel tạm (trycloudflare.com): không cần tài khoản, nhưng mỗi lần chạy ra URL mới
$log = Join-Path $env:TEMP 'restndine_tunnel.log'
Remove-Item $log -ErrorAction SilentlyContinue
$tunnel = Start-Process $cloudflared -WindowStyle Hidden -PassThru `
    -ArgumentList 'tunnel', '--no-autoupdate', '--url', 'http://127.0.0.1:8008', '--logfile', "`"$log`""
try {
    $url = $null
    for ($i = 0; $i -lt 60 -and -not $url; $i++) {
        Start-Sleep -Milliseconds 500
        if (Test-Path $log) {
            $m = Select-String -Path $log -Pattern 'https://[a-z0-9-]+\.trycloudflare\.com' | Select-Object -First 1
            if ($m) { $url = $m.Matches[0].Value }
        }
    }
    if (-not $url) { throw "Không lấy được URL tunnel, xem $log" }

    Write-Host ''
    Write-Host 'Dán 2 biến này vào Render > Environment rồi Save (Render tự khởi động lại web):' -ForegroundColor Green
    Write-Host "  Ai__ServiceUrl = $url"
    Write-Host "  Ai__Key        = $env:AI_KEY"
    Write-Host ''

    & (Join-Path $here 'start_ai.ps1')
} finally {
    Stop-Process -Id $tunnel.Id -ErrorAction SilentlyContinue
}
