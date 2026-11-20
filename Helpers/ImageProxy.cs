using System.Text.Json;

namespace DACS.Helpers
{
    /// <summary>
    /// Bọc link ảnh Google thành "/img?u=..." để ảnh đi qua bộ đệm của server (ImageProxyController):
    /// mỗi ảnh chỉ tải từ Google một lần rồi lưu ở App_Data/imgcache, tránh bị Google chặn (429)
    /// khi xem nhiều và vẫn xem được khi link Google hết hạn.
    /// </summary>
    public static class ImageProxy
    {
        public const string Path = "/img";

        /// <summary>Chỉ nhận ảnh từ máy chủ ảnh của Google (không cho dùng làm proxy tải nội dung bất kỳ).</summary>
        public static bool IsAllowed(Uri uri) =>
            uri.Scheme == Uri.UriSchemeHttps &&
            (uri.Host.Equals("googleusercontent.com", StringComparison.OrdinalIgnoreCase) ||
             uri.Host.EndsWith(".googleusercontent.com", StringComparison.OrdinalIgnoreCase)) &&
            uri.IsDefaultPort;

        public static string? Wrap(string? url)
        {
            if (string.IsNullOrWhiteSpace(url)) return url;
            if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || !IsAllowed(uri)) return url;
            return Path + "?u=" + Uri.EscapeDataString(url);
        }

        /// <summary>Mảng JSON link ảnh (PhotoUrlsJson của bình luận) -> mảng đã bọc.</summary>
        public static JsonElement? WrapJsonArray(string? json)
        {
            if (string.IsNullOrWhiteSpace(json)) return null;
            try
            {
                var urls = JsonSerializer.Deserialize<List<string>>(json);
                return urls == null ? null : JsonSerializer.SerializeToElement(urls.Select(Wrap));
            }
            catch (JsonException)
            {
                return null;
            }
        }
    }
}
