using System.Globalization;
using System.Security.Claims;
using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using DACS.Repositories;
using DACS.Services;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace DACS.Controllers
{
    /// <summary>Dữ liệu chủ quán gửi từ app khi thêm/sửa địa điểm (multipart/form-data).</summary>
    public class OwnerPlaceForm
    {
        public string? Name { get; set; }
        public string? Address { get; set; }
        public string? Description { get; set; }
        // Nhận dạng chuỗi và tự đọc theo dấu chấm thập phân, không phụ thuộc ngôn ngữ của máy chủ
        public string? Latitude { get; set; }
        public string? Longitude { get; set; }
        public string? PriceRange { get; set; }
        public string? PhoneNumber { get; set; }
        public string? OpeningHours { get; set; }
        public string? Website { get; set; }
        public int? StarRating { get; set; }
        public string? Amenities { get; set; }
        public int[]? CategoryIds { get; set; }
        public IFormFile? Image { get; set; }
    }

    /// <summary>
    /// API cho chủ quán trên app mobile: quán của tôi, thêm/sửa/xoá, ảnh album, banner VNPay, hộp thư.
    /// Cùng quy tắc với các trang web trong <see cref="PlaceController"/>.
    /// </summary>
    [ApiController]
    [Route("api/owner")]
    // Nêu rõ scheme vì [Authorize(Roles)] không dùng policy mặc định (JWT + cookie) của ứng dụng
    [Authorize(AuthenticationSchemes = JwtBearerDefaults.AuthenticationScheme + ",Identity.Application", Roles = "Owner,Admin")]
    public class OwnerApiController : ControllerBase
    {
        private readonly ApplicationDbContext _context;
        private readonly IPlaceRepository _repo;
        private readonly BannerPaymentService _bannerPayments;

        public OwnerApiController(ApplicationDbContext context, IPlaceRepository repo, BannerPaymentService bannerPayments)
        {
            _context = context;
            _repo = repo;
            _bannerPayments = bannerPayments;
        }

        private string UserId => User.FindFirstValue(ClaimTypes.NameIdentifier) ?? string.Empty;

        private IActionResult Fail(int status, string message) =>
            StatusCode(status, new { success = false, message });

        /// <summary>Địa điểm mà người gọi được quản lý (chủ địa điểm hoặc Admin), kèm danh mục và album.</summary>
        private async Task<Place?> FindManagedAsync(int id)
        {
            var place = await _context.Places
                .Include(p => p.Categories)
                .Include(p => p.Images)
                .FirstOrDefaultAsync(p => p.Id == id);
            return place != null && PlaceAccess.CanManage(place, User) ? place : null;
        }

        private static object ToDto(Place p, int commentCount = 0, double? averageRating = null, int unreadMessages = 0) => new
        {
            p.Id,
            p.Name,
            p.Address,
            p.Latitude,
            p.Longitude,
            p.Description,
            p.ImageUrl,
            p.PhoneNumber,
            p.PriceRange,
            p.BannerUrl,
            BannerStatus = (int)p.BannerStatus,
            p.IsApproved,
            p.StarRating,
            p.Amenities,
            p.OpeningHours,
            p.Website,
            p.OwnerId,
            Categories = p.Categories.Select(c => new { c.Id, c.Name, c.Slug, c.Icon }).ToList(),
            Images = p.Images.OrderBy(i => i.Id).Select(i => new { i.Id, i.ImageUrl }).ToList(),
            commentCount,
            averageRating,
            unreadMessages
        };

        // GET: /api/owner/places
        [HttpGet("places")]
        public async Task<IActionResult> GetMyPlaces()
        {
            var userId = UserId;
            var places = await _context.Places
                .AsNoTracking()
                .AsSplitQuery()
                .Include(p => p.Categories)
                .Include(p => p.Images)
                .Where(p => p.OwnerId == userId)
                .OrderByDescending(p => p.Id)
                .ToListAsync();
            var ids = places.Select(p => p.Id).ToList();

            var ratings = await _context.PlaceComments
                .Where(c => ids.Contains(c.PlaceId))
                .GroupBy(c => c.PlaceId)
                .Select(g => new { PlaceId = g.Key, Count = g.Count(), Average = g.Average(c => (double)c.Rating) })
                .ToDictionaryAsync(x => x.PlaceId);
            var unread = await _context.ChatMessages
                .Where(m => ids.Contains(m.PlaceId) && m.ReceiverId == userId && !m.IsRead)
                .GroupBy(m => m.PlaceId)
                .Select(g => new { PlaceId = g.Key, Count = g.Count() })
                .ToDictionaryAsync(x => x.PlaceId, x => x.Count);

            return Ok(places.Select(p => ToDto(
                p,
                ratings.TryGetValue(p.Id, out var r) ? r.Count : 0,
                ratings.TryGetValue(p.Id, out var r2) ? Math.Round(r2.Average, 1) : null,
                unread.GetValueOrDefault(p.Id))));
        }

        /// <summary>Kiểm tra và chép dữ liệu từ form vào địa điểm; trả về thông báo lỗi nếu không hợp lệ.</summary>
        private async Task<string?> ApplyFormAsync(Place place, OwnerPlaceForm form)
        {
            var name = form.Name?.Trim();
            if (string.IsNullOrEmpty(name)) return "Vui lòng nhập tên địa điểm.";
            if (name.Length > 200) return "Tên địa điểm quá dài (tối đa 200 ký tự).";

            if (!double.TryParse(form.Latitude, NumberStyles.Float, CultureInfo.InvariantCulture, out var lat) ||
                !double.TryParse(form.Longitude, NumberStyles.Float, CultureInfo.InvariantCulture, out var lng) ||
                lat is < -90 or > 90 || lng is < -180 or > 180 || (lat == 0 && lng == 0))
                return "Vui lòng chọn vị trí của địa điểm trên bản đồ.";

            if (form.StarRating is < 1 or > 5) return "Hạng sao phải từ 1 đến 5.";

            var categoryIds = form.CategoryIds ?? [];
            var categories = await _context.PlaceCategories.Where(c => categoryIds.Contains(c.Id)).ToListAsync();
            if (categories.Count == 0) return "Vui lòng chọn ít nhất một loại địa điểm.";

            if (form.Image is { Length: > 0 } && await ImageUpload.ValidateAsync(form.Image) is string imageError)
                return imageError;

            static string? Clean(string? s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();

            place.Name = name;
            place.Address = Clean(form.Address);
            place.Description = Clean(form.Description);
            place.Latitude = lat;
            place.Longitude = lng;
            place.PriceRange = Clean(form.PriceRange);
            place.PhoneNumber = Clean(form.PhoneNumber);
            place.OpeningHours = Clean(form.OpeningHours);
            place.Website = Clean(form.Website);
            place.StarRating = form.StarRating;
            place.Amenities = Clean(form.Amenities);

            place.Categories.Clear();
            foreach (var c in categories) place.Categories.Add(c);
            return null;
        }

        // POST: /api/owner/places
        [HttpPost("places")]
        public async Task<IActionResult> Create([FromForm] OwnerPlaceForm form)
        {
            var place = new Place
            {
                OwnerId = UserId,
                // Giống trang web: địa điểm của chủ quán phải chờ Admin duyệt mới hiện công khai
                IsApproved = User.IsInRole("Admin")
            };
            if (await ApplyFormAsync(place, form) is string error) return Fail(400, error);

            if (form.Image is { Length: > 0 })
                place.ImageUrl = await ImageUpload.SaveAsync(form.Image, "places");

            await _repo.AddAsync(place);
            return Ok(new
            {
                success = true,
                message = place.IsApproved ? "Đã thêm địa điểm." : "Đã gửi địa điểm, đang chờ Admin duyệt.",
                place = ToDto(place)
            });
        }

        // PUT: /api/owner/places/5
        [HttpPut("places/{id:int}")]
        public async Task<IActionResult> Update(int id, [FromForm] OwnerPlaceForm form)
        {
            var place = await FindManagedAsync(id);
            if (place == null) return Fail(404, "Không tìm thấy địa điểm.");
            if (await ApplyFormAsync(place, form) is string error) return Fail(400, error);

            if (form.Image is { Length: > 0 })
            {
                var old = place.ImageUrl;
                place.ImageUrl = await ImageUpload.SaveAsync(form.Image, "places");
                ImageUpload.TryDelete(old);
            }

            await _repo.UpdateAsync(place);
            return Ok(new { success = true, message = "Đã cập nhật địa điểm.", place = ToDto(place) });
        }

        // DELETE: /api/owner/places/5
        [HttpDelete("places/{id:int}")]
        public async Task<IActionResult> Delete(int id)
        {
            var place = await FindManagedAsync(id);
            if (place == null) return Fail(404, "Không tìm thấy địa điểm.");

            var files = place.Images.Select(i => i.ImageUrl).Append(place.ImageUrl).Append(place.BannerUrl).ToList();
            try
            {
                await _repo.DeleteAsync(id);
            }
            catch (DbUpdateException)
            {
                // Bình luận, ảnh, tin nhắn, giao dịch banner đều xoá theo (cascade); lỗi ở đây thường do
                // dữ liệu đang bị khoá bởi thao tác khác
                return Fail(409, "Chưa xoá được địa điểm lúc này, vui lòng thử lại sau.");
            }
            foreach (var url in files) ImageUpload.TryDelete(url);
            return Ok(new { success = true, message = "Đã xoá địa điểm." });
        }

        // POST: /api/owner/places/5/images
        [HttpPost("places/{id:int}/images")]
        public async Task<IActionResult> AddImage(int id, IFormFile? image)
        {
            var place = await FindManagedAsync(id);
            if (place == null) return Fail(404, "Không tìm thấy địa điểm.");
            if (await ImageUpload.ValidateAsync(image) is string imageError) return Fail(400, imageError);

            var img = new PlaceImage { PlaceId = id, ImageUrl = await ImageUpload.SaveAsync(image!, "places") };
            _context.PlaceImages.Add(img);
            await _context.SaveChangesAsync();
            return Ok(new { success = true, image = new { img.Id, img.ImageUrl } });
        }

        // DELETE: /api/owner/places/5/images/12
        [HttpDelete("places/{id:int}/images/{imageId:int}")]
        public async Task<IActionResult> DeleteImage(int id, int imageId)
        {
            var place = await FindManagedAsync(id);
            var img = place?.Images.FirstOrDefault(i => i.Id == imageId);
            if (img == null) return Fail(404, "Không tìm thấy ảnh.");

            _context.PlaceImages.Remove(img);
            await _context.SaveChangesAsync();
            ImageUpload.TryDelete(img.ImageUrl);
            return Ok(new { success = true });
        }

        // POST: /api/owner/places/5/banner/checkout
        // Trả về URL thanh toán VNPay; app mở bằng trình duyệt. Ảnh chỉ gắn vào địa điểm sau khi thanh toán thành công.
        [HttpPost("places/{id:int}/banner/checkout")]
        public async Task<IActionResult> BannerCheckout(int id, IFormFile? bannerImage)
        {
            var place = await FindManagedAsync(id);
            if (place == null) return Fail(404, "Không tìm thấy địa điểm.");
            if (!place.IsApproved) return Fail(400, "Địa điểm cần được Admin duyệt trước khi mua banner.");
            if (!BannerPaymentService.CanRequestBanner(place))
                return Fail(400, "Địa điểm này đang có banner hoặc yêu cầu banner chờ duyệt.");
            if (await ImageUpload.ValidateAsync(bannerImage) is string imageError) return Fail(400, imageError);

            var pendingBannerUrl = await ImageUpload.SaveAsync(bannerImage!, "banners");
            var paymentUrl = await _bannerPayments.CreateCheckoutAsync(HttpContext, id, UserId, pendingBannerUrl);
            return Ok(new { success = true, paymentUrl, amount = BannerPaymentService.BannerPriceVnd });
        }

        // DELETE: /api/owner/places/5/banner
        [HttpDelete("places/{id:int}/banner")]
        public async Task<IActionResult> DeleteBanner(int id)
        {
            var place = await FindManagedAsync(id);
            if (place == null) return Fail(404, "Không tìm thấy địa điểm.");

            place.BannerUrl = null;
            place.PaymentProofUrl = null;
            place.BannerStatus = BannerStatus.None;
            await _repo.UpdateAsync(place);
            return Ok(new { success = true, message = "Đã xoá banner quảng cáo." });
        }

        // GET: /api/owner/conversations
        // Hộp thư: mọi cuộc trò chuyện của khách với các quán của tôi, mới nhất trước.
        [HttpGet("conversations")]
        public async Task<IActionResult> GetConversations()
        {
            var userId = UserId;
            var messages = await _context.ChatMessages
                .AsNoTracking()
                .Where(m => m.Place!.OwnerId == userId && (m.SenderId == userId || m.ReceiverId == userId))
                .Select(m => new
                {
                    m.PlaceId,
                    PlaceName = m.Place!.Name,
                    PlaceImageUrl = m.Place.ImageUrl,
                    m.SenderId,
                    m.ReceiverId,
                    m.Content,
                    m.SentAt,
                    m.IsRead
                })
                .ToListAsync();

            var customerIds = messages.Select(m => m.SenderId == userId ? m.ReceiverId : m.SenderId).Distinct().ToList();
            var customers = await _context.Users.AsNoTracking()
                .Where(u => customerIds.Contains(u.Id))
                .ToDictionaryAsync(u => u.Id);

            var conversations = messages
                .GroupBy(m => (m.PlaceId, CustomerId: m.SenderId == userId ? m.ReceiverId : m.SenderId))
                .Select(g =>
                {
                    var last = g.OrderByDescending(m => m.SentAt).First();
                    return new
                    {
                        placeId = g.Key.PlaceId,
                        placeName = last.PlaceName,
                        placeImageUrl = last.PlaceImageUrl,
                        customerId = g.Key.CustomerId,
                        customerName = UserDisplay.Name(customers.GetValueOrDefault(g.Key.CustomerId), "Khách hàng"),
                        lastMessage = last.Content,
                        lastMessageMine = last.SenderId == userId,
                        lastMessageAt = DateTime.SpecifyKind(last.SentAt, DateTimeKind.Utc),
                        unreadCount = g.Count(m => m.ReceiverId == userId && !m.IsRead)
                    };
                })
                .OrderByDescending(c => c.lastMessageAt)
                .ToList();

            return Ok(new { success = true, conversations });
        }
    }
}
