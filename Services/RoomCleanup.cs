namespace DACS.Services
{
    /// <summary>Mỗi giờ xoá phòng hết hạn, để lời hứa "tự xoá sau 24 giờ" đúng cả khi không ai tạo phòng mới.</summary>
    public class RoomCleanup(IServiceScopeFactory scopes, ILogger<RoomCleanup> log) : BackgroundService
    {
        protected override async Task ExecuteAsync(CancellationToken ct)
        {
            using var timer = new PeriodicTimer(TimeSpan.FromHours(1));
            while (await timer.WaitForNextTickAsync(ct))
            {
                try
                {
                    using var scope = scopes.CreateScope();
                    await scope.ServiceProvider.GetRequiredService<RoomService>().DeleteExpiredAsync();
                }
                catch (Exception e) { log.LogWarning(e, "Chưa xoá được phòng hết hạn, giờ sau thử lại"); }
            }
        }
    }
}
