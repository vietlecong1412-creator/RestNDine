using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Claims;
using System.Threading.Tasks;
using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using DACS.Repositories;
using DACS.Services;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace DACS.Controllers
{
    [ApiController]
    [Route("api/places")]
    public class PlaceApiController : ControllerBase
    {
        private readonly ApplicationDbContext _context;
        private readonly IPlaceRepository _repo;
        private readonly PlaceReviewService _reviews;
        private readonly UserManager<IdentityUser> _userManager;
        private readonly PlaceQueryService _query;
        private readonly IHttpClientFactory _http;
        private readonly string _aiUrl;

        public PlaceApiController(
            ApplicationDbContext context,
            IPlaceRepository repo,
            PlaceReviewService reviews,
            UserManager<IdentityUser> userManager,
            PlaceQueryService query,
            IHttpClientFactory http,
            IConfiguration config)
        {
            _query = query;
            _http = http;
            _aiUrl = (config.GetValue("Ai:ServiceUrl", "http://127.0.0.1:8008") ?? "").TrimEnd('/');
            _context = context;
            _repo = repo;
            _reviews = reviews;
            _userManager = userManager;
        }

        // Endpoint không có [Authorize] chỉ đọc cookie mặc định, nên phải tự đọc JWT cho client mobile
        private async Task<ClaimsPrincipal> GetCurrentUserAsync()
        {
            if (User.Identity?.IsAuthenticated == true) return User;

            var jwt = await HttpContext.AuthenticateAsync(JwtBearerDefaults.AuthenticationScheme);
            return jwt.Succeeded && jwt.Principal != null ? jwt.Principal : User;
        }

        // GET: /api/places/categories
        [HttpGet("categories")]
        public async Task<IActionResult> GetCategories()
        {
            var categories = await _context.PlaceCategories
                .AsNoTracking()
                .Select(c => new
                {
                    c.Id,
                    c.Name,
                    c.Slug,
                    c.Icon
                })
                .ToListAsync();

            return Ok(categories);
        }

        public class PlaceListQuery
        {
            public string? Search { get; set; }
            /// <summary>Thuộc một trong các loại (OR).</summary>
            public int[]? CategoryIds { get; set; }
            public bool OpenNow { get; set; }
            public double? MinRating { get; set; }
            /// <summary>Mức giá 1–4 (OR): 1 &lt;100k, 2 100–300k, 3 300–500k, 4 ≥500k.</summary>
            public int[]? PriceLevel { get; set; }
            /// <summary>Phải có đủ các tiện ích (AND), vd. "Wi-Fi miễn phí".</summary>
            public string[]? Amenities { get; set; }
            /// <summary>relevance (mặc định) | rating | reviews | distance | name</summary>
            public string? Sort { get; set; }
            /// <summary>Vị trí người dùng, để tính khoảng cách.</summary>
            public double? Lat { get; set; }
            public double? Lng { get; set; }
            public double? RadiusKm { get; set; }
            /// <summary>Khung bản đồ ("Tìm kiếm khu vực này").</summary>
            public double? MinLat { get; set; }
            public double? MaxLat { get; set; }
            public double? MinLng { get; set; }
            public double? MaxLng { get; set; }
            public int? Limit { get; set; }
            /// <summary>Giả lập thời điểm (UTC) để kiểm thử trạng thái mở cửa.</summary>
            public DateTime? Now { get; set; }
        }

        // GET: /api/places?search=pho&categoryIds=1&openNow=true&minRating=4&priceLevel=1&amenities=Wi-Fi%20miễn%20phí&sort=distance&lat=..&lng=..
        [HttpGet]
        public async Task<IActionResult> GetPlaces([FromQuery] PlaceListQuery q)
        {
            // Lọc trên danh sách đã cache trong RAM, không phải truy vấn DB mỗi lần tìm kiếm
            IEnumerable<PlaceListItemDto> query = await _repo.GetApprovedListAsync();

            if (!string.IsNullOrWhiteSpace(q.Search))
            {
                var terms = VnText.Fold(q.Search).Split(' ', StringSplitOptions.RemoveEmptyEntries);
                // Nơi khớp tên/loại xếp trước nơi chỉ khớp địa chỉ/mô tả ("pho" không để "Thành phố" lấn át "Phở")
                query = query.Where(p => terms.All(t => p.SearchText.Contains(t)))
                             .OrderByDescending(p => SearchScore(p, terms));
            }
            if (q.CategoryIds is { Length: > 0 })
                query = query.Where(p => p.Categories.Any(c => q.CategoryIds.Contains(c.Id)));
            if (q.MinRating is > 0)
                query = query.Where(p => p.Rating >= q.MinRating);
            if (q.PriceLevel is { Length: > 0 })
                query = query.Where(p => p.PriceLevel.HasValue && q.PriceLevel.Contains(p.PriceLevel.Value));
            if (q.Amenities is { Length: > 0 })
                query = query.Where(p => q.Amenities.All(a => p.AmenityLabels.Contains(a)));
            if (q.MinLat.HasValue && q.MaxLat.HasValue && q.MinLng.HasValue && q.MaxLng.HasValue)
                query = query.Where(p => p.Latitude >= q.MinLat && p.Latitude <= q.MaxLat
                                      && p.Longitude >= q.MinLng && p.Longitude <= q.MaxLng);

            var utcNow = q.Now.HasValue ? DateTime.SpecifyKind(q.Now.Value, DateTimeKind.Utc) : DateTime.UtcNow;
            var hasPos = q.Lat.HasValue && q.Lng.HasValue;
            var list = new List<PlaceListItemDto>();
            foreach (var src in query)
            {
                var p = src.ForResponse();
                var status = OpeningHours.GetStatus(p.HoursJson, utcNow);
                p.OpenNow = status?.IsOpen;
                p.OpenStatus = status?.Text;
                if (hasPos) p.DistanceKm = Math.Round(PlaceMath.DistanceKm(q.Lat!.Value, q.Lng!.Value, p.Latitude, p.Longitude), 2);

                if (q.OpenNow && p.OpenNow != true) continue;
                if (q.RadiusKm.HasValue && p.DistanceKm > q.RadiusKm) continue;
                list.Add(p);
            }

            // Thứ tự gốc trong cache = banner trước, rồi hạng sao (giữ cho "relevance")
            IEnumerable<PlaceListItemDto> sorted = (q.Sort ?? "relevance").ToLowerInvariant() switch
            {
                "rating" => list.OrderByDescending(p => p.Rating ?? 0).ThenByDescending(p => p.ReviewCount),
                "reviews" => list.OrderByDescending(p => p.ReviewCount),
                "distance" when hasPos => list.OrderBy(p => p.DistanceKm),
                "name" => list.OrderBy(p => p.Name, StringComparer.Create(new System.Globalization.CultureInfo("vi-VN"), true)),
                _ => list
            };
            if (q.Limit is > 0) sorted = sorted.Take(q.Limit.Value);

            return Ok(sorted.ToList());
        }

        // GET: /api/places/5/nearby?radiusKm=1&limit=10&sameCategory=true — nơi lân cận, gần nhất trước
        [HttpGet("{id:int}/nearby")]
        public async Task<IActionResult> GetNearby(int id, [FromQuery] double radiusKm = 1, [FromQuery] int limit = 10,
            [FromQuery] bool sameCategory = false, [FromQuery] DateTime? now = null)
        {
            var places = await _repo.GetApprovedListAsync();
            var origin = places.FirstOrDefault(p => p.Id == id);
            if (origin == null) return NotFound(new { success = false, message = "Không tìm thấy địa điểm." });

            var categoryIds = origin.Categories.Select(c => c.Id).ToHashSet();
            var utcNow = now.HasValue ? DateTime.SpecifyKind(now.Value, DateTimeKind.Utc) : DateTime.UtcNow;
            radiusKm = Math.Clamp(radiusKm, 0.1, 20);

            var result = places
                .Where(p => p.Id != id && (!sameCategory || p.Categories.Any(c => categoryIds.Contains(c.Id))))
                .Select(p => (p, d: PlaceMath.DistanceKm(origin.Latitude, origin.Longitude, p.Latitude, p.Longitude)))
                .Where(x => x.d <= radiusKm)
                .OrderBy(x => x.d)
                .Take(Math.Clamp(limit, 1, 50))
                .Select(x =>
                {
                    var p = x.p.ForResponse();
                    var status = OpeningHours.GetStatus(p.HoursJson, utcNow);
                    p.OpenNow = status?.IsOpen;
                    p.OpenStatus = status?.Text;
                    p.DistanceKm = Math.Round(x.d, 2);
                    return p;
                })
                .ToList();
            return Ok(result);
        }

        /// <summary>Mỗi từ: trùng nguyên từ trong tên/loại = 3, đầu từ = 2, chỉ có ở địa chỉ/mô tả = 0.</summary>
        private static int SearchScore(PlaceListItemDto p, string[] terms)
        {
            var words = p.NameText.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            int score = 0;
            foreach (var t in terms)
            {
                if (words.Contains(t)) score += 3;
                else if (words.Any(w => w.StartsWith(t, StringComparison.Ordinal))) score += 2;
                else if (p.NameText.Contains(t)) score += 1;
            }
            return score;
        }

        // GET: /api/places/amenities?top=30 — tiện ích phổ biến nhất, làm chip lọc
        [HttpGet("amenities")]
        public async Task<IActionResult> GetAmenities([FromQuery] int top = 30)
        {
            var places = await _repo.GetApprovedListAsync();
            var result = places
                .SelectMany(p => p.AmenityLabels)
                .GroupBy(l => l, StringComparer.OrdinalIgnoreCase)
                .Select(g => new { label = g.Key, count = g.Count() })
                .OrderByDescending(x => x.count)
                .Take(Math.Clamp(top, 1, 200))
                .ToList();
            return Ok(result);
        }

        // GET: /api/places/5 — chi tiết kiểu Google Maps (không còn trả email người bình luận)
        [HttpGet("{id:int}")]
        public async Task<IActionResult> GetPlace(int id, [FromQuery] DateTime? now)
        {
            var user = await GetCurrentUserAsync();
            var userId = user.FindFirstValue(ClaimTypes.NameIdentifier);
            var utcNow = now.HasValue ? DateTime.SpecifyKind(now.Value, DateTimeKind.Utc) : (DateTime?)null;

            var detail = await _query.GetDetailAsync(id, userId, utcNow);
            if (detail == null || !PlaceAccess.CanView(detail.Value.Place, user))
                return NotFound(new { success = false, message = "Không tìm thấy địa điểm." });

            return Ok(detail.Value.Dto);
        }

        // GET: /api/places/5/reviews?sort=newest&stars=1&stars=2&q=phuc%20vu&page=2&pageSize=20
        [HttpGet("{id:int}/reviews")]
        public async Task<IActionResult> GetReviews(int id, [FromQuery] ReviewQuery filter)
        {
            var place = await _context.Places.AsNoTracking()
                .Where(p => p.Id == id)
                .Select(p => new Place { Id = p.Id, IsApproved = p.IsApproved, OwnerId = p.OwnerId })
                .FirstOrDefaultAsync();
            var user = await GetCurrentUserAsync();
            if (place == null || !PlaceAccess.CanView(place, user))
                return NotFound(new { success = false, message = "Không tìm thấy địa điểm." });

            return Ok(await _query.GetReviewsAsync(id, filter, user.FindFirstValue(ClaimTypes.NameIdentifier)));
        }

        // GET: /api/places/ask?q=lẩu yên tĩnh dưới 200k&lat=..&lng=..[&center=true]
        // center=true: lat/lng là tâm bản đồ (chưa có vị trí người dùng): vẫn lọc 15 km, ưu tiên gần, nhưng không ghi "cách bạn x km"
        // Hỏi bằng câu tự nhiên: dịch vụ AI (ai/search.py) xếp hạng theo nghĩa, ở đây lọc giá, khoảng cách,
        // quán đã đóng cửa hẳn rồi lấy 3 nơi. Trả id + lý do (điểm cộng AI sát câu hỏi nhất); client đã có danh sách quán.
        [HttpGet("ask")]
        public async Task<IActionResult> Ask(string? q, double? lat, double? lng, bool center = false)
        {
            q = q?.Trim();
            if (string.IsNullOrEmpty(q) || q.Length > 300)
                return BadRequest(new { success = false, message = "Bạn hãy gõ câu hỏi (tối đa 300 ký tự)." });
            if (string.IsNullOrEmpty(_aiUrl))
                return StatusCode(503, new { success = false, message = "Tính năng hỏi đáp đang tắt." });

            List<AskHit>? hits;
            try
            {
                var client = _http.CreateClient("ai");
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(HttpContext.RequestAborted);
                cts.CancelAfter(TimeSpan.FromSeconds(20));   // lần hỏi đầu phải nạp bộ mã hoá
                var res = await client.GetFromJsonAsync<AskResponse>(
                    $"{_aiUrl}/search?k=50&q={Uri.EscapeDataString(q)}", cts.Token);
                hits = res?.Results;
            }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
            {
                return StatusCode(503, new { success = false, message = "Trợ lý AI chưa chạy. Hãy bật ai/start_ai.ps1 rồi thử lại." });
            }
            // Câu hỏi nói rõ loại hình ("khách sạn…", "cà phê…") thì chỉ giữ nơi đúng loại, kể cả nơi AI chưa đánh dấu
            // khớp ("cà phê quanh đây": "cà phê" quá phổ biến nên AI không coi là từ có nghĩa)
            var types = AskQuery.PlaceTypes(q);
            var ids = (hits ?? new()).Select(h => h.Id).ToList();
            var info = await _context.Places.AsNoTracking()
                .Where(p => ids.Contains(p.Id) && p.IsApproved && p.BusinessStatus != BusinessStatus.PermanentlyClosed)
                .Select(p => new { p.Id, p.Latitude, p.Longitude, p.PriceMin, Slugs = p.Categories.Select(c => c.Slug).ToList() })
                .ToDictionaryAsync(p => p.Id);
            var typed = (hits ?? new()).Where(h => info.TryGetValue(h.Id, out var p) && p.Slugs.Any(types.Contains)).ToList();
            // Không thì chỉ gợi ý nơi thật sự chứa từ có nghĩa của câu hỏi; không có thì nói thật là chưa rõ, không đoán bừa
            hits = typed.Count > 0 ? typed : hits?.Where(h => h.Matched != false).ToList();
            if (hits == null || hits.Count == 0)
                return Ok(new
                {
                    success = true,
                    results = Array.Empty<object>(),
                    unclear = true,
                    message = "Mình chưa rõ bạn muốn tìm gì 🤔 Bạn nói rõ món ăn, loại quán hoặc không gian nhé, " +
                              "ví dụ “phở gần đây” hay “cà phê yên tĩnh để làm việc”.",
                });

            var maxPrice = AskQuery.MaxPriceVnd(q);
            var pool = hits
                .Where(h => info.ContainsKey(h.Id))
                .Where(h => maxPrice == null || info[h.Id].PriceMin == null || info[h.Id].PriceMin <= maxPrice)
                .Select(h => (Hit: h, Km: lat != null && lng != null && info[h.Id].Latitude != 0
                    ? PlaceMath.DistanceKm(lat.Value, lng.Value, info[h.Id].Latitude, info[h.Id].Longitude) : (double?)null))
                // Biết vị trí thì chỉ gợi ý trong bán kính 15 km (bỏ nơi thiếu toạ độ)
                .Where(x => lat == null || lng == null || x.Km <= 15)
                .ToList();
            // Biết vị trí thì nơi gần được ưu tiên (AskQuery.Rerank); lý do ghi kèm khoảng cách
            var chosen = lat == null || lng == null
                ? pool.Take(3).ToList()
                : AskQuery.Rerank(pool.Select(x => (x, x.Km!.Value, x.Hit.Score)).ToList(), best: hits[0].Score);
            var results = chosen
                .Select(x => new
                {
                    id = x.Hit.Id,
                    reason = x.Km is double km && !center
                        ? $"📍 {(km < 1 ? $"{km * 1000:0} m" : $"{km.ToString("0.#", Vi)} km")}{(x.Hit.Reason is { } r ? " · " + r : "")}"
                        : x.Hit.Reason,
                })
                .ToList();
            if (results.Count == 0)
            {
                var where = (maxPrice != null ? $" dưới {maxPrice.Value.ToString("N0", Vi)} ₫" : "") +
                            (lat != null && lng != null ? (center ? " quanh khu vực bạn đang xem trên bản đồ" : " trong 15 km quanh bạn") : "");
                return Ok(new
                {
                    success = true,
                    results,
                    maxPrice,
                    message = $"Mình hiểu bạn tìm “{q}”, nhưng chưa thấy nơi nào hợp{where}. Bạn thử nới điều kiện nhé.",
                });
            }
            return Ok(new { success = true, results, maxPrice });
        }

        private static readonly System.Globalization.CultureInfo Vi = System.Globalization.CultureInfo.GetCultureInfo("vi-VN");

        /// <summary>Matched = nơi chứa từ có nghĩa của câu hỏi (ai/search.py); null với dịch vụ AI bản cũ thì coi như khớp.</summary>
        private record AskHit(int Id, double Score, string? Reason, bool? Matched);
        private record AskResponse(List<AskHit> Results);

        // GET: /api/places/compare?a=1&b=2 — so sánh hai nơi (Helpers/PlaceCompare.cs, dùng chung với trang web)
        [HttpGet("compare")]
        public async Task<IActionResult> Compare(int a, int b)
        {
            var user = await GetCurrentUserAsync();
            var pa = await _repo.GetByIdAsync(a);
            var pb = await _repo.GetByIdAsync(b);
            if (a == b || pa == null || pb == null || !PlaceAccess.CanView(pa, user) || !PlaceAccess.CanView(pb, user))
                return NotFound(new { success = false, message = "Không tìm thấy một trong hai địa điểm." });
            return Ok(PlaceCompare.Build(pa, pb));
        }

        // GET: /api/places/5/ai-summary
        // Bản phân tích AI đã lưu (ai/batch_analyze.py hoặc dịch vụ AI ghi vào Places.AiAnalysisJson).
        // pending = có bình luận mới chưa được phân tích (dịch vụ AI đang xử lý hoặc chưa chạy).
        [HttpGet("{id}/ai-summary")]
        public async Task<IActionResult> GetAiSummary(int id)
        {
            var place = await _context.Places.AsNoTracking()
                .Where(p => p.Id == id)
                .Select(p => new Place { Id = p.Id, IsApproved = p.IsApproved, OwnerId = p.OwnerId,
                    AiAnalysisJson = p.AiAnalysisJson, AiAnalyzedAt = p.AiAnalyzedAt })
                .FirstOrDefaultAsync();
            var currentUser = await GetCurrentUserAsync();
            if (place == null || !PlaceAccess.CanView(place, currentUser))
                return NotFound(new { success = false, message = "Không tìm thấy địa điểm." });

            // Bình luận chỉ chấm sao (không có chữ) không qua bộ phân loại (ai/pipeline.py: LEN(Content) >= 2) nên không tính.
            var pending = await _context.PlaceComments.AnyAsync(c => c.PlaceId == id && c.AnalyzedAt == null
                && c.Content != null && c.Content.Length >= 2);
            return Ok(new
            {
                success = true,
                analysis = string.IsNullOrEmpty(place.AiAnalysisJson)
                    ? (System.Text.Json.JsonElement?)null
                    : System.Text.Json.JsonDocument.Parse(place.AiAnalysisJson).RootElement.Clone(),
                updatedAt = place.AiAnalyzedAt,
                pending
            });
        }

        public class AddCommentDto
        {
            public string Content { get; set; } = string.Empty;
            public int Rating { get; set; }
        }

        // POST: /api/places/5/comments
        [Authorize]
        [HttpPost("{id}/comments")]
        public async Task<IActionResult> AddComment(int id, [FromBody] AddCommentDto model)
        {
            if (string.IsNullOrWhiteSpace(model.Content))
                return BadRequest(new { success = false, message = "Nội dung bình luận không được để trống." });
            if (model.Content.Length > PlaceReviewService.MaxCommentLength)
                return BadRequest(new { success = false, message = $"Bình luận không được vượt quá {PlaceReviewService.MaxCommentLength} ký tự." });
            if (model.Rating is < 1 or > 5)
                return BadRequest(new { success = false, message = "Hãy chọn từ 1 đến 5 sao." });

            var place = await _context.Places.FindAsync(id);
            if (place == null || !PlaceAccess.CanView(place, User))
                return NotFound(new { success = false, message = "Địa điểm không tồn tại." });

            var userId = User.FindFirstValue(ClaimTypes.NameIdentifier);
            if (string.IsNullOrEmpty(userId))
                return Unauthorized(new { success = false, message = "Vui lòng đăng nhập." });

            var comment = await _reviews.AddCommentAsync(place, userId, model.Content, model.Rating);

            var user = await _userManager.FindByIdAsync(userId);

            return Ok(new
            {
                success = true,
                message = "Gửi bình luận thành công.",
                comment = new
                {
                    comment.Id,
                    comment.Content,
                    comment.Rating,
                    comment.CreatedAt,
                    comment.HelpfulCount,
                    comment.UserId,
                    UserName = UserDisplay.Name(user)
                }
            });
        }

        // POST: /api/places/comments/10/helpful
        [Authorize]
        [HttpPost("comments/{commentId}/helpful")]
        public async Task<IActionResult> VoteCommentHelpful(int commentId)
        {
            var userId = User.FindFirstValue(ClaimTypes.NameIdentifier);
            if (string.IsNullOrEmpty(userId))
                return Unauthorized(new { success = false, message = "Vui lòng đăng nhập." });

            var vote = await _reviews.VoteHelpfulAsync(commentId, userId, User);
            return vote.Status switch
            {
                HelpfulVoteStatus.NotFound => NotFound(new { success = false, message = "Không tìm thấy bình luận." }),
                HelpfulVoteStatus.AlreadyVoted => BadRequest(new { success = false, message = "Bạn đã bình chọn bình luận này rồi." }),
                _ => Ok(new { success = true, helpfulCount = vote.HelpfulCount })
            };
        }
    }
}
