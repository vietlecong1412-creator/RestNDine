using System.Text.Json;
using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using Microsoft.EntityFrameworkCore;

namespace DACS.Services
{
    public class ReviewQuery
    {
        /// <summary>relevant (mặc định) | newest | highest | lowest</summary>
        public string? Sort { get; set; }
        /// <summary>Chỉ lấy các mức sao này, vd. stars=1&amp;stars=2.</summary>
        public int[]? Stars { get; set; }
        /// <summary>Tìm trong nội dung, không phân biệt dấu.</summary>
        public string? Q { get; set; }
        /// <summary>app | google</summary>
        public string? Source { get; set; }
        /// <summary>-1 tiêu cực, 0 trung tính, 1 tích cực (sau khi AI phân tích).</summary>
        public short? Sentiment { get; set; }
        public bool WithPhotos { get; set; }
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 20;
    }

    public record ReviewDto(
        int Id, string AuthorName, string? AuthorInfo, bool IsLocalGuide, string Source,
        int Rating, string Content, string? OriginalContent, bool IsTranslated, bool IsEdited,
        DateTime CreatedAt, int HelpfulCount, bool VotedByMe, bool IsMine,
        string? OwnerResponse, DateTime? OwnerResponseAt,
        JsonElement? Photos, JsonElement? SubRatings, JsonElement? Attributes, short? Sentiment);

    public record ReviewPage(int Total, int Page, int PageSize, bool HasMore, List<ReviewDto> Items);

    /// <summary>
    /// Truy vấn chỉ để đọc cho trang chi tiết và danh sách bình luận (API mobile, sau này cả web).
    /// Không nạp toàn bộ bình luận như <c>PlaceRepository.GetByIdAsync</c>.
    /// </summary>
    public class PlaceQueryService
    {
        private readonly ApplicationDbContext _context;

        public PlaceQueryService(ApplicationDbContext context)
        {
            _context = context;
        }

        public static JsonElement? Json(string? s)
        {
            if (string.IsNullOrWhiteSpace(s)) return null;
            try
            {
                using var doc = JsonDocument.Parse(s);
                return doc.RootElement.Clone();
            }
            catch (JsonException)
            {
                return null;
            }
        }

        // ───────────────────────── Bình luận ─────────────────────────

        public async Task<ReviewPage> GetReviewsAsync(int placeId, ReviewQuery q, string? userId)
        {
            var pageSize = Math.Clamp(q.PageSize, 1, 50);
            var page = Math.Max(q.Page, 1);

            var query = _context.PlaceComments.AsNoTracking().Where(c => c.PlaceId == placeId);

            if (q.Stars is { Length: > 0 })
                query = query.Where(c => q.Stars.Contains(c.Rating));
            if (q.Sentiment.HasValue)
                query = query.Where(c => c.Sentiment == q.Sentiment);
            if (q.WithPhotos)
                query = query.Where(c => c.PhotoUrlsJson != null && c.PhotoUrlsJson != "[]");
            switch (q.Source?.ToLowerInvariant())
            {
                case "app": query = query.Where(c => c.Source == ReviewSource.App); break;
                case "google": query = query.Where(c => c.Source == ReviewSource.Google); break;
            }
            if (!string.IsNullOrWhiteSpace(q.Q))
            {
                var term = q.Q.Trim();
                if (_context.Database.IsSqlServer())
                {
                    // Latin1_General_100_CI_AI bỏ được cả dấu â/ê/ô/đ ("nhan vien" khớp "Nhân viên");
                    // Vietnamese_100_CI_AI coi â, ê, ô là chữ riêng nên "vien" không khớp "viên"
                    query = query.Where(c => EF.Functions.Collate(c.Content, "Latin1_General_100_CI_AI").Contains(term)
                        || (c.OriginalContent != null && EF.Functions.Collate(c.OriginalContent, "Latin1_General_100_CI_AI").Contains(term)));
                }
                else
                {
                    // Bỏ dấu cả hai phía: từ khoá bằng VnText.Fold, nội dung bằng unaccent() (đ → d, giống Fold)
                    var pattern = "%" + VnText.Fold(term).Replace("%", "\\%").Replace("_", "\\_") + "%";
                    query = query.Where(c => EF.Functions.ILike(EF.Functions.Unaccent(c.Content), pattern)
                        || (c.OriginalContent != null && EF.Functions.ILike(EF.Functions.Unaccent(c.OriginalContent), pattern)));
                }
            }

            query = (q.Sort ?? "relevant").ToLowerInvariant() switch
            {
                "newest" => query.OrderByDescending(c => c.CreatedAt),
                "highest" => query.OrderByDescending(c => c.Rating).ThenByDescending(c => c.CreatedAt),
                "lowest" => query.OrderBy(c => c.Rating).ThenByDescending(c => c.CreatedAt),
                // Phù hợp nhất: theo thứ tự của Google, bình luận trong app (không có hạng) xếp theo lượt hữu ích rồi độ mới
                _ => query.OrderBy(c => c.GoogleRank == null ? 1 : 0)
                          .ThenBy(c => c.GoogleRank)
                          .ThenByDescending(c => c.HelpfulCount + c.GoogleLikes)
                          .ThenByDescending(c => c.CreatedAt)
            };

            var total = await query.CountAsync();
            var items = await ProjectAsync(query.Skip((page - 1) * pageSize).Take(pageSize), userId);
            return new ReviewPage(total, page, pageSize, page * pageSize < total, items);
        }

        private async Task<List<ReviewDto>> ProjectAsync(IQueryable<PlaceComment> query, string? userId)
        {
            var rows = await query.Select(c => new
            {
                c.Id, c.Source, c.Rating, c.Content, c.OriginalContent, c.IsTranslated, c.IsEdited, c.CreatedAt,
                c.HelpfulCount, c.GoogleLikes, c.UserId, c.AuthorInfo, c.OwnerResponse, c.OwnerResponseAt,
                c.PhotoUrlsJson, c.SubRatingsJson, c.AttributesJson, c.Sentiment,
                UserName = c.User != null ? c.User.UserName : null,
                Email = c.User != null ? c.User.Email : null
            }).ToListAsync();

            var voted = new HashSet<int>();
            if (!string.IsNullOrEmpty(userId) && rows.Count > 0)
            {
                var ids = rows.Select(r => r.Id).ToList();
                voted = (await _context.CommentHelpfulVotes
                    .Where(v => v.UserId == userId && ids.Contains(v.CommentId))
                    .Select(v => v.CommentId).ToListAsync()).ToHashSet();
            }

            return rows.Select(r => new ReviewDto(
                r.Id,
                UserDisplay.Name(new Microsoft.AspNetCore.Identity.IdentityUser { UserName = r.UserName, Email = r.Email }, "Người dùng ẩn danh"),
                r.AuthorInfo,
                r.AuthorInfo != null && r.AuthorInfo.Contains("Local Guide", StringComparison.OrdinalIgnoreCase),
                r.Source == ReviewSource.Google ? "google" : "app",
                r.Rating, r.Content, r.OriginalContent, r.IsTranslated, r.IsEdited, r.CreatedAt,
                r.HelpfulCount + r.GoogleLikes,
                voted.Contains(r.Id),
                userId != null && r.UserId == userId,
                r.OwnerResponse, r.OwnerResponseAt,
                ImageProxy.WrapJsonArray(r.PhotoUrlsJson), Json(r.SubRatingsJson), Json(r.AttributesJson), r.Sentiment)).ToList();
        }

        // ───────────────────────── Chi tiết ─────────────────────────

        /// <summary>Chi tiết địa điểm kiểu Google Maps; null nếu không có. Kiểm tra quyền xem do controller làm.</summary>
        public async Task<(Place Place, object Dto)?> GetDetailAsync(int id, string? userId, DateTime? utcNow = null)
        {
            var place = await _context.Places
                .AsNoTracking()
                .Include(p => p.Categories)
                .FirstOrDefaultAsync(p => p.Id == id);
            if (place == null) return null;

            var images = await _context.PlaceImages.AsNoTracking()
                .Where(i => i.PlaceId == id)
                .OrderBy(i => i.SortOrder).ThenBy(i => i.Id)
                .Select(i => new { i.Id, i.ImageUrl, i.ThumbUrl, i.Category, i.Width, i.Height, Source = i.Source.ToString() })
                .ToListAsync();
            images = images.Select(i => i with { ImageUrl = ImageProxy.Wrap(i.ImageUrl)!, ThumbUrl = ImageProxy.Wrap(i.ThumbUrl) }).ToList();

            var attributes = await _context.PlaceAttributes.AsNoTracking()
                .Where(a => a.PlaceId == id)
                .OrderBy(a => a.SortOrder)
                .Select(a => new { a.Group, a.Label, a.IsAvailable })
                .ToListAsync();

            // Biểu đồ sao = Google + bình luận viết trong app
            var appStars = await _context.PlaceComments.AsNoTracking()
                .Where(c => c.PlaceId == id && c.Source == ReviewSource.App)
                .GroupBy(c => c.Rating)
                .Select(g => new { Star = g.Key, Count = g.Count() })
                .ToListAsync();
            var hist = PlaceMath.ParseHistogram(place.GoogleRatingHistogramJson) ?? new int[6];
            foreach (var s in appStars.Where(s => s.Star is >= 1 and <= 5)) hist[s.Star] += s.Count;
            var (rating, reviewCount) = PlaceMath.Combined(place.GoogleRatingHistogramJson, place.GoogleRating,
                place.GoogleReviewCount, appStars.Sum(s => s.Star * s.Count), appStars.Sum(s => s.Count));

            var storedReviews = await _context.PlaceComments.CountAsync(c => c.PlaceId == id);
            var preview = await GetReviewsAsync(id, new ReviewQuery { PageSize = 20 }, userId);

            var isSaved = !string.IsNullOrEmpty(userId) &&
                await _context.SavedPlaces.AnyAsync(s => s.PlaceId == id && s.UserId == userId);

            var status = OpeningHours.GetStatus(place.HoursJson, utcNow);

            var dto = new
            {
                place.Id,
                place.Name,
                place.Address,
                place.Latitude,
                place.Longitude,
                place.Description,
                ImageUrl = ImageProxy.Wrap(place.ImageUrl),
                place.PhoneNumber,
                place.PriceRange,
                place.BannerUrl,
                BannerStatus = (int)place.BannerStatus,
                place.IsApproved,
                place.StarRating,
                place.Amenities,
                place.OpeningHours,
                place.Website,
                place.OwnerId,
                Categories = place.Categories.Select(c => new { c.Id, c.Name, c.Slug, c.Icon }).ToList(),
                Images = images,
                FallbackImage = PlaceFallbackImage.Url(place),

                // ── Kiểu Google Maps ──
                Rating = rating,
                ReviewCount = reviewCount,
                StoredReviewCount = storedReviews,
                Histogram = Enumerable.Range(1, 5).Reverse().Select(k => new { Stars = k, Count = hist[k] }).ToList(),
                place.GoogleCategory,
                BusinessStatus = (int)place.BusinessStatus,
                OpenNow = status?.IsOpen,
                OpenStatus = status?.Text,
                WeeklyHours = OpeningHours.Weekly(place.HoursJson, utcNow),
                PriceText = PlaceMath.PriceText(place.PriceMin, place.PriceMax, place.PriceUnit, place.PriceRange),
                PriceLevel = PlaceMath.PriceLevel(place.PriceMin, place.PriceMax),
                place.PriceMin,
                place.PriceMax,
                PriceUnit = place.PriceUnit.ToString(),
                place.PriceReportCount,
                PriceDetails = Json(place.PriceDetailsJson),
                PopularTimes = Json(place.PopularTimesJson),
                ReviewTopics = Json(place.ReviewTopicsJson),
                Links = Json(place.LinksJson),
                HotelInfo = Json(place.HotelInfoJson),
                place.GoogleSummary,
                place.GoogleReviewSummary,
                place.PlusCode,
                place.LocatedIn,
                place.GooglePlaceId,
                place.GoogleFetchedAt,
                AiAnalysis = Json(place.AiAnalysisJson),
                Attributes = attributes
                    .GroupBy(a => a.Group)
                    .Select(g => new { Group = g.Key, Items = g.Select(a => new { a.Label, a.IsAvailable }).ToList() })
                    .ToList(),
                IsSaved = isSaved,
                ReviewPreview = preview.Items.Take(3).ToList(),

                // Giữ khoá "comments" cho app Flutter hiện tại (đã bỏ email); app mới dùng /reviews có phân trang
                Comments = preview.Items.Select(r => new
                {
                    r.Id, r.Content, r.Rating, r.CreatedAt, r.HelpfulCount,
                    UserName = r.AuthorName
                }).ToList()
            };
            return (place, dto);
        }
    }
}
