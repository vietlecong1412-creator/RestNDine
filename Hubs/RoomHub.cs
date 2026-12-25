using DACS.Services;
using Microsoft.AspNetCore.SignalR;

namespace DACS.Hubs
{
    /// <summary>
    /// Báo "phòng vừa đổi"; trình duyệt nhận được thì tải lại trạng thái qua API. Không gửi dữ liệu qua hub nên
    /// mất kết nối rồi nối lại chỉ cần tải một lần là đúng, không phải ghép các tin bị lỡ.
    /// </summary>
    public class RoomHub(RoomService rooms) : Hub
    {
        public static string Group(string code) => "room:" + code;

        public async Task<bool> Join(string code, string token)
        {
            if (!await rooms.IsMemberAsync(code, token)) return false;
            await Groups.AddToGroupAsync(Context.ConnectionId, Group(code));
            return true;
        }
    }
}
