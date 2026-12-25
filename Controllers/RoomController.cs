using DACS.Hubs;
using DACS.Services;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.AspNetCore.SignalR;

namespace DACS.Controllers
{
    /// <summary>
    /// Phòng chọn quán cho cả nhóm. Khách không cần tài khoản: vào phòng thì nhận mã riêng, các lượt sau gửi kèm ở
    /// header X-Room-Token. Mã nằm ở header (không phải cookie) nên trang khác không giả yêu cầu được.
    /// </summary>
    [Route("api/rooms")]
    [ApiController]
    [RoomErrors]
    public class RoomController(RoomService rooms, IHubContext<RoomHub> hub) : ControllerBase
    {
        public record CreateRequest(string? Title, string? Name);
        public record JoinRequest(string? Name);
        public record NeedRequest(string? Text, string? Transport, double? Lat, double? Lng);
        public record VoteRequest(int PlaceId, int Round);
        public record CloseRequest(int Round);

        private string? Token => Request.Headers["X-Room-Token"];
        private Task ChangedAsync(string code) => hub.Clients.Group(RoomHub.Group(code)).SendAsync("changed");

        [HttpPost]
        [EnableRateLimiting("rooms")]
        public async Task<IActionResult> Create(CreateRequest r)
        {
            var (code, token) = await rooms.CreateAsync(r.Title, r.Name);
            return Ok(new { code, token });
        }

        [HttpPost("{code}/join")]
        public async Task<IActionResult> Join(string code, JoinRequest r)
        {
            var token = await rooms.JoinAsync(code, r.Name);
            await ChangedAsync(code);
            return Ok(new { code, token });
        }

        [HttpGet("{code}")]
        public async Task<RoomView> Get(string code) => await rooms.ViewAsync(code, Token);

        [HttpPut("{code}/need")]
        public async Task<RoomView> Need(string code, NeedRequest r)
        {
            await rooms.SetNeedAsync(code, Token, r.Text, r.Transport, r.Lat, r.Lng, HttpContext.RequestAborted);
            return await DoneAsync(code);
        }

        [HttpPost("{code}/suggest")]
        public async Task<RoomView> Suggest(string code)
        {
            await rooms.SuggestAsync(code, Token, HttpContext.RequestAborted);
            return await DoneAsync(code);
        }

        [HttpPost("{code}/vote")]
        public async Task<RoomView> Vote(string code, VoteRequest r)
        {
            await rooms.VoteAsync(code, Token, r.PlaceId, r.Round);
            return await DoneAsync(code);
        }

        [HttpPost("{code}/close")]
        public async Task<RoomView> Close(string code, CloseRequest r)
        {
            await rooms.CloseAsync(code, Token, r.Round);
            return await DoneAsync(code);
        }

        private async Task<RoomView> DoneAsync(string code)
        {
            await ChangedAsync(code);
            // Trả bản mới đọc lại từ CSDL (ExecuteUpdate không cập nhật đối tượng đang theo dõi)
            HttpContext.RequestServices.GetRequiredService<Data.ApplicationDbContext>().ChangeTracker.Clear();
            return await rooms.ViewAsync(code, Token);
        }

        private sealed class RoomErrorsAttribute : ExceptionFilterAttribute
        {
            public override void OnException(ExceptionContext context)
            {
                if (context.Exception is RoomException e)
                    context.Result = new ObjectResult(new { success = false, message = e.Message }) { StatusCode = e.Status };
            }
        }
    }
}
