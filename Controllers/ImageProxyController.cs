using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text;
using DACS.Helpers;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Caching.Memory;

namespace DACS.Controllers
{
    /// <summary>
    /// Bộ đệm ảnh Google: GET /img?u=&lt;link googleusercontent&gt;.
    /// Có trong App_Data/imgcache thì trả từ ổ cứng; chưa có thì tải từ Google đúng một lần, lưu lại rồi trả.
    /// Google từ chối (429/403/404) thì trả 404 để giao diện hiện ảnh minh hoạ, và nhớ lỗi vài phút
    /// để không gọi lại dồn dập.
    /// </summary>
    [ApiExplorerSettings(IgnoreApi = true)]
    public class ImageProxyController : Controller
    {
        private const long MaxBytes = 8 * 1024 * 1024;
        private static readonly TimeSpan BrowserCache = TimeSpan.FromDays(30);
        private static readonly TimeSpan FailureMemory = TimeSpan.FromMinutes(10);

        // Tối đa 8 lượt tải song song tới Google; cùng một ảnh đang tải thì các request sau chờ chung
        private static readonly SemaphoreSlim Downloads = new(8);
        private static readonly ConcurrentDictionary<string, Lazy<Task<string?>>> InFlight = new();

        private readonly IHttpClientFactory _http;
        private readonly IMemoryCache _cache;
        private readonly ILogger<ImageProxyController> _log;
        private readonly string _dir;

        public ImageProxyController(IHttpClientFactory http, IMemoryCache cache, IWebHostEnvironment env,
            ILogger<ImageProxyController> log)
        {
            _http = http;
            _cache = cache;
            _log = log;
            _dir = System.IO.Path.Combine(env.ContentRootPath, "App_Data", "imgcache");
        }

        [HttpGet("/img")]
        public async Task<IActionResult> Get([FromQuery] string? u, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(u) || !Uri.TryCreate(u, UriKind.Absolute, out var uri) || !ImageProxy.IsAllowed(uri))
                return BadRequest();

            var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(uri.AbsoluteUri))).ToLowerInvariant();
            var existing = FindCached(key);
            if (existing != null) return Serve(existing);

            if (_cache.TryGetValue("imgfail:" + key, out _)) return NotFound();

            var lazy = InFlight.GetOrAdd(key, k => new Lazy<Task<string?>>(() => DownloadAsync(uri, k)));
            string? path;
            try
            {
                path = await lazy.Value.WaitAsync(ct);
            }
            finally
            {
                InFlight.TryRemove(key, out _);
            }
            return path == null ? NotFound() : Serve(path);
        }

        private string? FindCached(string key)
        {
            var folder = System.IO.Path.Combine(_dir, key[..2]);
            if (!Directory.Exists(folder)) return null;
            return Directory.EnumerateFiles(folder, key + ".*").FirstOrDefault();
        }

        private IActionResult Serve(string path)
        {
            var ext = System.IO.Path.GetExtension(path).ToLowerInvariant();
            var type = ext switch { ".png" => "image/png", ".webp" => "image/webp", ".gif" => "image/gif", _ => "image/jpeg" };
            Response.Headers.CacheControl = "public, max-age=" + (int)BrowserCache.TotalSeconds + ", immutable";
            return PhysicalFile(path, type, enableRangeProcessing: false);
        }

        private async Task<string?> DownloadAsync(Uri uri, string key)
        {
            await Downloads.WaitAsync();
            try
            {
                var again = FindCached(key);
                if (again != null) return again;

                var client = _http.CreateClient("img");
                var watch = System.Diagnostics.Stopwatch.StartNew();
                // Đọc trọn ảnh trong giới hạn 15 giây (Timeout của HttpClient chỉ tính tới lúc nhận xong nội dung
                // khi dùng ResponseContentRead; với ResponseHeadersRead luồng nghẽn sẽ giữ chỗ tải rất lâu)
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15));
                using var res = await client.GetAsync(uri, HttpCompletionOption.ResponseContentRead, cts.Token);
                if (!res.IsSuccessStatusCode)
                {
                    _log.LogInformation("Ảnh Google trả {Status}: {Url}", (int)res.StatusCode, uri.AbsoluteUri[..Math.Min(80, uri.AbsoluteUri.Length)]);
                    _cache.Set("imgfail:" + key, true, FailureMemory);
                    return null;
                }
                var type = res.Content.Headers.ContentType?.MediaType ?? "image/jpeg";
                if (!type.StartsWith("image/", StringComparison.OrdinalIgnoreCase)) return null;
                var bytes = await res.Content.ReadAsByteArrayAsync(cts.Token);
                if (bytes.Length == 0 || bytes.Length > MaxBytes) return null;

                var ext = type switch { "image/png" => ".png", "image/webp" => ".webp", "image/gif" => ".gif", _ => ".jpg" };
                var folder = System.IO.Path.Combine(_dir, key[..2]);
                Directory.CreateDirectory(folder);
                var final = System.IO.Path.Combine(folder, key + ext);
                var temp = final + "." + Guid.NewGuid().ToString("N")[..8] + ".tmp";
                await System.IO.File.WriteAllBytesAsync(temp, bytes);
                if (watch.ElapsedMilliseconds > 3000)
                    _log.LogInformation("Ảnh Google tải chậm {Ms} ms", watch.ElapsedMilliseconds);
                System.IO.File.Move(temp, final, overwrite: true);
                return final;
            }
            catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or IOException or InvalidDataException)
            {
                _log.LogInformation("Không tải được ảnh Google: {Message}", ex.Message);
                _cache.Set("imgfail:" + key, true, TimeSpan.FromMinutes(2));
                return null;
            }
            finally
            {
                Downloads.Release();
            }
        }
    }
}
