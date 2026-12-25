using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;

namespace DACS.Repositories
{
    public class PlaceRepository : IPlaceRepository
    {
        private const string MapCacheKey = "PlaceRepository_ApprovedForMap";
        private const string ListCacheKey = "PlaceRepository_ApprovedList";
        private static readonly TimeSpan MapCacheLifetime = TimeSpan.FromHours(1);

        private readonly ApplicationDbContext _context;
        private readonly IMemoryCache _cache;

        public PlaceRepository(ApplicationDbContext context, IMemoryCache cache)
        {
            _context = context;
            _cache = cache;
        }

        public void InvalidatePlaceCaches()
        {
            _cache.Remove(MapCacheKey);
            _cache.Remove(ListCacheKey);
        }

        public async Task<IEnumerable<Place>> GetAllAsync()
        {
            return await _context.Places
                .Include(p => p.Categories)
                .ToListAsync();
        }

        public async Task<IEnumerable<PlaceMapDto>> GetApprovedForMapAsync()
        {
            // Trang chủ cần toàn bộ địa điểm và truy vấn tới Supabase mất 1-2 giây, nên giữ trong RAM.
            // Mọi thay đổi qua repository sẽ xóa cache; sửa trực tiếp DB thì tối đa 1 giờ mới cập nhật.
            if (_cache.TryGetValue(MapCacheKey, out List<PlaceMapDto>? cached) && cached != null)
                return cached;

            // Chỉ truy vấn đúng các cột bản đồ cần, không kéo theo cache AI của toàn bộ địa điểm
            var places = await _context.Places
                .AsNoTracking()
                .Where(p => p.IsApproved)
                .Select(p => new PlaceMapDto
                {
                    Id = p.Id,
                    Name = p.Name,
                    Address = p.Address,
                    Latitude = p.Latitude,
                    Longitude = p.Longitude,
                    Description = p.Description,
                    ImageUrl = p.ImageUrl,
                    PhoneNumber = p.PhoneNumber,
                    PriceRange = p.PriceRange,
                    BannerUrl = p.BannerUrl,
                    BannerStatus = p.BannerStatus,
                    StarRating = p.StarRating,
                    Amenities = p.Amenities,
                    CategorySlugs = p.Categories.Select(c => c.Slug).ToList(),
                    FallbackImage = p.GoogleCategory ?? string.Empty // tạm giữ loại Google, đổi thành đường dẫn ảnh ngay dưới
                })
                .ToListAsync();

            foreach (var p in places)
                p.FallbackImage = PlaceFallbackImage.For(p.Id, p.CategorySlugs, p.FallbackImage, p.Name);

            _cache.Set(MapCacheKey, places, MapCacheLifetime);
            return places;
        }

        public async Task<IReadOnlyList<PlaceListItemDto>> GetApprovedListAsync()
        {
            if (_cache.TryGetValue(ListCacheKey, out List<PlaceListItemDto>? cached) && cached != null)
                return cached;

            var rows = await _context.Places
                .AsNoTracking()
                .Where(p => p.IsApproved && p.BusinessStatus != BusinessStatus.PermanentlyClosed)
                .Select(p => new
                {
                    p.Id,
                    p.GoogleRatingHistogramJson,
                    p.GoogleRating,
                    p.GoogleReviewCount,
                    p.GoogleCategory,
                    p.BusinessStatus,
                    p.PriceMin,
                    p.PriceMax,
                    p.PriceUnit,
                    p.HoursJson,
                    AppSum = p.Comments.Where(c => c.Source == ReviewSource.App).Sum(c => (int?)c.Rating) ?? 0,
                    AppCount = p.Comments.Count(c => c.Source == ReviewSource.App),
                    Thumb = p.Images.OrderBy(i => i.SortOrder).Select(i => i.ThumbUrl ?? i.ImageUrl).FirstOrDefault()
                })
                .ToDictionaryAsync(x => x.Id);

            // Tiện ích tải riêng, không gộp vào truy vấn trên bằng AsSplitQuery: hai truy vấn tách chạy chung kết nối
            // MARS cùng giữ/xin bộ nhớ sắp xếp, SQL Server Express hết hạn mức nên chờ nhau tới hết 30 giây
            var labelsByPlace = (await _context.PlaceAttributes
                    .AsNoTracking()
                    .Where(a => a.IsAvailable)
                    .Select(a => new { a.PlaceId, a.Label })
                    .ToListAsync())
                .GroupBy(a => a.PlaceId)
                .ToDictionary(g => g.Key, g => g.Select(a => a.Label));

            // Loại của từng nơi tải riêng (bảng nhỏ). Gộp vào truy vấn dưới thì EF thêm ORDER BY trên cả các cột dài
            // (mô tả...): SQL Server Express phải xin bộ nhớ sắp xếp, máy thiếu RAM thì chờ tới hết 30 giây
            var categoriesByPlace = (await _context.Places
                    .AsNoTracking()
                    .Where(p => p.IsApproved && p.BusinessStatus != BusinessStatus.PermanentlyClosed)
                    .SelectMany(p => p.Categories.Select(c => new { PlaceId = p.Id, c.Id, c.Name, c.Slug, c.Icon }))
                    .ToListAsync())
                .GroupBy(c => c.PlaceId)
                .ToDictionary(g => g.Key, g => g.Select(c => new PlaceListCategoryDto
                {
                    Id = c.Id,
                    Name = c.Name,
                    Slug = c.Slug,
                    Icon = c.Icon
                }).ToList());

            var places = await _context.Places
                .AsNoTracking()
                .Where(p => p.IsApproved && p.BusinessStatus != BusinessStatus.PermanentlyClosed)
                .Select(p => new PlaceListItemDto
                {
                    Id = p.Id,
                    Name = p.Name,
                    Address = p.Address,
                    Latitude = p.Latitude,
                    Longitude = p.Longitude,
                    Description = p.Description,
                    ImageUrl = p.ImageUrl,
                    PhoneNumber = p.PhoneNumber,
                    PriceRange = p.PriceRange,
                    BannerUrl = p.BannerUrl,
                    BannerStatus = (int)p.BannerStatus,
                    StarRating = p.StarRating,
                    Amenities = p.Amenities
                })
                .ToListAsync();

            // Sắp xếp trong RAM (không ORDER BY ở SQL): banner đang chạy trước, rồi hạng sao
            places = places
                .OrderByDescending(p => p.BannerStatus == (int)BannerStatus.Active)
                .ThenByDescending(p => p.StarRating ?? 0)
                .ToList();

            // Phần tính toán (điểm gộp, giá, chữ không dấu) làm trong RAM, chỉ một lần mỗi lần nạp cache
            foreach (var p in places)
            {
                p.Categories = categoriesByPlace.TryGetValue(p.Id, out var cats) ? cats : new List<PlaceListCategoryDto>();
                if (!rows.TryGetValue(p.Id, out var r)) continue;
                (p.Rating, p.ReviewCount) = PlaceMath.Combined(
                    r.GoogleRatingHistogramJson, r.GoogleRating, r.GoogleReviewCount, r.AppSum, r.AppCount);
                p.GoogleCategory = r.GoogleCategory;
                p.BusinessStatus = (int)r.BusinessStatus;
                p.PriceText = PlaceMath.PriceText(r.PriceMin, r.PriceMax, r.PriceUnit, p.PriceRange);
                p.PriceLevel = PlaceMath.PriceLevel(r.PriceMin, r.PriceMax);
                p.PriceMin = r.PriceMin;
                p.HoursJson = r.HoursJson;
                p.ThumbUrl = ImageProxy.Wrap(r.Thumb ?? p.ImageUrl);
                p.ImageUrl = ImageProxy.Wrap(p.ImageUrl);
                p.FallbackImage = PlaceFallbackImage.For(p.Id, p.Categories.Select(c => c.Slug), r.GoogleCategory, p.Name);
                p.AmenityLabels = new HashSet<string>(labelsByPlace.TryGetValue(p.Id, out var labels) ? labels : Enumerable.Empty<string>(), StringComparer.OrdinalIgnoreCase);
                p.NameText = VnText.Fold(string.Join(" ", p.Name, r.GoogleCategory, string.Join(" ", p.Categories.Select(c => c.Name))));
                p.SearchText = VnText.Fold(string.Join(" ",
                    p.Name, p.Address, p.Description, r.GoogleCategory,
                    string.Join(" ", p.Categories.Select(c => c.Name))));
            }

            _cache.Set(ListCacheKey, places, MapCacheLifetime);
            return places;
        }

        public async Task<IEnumerable<Place>> GetByOwnerIdAsync(string ownerId)
        {
            return await _context.Places
                .Include(p => p.Categories)
                .Where(p => p.OwnerId == ownerId)
                .ToListAsync();
        }

        public async Task<Place?> GetByIdAsync(int id)
        {
            return await _context.Places
                .Include(p => p.Categories)
                .Include(p => p.Comments)
                    .ThenInclude(c => c.User)
                .Include(p => p.Images)
                .FirstOrDefaultAsync(p => p.Id == id);
        }

        public async Task AddAsync(Place place)
        {
            await _context.Places.AddAsync(place);
            await _context.SaveChangesAsync();
            InvalidatePlaceCaches();
        }

        public async Task UpdateAsync(Place place)
        {
            _context.Places.Update(place);
            await _context.SaveChangesAsync();
            InvalidatePlaceCaches();
        }

        public async Task DeleteAsync(int id)
        {
            var place = await _context.Places.Include(p => p.Images).FirstOrDefaultAsync(p => p.Id == id);
            if (place != null)
            {
                var files = place.Images.Select(i => i.ImageUrl).Append(place.ImageUrl).Append(place.BannerUrl).ToList();
                _context.Places.Remove(place);
                await _context.SaveChangesAsync();
                InvalidatePlaceCaches();
                // Xoá file sau khi DB đã xoá xong, để lỗi DB không làm mất ảnh của nơi còn tồn tại
                foreach (var url in files) ImageUpload.TryDelete(url);
            }
        }
    }
}
