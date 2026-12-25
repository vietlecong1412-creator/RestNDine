using DACS.Helpers;

namespace DACS.Services
{
    /// <summary>Nhu cầu của một người sau khi tách từ câu nói. ByAi = false: dịch vụ AI tắt, dùng luật dự phòng.</summary>
    public record RoomNeed(string Query, List<string> Types, int? MaxPrice, bool OpenNow, bool ByAi);
    /// <param name="Fit">Mức khớp so với nơi khớp nhất trong toàn bộ dữ liệu; null khi so theo từ khoá (Score đã là 0–1).</param>
    public record RoomHit(int Id, double Score, string? Reason, bool? Matched, double? Fit = null);

    /// <summary>Hai việc phòng nhóm cần tới AI; tách giao diện để test không phải bật mô hình.</summary>
    public interface IRoomAi
    {
        /// <summary>null khi AI không trả lời được.</summary>
        Task<RoomNeed?> UnderstandAsync(string text, CancellationToken ct = default);
        /// <summary>null khi AI không trả lời được.</summary>
        Task<List<RoomHit>?> SearchAsync(string query, IReadOnlyCollection<int> allowed, CancellationToken ct = default);
    }

    public class RoomAi : IRoomAi
    {
        private readonly IHttpClientFactory _http;
        private readonly ILogger<RoomAi> _log;
        private readonly string _url;

        public RoomAi(IHttpClientFactory http, IConfiguration config, ILogger<RoomAi> log)
        {
            _http = http;
            _log = log;
            _url = (config.GetValue("Ai:ServiceUrl", "http://127.0.0.1:8008") ?? "").TrimEnd('/');
        }

        private record Intent(string Query, List<string> Types, int? Max_price, bool Open_now);
        private record HitList(List<RoomHit> Results);

        public async Task<RoomNeed?> UnderstandAsync(string text, CancellationToken ct = default)
        {
            var i = await PostAsync<Intent>("/chat/understand", new { messages = new[] { new { role = "user", text } } }, ct);
            if (i == null) return null;
            return new RoomNeed(i.Query, i.Types.Concat(AskQuery.PlaceTypes(text)).Distinct().ToList(),
                i.Max_price is > 0 ? i.Max_price : AskQuery.MaxPriceVnd(text), i.Open_now, true);
        }

        public async Task<List<RoomHit>?> SearchAsync(string query, IReadOnlyCollection<int> allowed, CancellationToken ct = default) =>
            (await PostAsync<HitList>("/search", new { q = query, allowed, k = 100 }, ct))?.Results;

        private async Task<T?> PostAsync<T>(string path, object body, CancellationToken ct) where T : class
        {
            if (_url.Length == 0) return null;
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(30));
            try
            {
                using var res = await _http.CreateClient("ai").PostAsJsonAsync(_url + path, body, cts.Token);
                if (res.IsSuccessStatusCode) return await res.Content.ReadFromJsonAsync<T>(cts.Token);
                _log.LogWarning("Phòng nhóm: AI trả {Status} cho {Path}, dùng cách dự phòng", (int)res.StatusCode, path);
            }
            catch (Exception e) when (!ct.IsCancellationRequested && e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
            {
                if (ct.IsCancellationRequested) throw;
                _log.LogInformation("Phòng nhóm: AI chưa chạy ({Path}), dùng cách dự phòng", path);
            }
            return null;
        }
    }
}
