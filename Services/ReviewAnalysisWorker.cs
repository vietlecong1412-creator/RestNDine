using System.Threading.Channels;
using DACS.Repositories;

namespace DACS.Services
{
    /// <summary>Hàng đợi địa điểm cần phân tích lại AI (có bình luận mới).</summary>
    public interface IReviewAnalysisQueue
    {
        void Enqueue(int placeId);
    }

    /// <summary>
    /// Chạy nền: lấy từng địa điểm trong hàng đợi, gọi dịch vụ AI trên máy (ai/service.py, mặc định
    /// http://127.0.0.1:8008) để chấm bình luận mới và viết lại tóm tắt; dịch vụ ghi thẳng vào CSDL.
    /// Dịch vụ tắt hoặc lỗi thì bỏ qua: giao diện vẫn hiện bản phân tích đã lưu.
    /// Tắt hẳn bằng cấu hình Ai:ServiceUrl = "".
    /// </summary>
    public class ReviewAnalysisWorker : BackgroundService, IReviewAnalysisQueue
    {
        private readonly Channel<int> _queue = Channel.CreateBounded<int>(
            new BoundedChannelOptions(500) { FullMode = BoundedChannelFullMode.DropOldest, SingleReader = true });
        private readonly HashSet<int> _pending = new();
        private readonly IHttpClientFactory _http;
        private readonly IServiceScopeFactory _scopes;
        private readonly ILogger<ReviewAnalysisWorker> _logger;
        private readonly string? _serviceUrl;

        public ReviewAnalysisWorker(IHttpClientFactory http, IServiceScopeFactory scopes, IConfiguration config,
            ILogger<ReviewAnalysisWorker> logger)
        {
            _http = http;
            _scopes = scopes;
            _logger = logger;
            _serviceUrl = config.GetValue("Ai:ServiceUrl", "http://127.0.0.1:8008")?.TrimEnd('/');
        }

        public void Enqueue(int placeId)
        {
            if (string.IsNullOrEmpty(_serviceUrl)) return;
            // Nhiều bình luận cùng nơi trong lúc chờ chỉ cần phân tích một lần
            lock (_pending)
            {
                if (!_pending.Add(placeId)) return;
            }
            _queue.Writer.TryWrite(placeId);
        }

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            await foreach (var placeId in _queue.Reader.ReadAllAsync(stoppingToken))
            {
                lock (_pending) _pending.Remove(placeId);
                try
                {
                    var client = _http.CreateClient("ai");
                    using var res = await client.PostAsync($"{_serviceUrl}/analyze/place/{placeId}", null, stoppingToken);
                    if (res.IsSuccessStatusCode)
                    {
                        using var scope = _scopes.CreateScope();
                        scope.ServiceProvider.GetRequiredService<IPlaceRepository>().InvalidatePlaceCaches();
                        _logger.LogInformation("Đã phân tích AI lại địa điểm {PlaceId}", placeId);
                    }
                    else
                    {
                        _logger.LogWarning("Dịch vụ AI trả {Status} cho địa điểm {PlaceId}", (int)res.StatusCode, placeId);
                    }
                }
                catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException && !stoppingToken.IsCancellationRequested)
                {
                    _logger.LogInformation("Dịch vụ AI chưa chạy, bỏ qua địa điểm {PlaceId} (giữ bản phân tích đã lưu)", placeId);
                }
            }
        }
    }
}
