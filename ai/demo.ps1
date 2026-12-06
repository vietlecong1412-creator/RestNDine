# Bật AI trên máy + ngrok (tên miền cố định) để bản web trên Render dùng được trợ lý AI.
# Chạy: powershell -ExecutionPolicy Bypass -File ai\demo.ps1   (Ctrl+C để tắt cả hai)
# Render > Environment chỉ cần đặt một lần: Ai__ServiceUrl = https://<DOMAIN> và Ai__Key (in ra bên dưới).
# Lần đầu trên máy mới: winget install ngrok.ngrok; ngrok config add-authtoken <token trong dashboard ngrok>
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$domain = 'hacksaw-backup-humid.ngrok-free.dev'   # tên miền tĩnh miễn phí của tài khoản ngrok

# Khoá bí mật dùng lại giữa các lần chạy (ai/.ai_key, không đưa lên git)
$keyFile = Join-Path $here '.ai_key'
if (-not (Test-Path $keyFile)) {
    $bytes = New-Object byte[] 24
    (New-Object Security.Cryptography.RNGCryptoServiceProvider).GetBytes($bytes)
    -join ($bytes | ForEach-Object { $_.ToString('x2') }) | Set-Content $keyFile -NoNewline
}
$env:AI_KEY = (Get-Content $keyFile -Raw).Trim()

$ngrok = (Get-Command ngrok -ErrorAction SilentlyContinue).Source
if (-not $ngrok) { $ngrok = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\ngrok.exe' }   # cửa sổ mở trước khi cài
if (-not (Test-Path $ngrok)) { throw 'Chưa cài ngrok: winget install ngrok.ngrok (rồi mở cửa sổ PowerShell mới)' }

$log = Join-Path $env:TEMP 'restndine_ngrok.log'
Remove-Item $log -ErrorAction SilentlyContinue
$tunnel = Start-Process $ngrok -WindowStyle Hidden -PassThru `
    -ArgumentList 'http', '8008', "--url=https://$domain", '--log', "`"$log`""
try {
    # ngrok báo tunnel đã mở qua API cục bộ cổng 4040
    $up = $false
    for ($i = 0; $i -lt 30 -and -not $up; $i++) {
        Start-Sleep -Milliseconds 500
        if ($tunnel.HasExited) { break }
        try { $up = @((Invoke-RestMethod http://127.0.0.1:4040/api/tunnels).tunnels).Count -gt 0 } catch { }
    }
    if (-not $up) { throw "ngrok không mở được tunnel (chưa add-authtoken, hoặc đang chạy ngrok ở cửa sổ khác?). Xem $log" }

    Write-Host ''
    Write-Host 'Tunnel đã mở. Render > Environment (chỉ cần đặt một lần):' -ForegroundColor Green
    Write-Host "  Ai__ServiceUrl = https://$domain"
    Write-Host "  Ai__Key        = $env:AI_KEY"
    Write-Host ''

    & (Join-Path $here 'start_ai.ps1')
} finally {
    Stop-Process -Id $tunnel.Id -ErrorAction SilentlyContinue
}
