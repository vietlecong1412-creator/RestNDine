using System.Security.Claims;
using DACS.Data;
using DACS.Models;
using DACS.Repositories;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace DACS.Controllers
{
    /// <summary>Địa điểm đã lưu của người dùng (nút "Lưu" kiểu Google Maps). Danh sách mặc định "Yêu thích".</summary>
    [ApiController]
    [Authorize]
    [Route("api/saved")]
    public class SavedApiController : ControllerBase
    {
        private const string DefaultList = "Yêu thích";
        private readonly ApplicationDbContext _context;
        private readonly IPlaceRepository _repo;

        public SavedApiController(ApplicationDbContext context, IPlaceRepository repo)
        {
            _context = context;
            _repo = repo;
        }

        private string? UserId => User.FindFirstValue(ClaimTypes.NameIdentifier);

        private static string ListName(string? list) =>
            string.IsNullOrWhiteSpace(list) ? DefaultList : list.Trim()[..Math.Min(list.Trim().Length, 50)];

        // GET /api/saved?list=Yêu thích — bỏ trống list để lấy mọi danh sách
        [HttpGet]
        public async Task<IActionResult> GetSaved([FromQuery] string? list)
        {
            var userId = UserId;
            if (userId == null) return Unauthorized();

            var query = _context.SavedPlaces.AsNoTracking().Where(s => s.UserId == userId);
            if (!string.IsNullOrWhiteSpace(list)) query = query.Where(s => s.ListName == list);
            var saved = await query.OrderByDescending(s => s.CreatedAt)
                .Select(s => new { s.PlaceId, s.ListName, s.CreatedAt })
                .ToListAsync();

            // Thông tin nơi lấy từ cache danh sách (đã có điểm, giá, ảnh nhỏ)
            var places = (await _repo.GetApprovedListAsync()).ToDictionary(p => p.Id);
            var items = saved
                .Where(s => places.ContainsKey(s.PlaceId))
                .Select(s => new { s.ListName, s.CreatedAt, Place = places[s.PlaceId] })
                .ToList();

            var lists = saved.GroupBy(s => s.ListName).Select(g => new { Name = g.Key, Count = g.Count() }).ToList();
            return Ok(new { lists, items });
        }

        // POST /api/saved/5?list=Muốn đến
        [HttpPost("{placeId:int}")]
        public async Task<IActionResult> Save(int placeId, [FromQuery] string? list)
        {
            var userId = UserId;
            if (userId == null) return Unauthorized();
            if (!await _context.Places.AnyAsync(p => p.Id == placeId && p.IsApproved))
                return NotFound(new { success = false, message = "Không tìm thấy địa điểm." });

            var name = ListName(list);
            if (!await _context.SavedPlaces.AnyAsync(s => s.UserId == userId && s.PlaceId == placeId && s.ListName == name))
            {
                _context.SavedPlaces.Add(new SavedPlace { UserId = userId, PlaceId = placeId, ListName = name, CreatedAt = DateTime.UtcNow });
                try
                {
                    await _context.SaveChangesAsync();
                }
                catch (DbUpdateException ex) when (Helpers.DbErrors.IsUniqueViolation(ex))
                {
                    // Bấm hai lần cùng lúc: bản ghi đã có, coi như thành công
                }
            }
            return Ok(new { success = true, saved = true, list = name });
        }

        // DELETE /api/saved/5?list=Muốn đến — bỏ trống list để bỏ lưu khỏi mọi danh sách
        [HttpDelete("{placeId:int}")]
        public async Task<IActionResult> Unsave(int placeId, [FromQuery] string? list)
        {
            var userId = UserId;
            if (userId == null) return Unauthorized();

            var query = _context.SavedPlaces.Where(s => s.UserId == userId && s.PlaceId == placeId);
            if (!string.IsNullOrWhiteSpace(list)) query = query.Where(s => s.ListName == list);
            await query.ExecuteDeleteAsync();

            var stillSaved = await _context.SavedPlaces.AnyAsync(s => s.UserId == userId && s.PlaceId == placeId);
            return Ok(new { success = true, saved = stillSaved });
        }
    }
}
