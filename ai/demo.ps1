# Chạy TOÀN BỘ RestNDine trên laptop: SQL Server (CSDL RestNDine) + web (cổng 5229) + AI, mở ra Internet qua ngrok
# với tên miền cố định. Thay cho Render + Supabase (Supabase gói miễn phí chỉ có 500 MB).
# Chạy: powershell -ExecutionPolicy Bypass -File ai\demo.ps1   (Ctrl+C để tắt tất cả)
# App điện thoại: build với --dart-define=API_BASE=https://<DOMAIN>
# Lần đầu trên máy mới: winget install ngrok.ngrok; ngrok config add-authtoken <token trong dashboard ngrok>
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$domain = 'hacksaw-backup-humid.ngrok-free.dev'   # tên miền tĩnh miễn phí của tài khoản ngrok
$port = 5229

$ngrok = (Get-Command ngrok -ErrorAction SilentlyContinue).Source
if (-not $ngrok) { $ngrok = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\ngrok.exe' }   # cửa sổ mở trước khi cài
if (-not (Test-Path $ngrok)) { throw 'Chưa cài ngrok: winget install ngrok.ngrok (rồi mở cửa sổ PowerShell mới)' }

# Web chạy Production (không lộ trang lỗi chi tiết, Swagger), đọc khoá bí mật từ User Secrets (Program.cs),
# dữ liệu từ SQL Server trên máy, tin header X-Forwarded-* của ngrok để biết người dùng vào bằng https
$env:ASPNETCORE_ENVIRONMENT = 'Production'
$env:Database__Provider = 'SqlServer'
$env:ConnectionStrings__LocalSqlServer = 'Server=.\SQLEXPRESS;Database=RestNDine;Trusted_Connection=True;TrustServerCertificate=True;MultipleActiveResultSets=True'
$env:ReverseProxy__Enabled = 'true'
$env:AllowSampleAccounts = 'true'
$webLog = Join-Path $env:TEMP 'restndine_web.log'
$ngrokLog = Join-Path $env:TEMP 'restndine_ngrok.log'
Remove-Item $ngrokLog -ErrorAction SilentlyContinue

# Chạy bản publish như trên Render: "dotnet run" ở Production không phục vụ đúng file tĩnh (bản nén rỗng,
# thiếu DACS.styles.css). App_Data (ảnh, cache ảnh, email thử) nối về thư mục dự án bằng junction để không mất
# khi publish lại. Ảnh chủ quán tải lên nằm trong bin\site\wwwroot\images (publish không xoá file lạ).
$site = Join-Path $root 'bin\site'
Write-Host 'Đang publish web (khoảng 1 phút)...'
dotnet publish (Join-Path $root 'DACS.csproj') -c Release -o $site /p:UseAppHost=false --nologo -v q
if ($LASTEXITCODE -ne 0) { throw 'Publish lỗi, xem thông báo ở trên' }
if (-not (Test-Path (Join-Path $site 'App_Data'))) {
    cmd /c mklink /J (Join-Path $site 'App_Data') (Join-Path $root 'App_Data') | Out-Null
}
$web = Start-Process dotnet -WorkingDirectory $site -WindowStyle Hidden -PassThru -RedirectStandardOutput $webLog `
    -ArgumentList 'DACS.dll', '--urls', "http://127.0.0.1:$port"
$tunnel = $null
try {
    $ok = $false
    for ($i = 0; $i -lt 120 -and -not $ok -and -not $web.HasExited; $i++) {
        Start-Sleep -Seconds 2
        try { Invoke-WebRequest "http://127.0.0.1:$port/api/places/categories" -UseBasicParsing -TimeoutSec 5 | Out-Null; $ok = $true } catch { }
    }
    if (-not $ok) { throw "Web không lên được. Xem $webLog" }

    $tunnel = Start-Process $ngrok -WindowStyle Hidden -PassThru `
        -ArgumentList 'http', "$port", "--url=https://$domain", '--log', "`"$ngrokLog`""
    $up = $false
    for ($i = 0; $i -lt 30 -and -not $up; $i++) {
        Start-Sleep -Milliseconds 500
        if ($tunnel.HasExited) { break }
        try { $up = @((Invoke-RestMethod http://127.0.0.1:4040/api/tunnels).tunnels).Count -gt 0 } catch { }
    }
    if (-not $up) { throw "ngrok không mở được tunnel (chưa add-authtoken, hoặc đang chạy ngrok ở cửa sổ khác?). Xem $ngrokLog" }

    Write-Host ''
    Write-Host "RestNDine đang chạy tại https://$domain" -ForegroundColor Green
    Write-Host "  Log web: $webLog"
    Write-Host ''

    & (Join-Path $here 'start_ai.ps1')   # chạy tới khi Ctrl+C
} finally {
    if ($tunnel) { Stop-Process -Id $tunnel.Id -ErrorAction SilentlyContinue }
    Stop-Process -Id $web.Id -ErrorAction SilentlyContinue
}
