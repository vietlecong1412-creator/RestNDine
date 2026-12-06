using System.Security.Cryptography;
using DACS.Data;
using DACS.Models;
using DACS.Repositories;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;

namespace DACS.Helpers
{
    /// <summary>
    /// Link chia sẻ danh sách đã lưu: token = (UserId, tên danh sách) ký bằng Data Protection,
    /// nên không cần bảng riêng và không đoán được danh sách của người khác.
    /// shortcut: không thu hồi được từng link; cần thu hồi thì lưu token vào bảng riêng.
    /// </summary>
    public static class SharedList
    {
        private const string Purpose = "RestNDine.SavedListShare.v1";

        public record View(string Name, string Owner, List<PlaceListItemDto> Places);

        public static string Token(IDataProtectionProvider dp, string userId, string list) =>
            dp.CreateProtector(Purpose).Protect(userId + "\n" + list);

        public static async Task<View?> LoadAsync(string token, IDataProtectionProvider dp, ApplicationDbContext db,
            IPlaceRepository repo, UserManager<IdentityUser> users)
        {
            string raw;
            try { raw = dp.CreateProtector(Purpose).Unprotect(token); }
            catch (CryptographicException) { return null; }
            var cut = raw.IndexOf('\n');
            if (cut <= 0) return null;
            string userId = raw[..cut], list = raw[(cut + 1)..];

            var user = await users.FindByIdAsync(userId);
            if (user == null) return null;
            var ids = await db.SavedPlaces.AsNoTracking()
                .Where(s => s.UserId == userId && s.ListName == list)
                .OrderByDescending(s => s.CreatedAt)
                .Select(s => s.PlaceId)
                .ToListAsync();
            var places = (await repo.GetApprovedListAsync()).ToDictionary(p => p.Id);
            var now = DateTime.UtcNow;
            return new View(list, UserDisplay.Name(user),
                ids.Where(places.ContainsKey).Select(id => places[id].WithStatus(now)).ToList());
        }
    }
}
