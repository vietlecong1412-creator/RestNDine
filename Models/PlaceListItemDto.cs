using System.Text.Json.Serialization;

namespace DACS.Models
{
    /// <summary>
    /// Một dòng trong GET /api/places (app mobile). Bản gốc nằm trong cache RAM;
    /// mỗi request dùng <see cref="ForResponse"/> để tạo bản sao rồi mới gán trạng thái mở cửa/khoảng cách.
    /// </summary>
    public class PlaceListItemDto
    {
        public int Id { get; set; }
        public string Name { get; set; } = string.Empty;
        public string? Address { get; set; }
        public double Latitude { get; set; }
        public double Longitude { get; set; }
        public string? Description { get; set; }
        public string? ImageUrl { get; set; }
        public string? ThumbUrl { get; set; }
        /// <summary>Ảnh minh hoạ theo loại/tên khi không có ảnh hoặc link hết hạn.</summary>
        public string FallbackImage { get; set; } = string.Empty;
        public string? PhoneNumber { get; set; }
        public string? PriceRange { get; set; }
        public string? BannerUrl { get; set; }
        public int BannerStatus { get; set; }
        public int? StarRating { get; set; }
        public string? Amenities { get; set; }
        public List<PlaceListCategoryDto> Categories { get; set; } = new();

        // ── Kiểu Google Maps ──
        /// <summary>Điểm gộp Google + app, làm tròn 1 chữ số.</summary>
        public double? Rating { get; set; }
        public int ReviewCount { get; set; }
        public string? GoogleCategory { get; set; }
        public int BusinessStatus { get; set; }
        public string? PriceText { get; set; }
        public int? PriceLevel { get; set; }
        /// <summary>Giá thấp nhất (đồng), để so với "dưới 150k"; null nếu chỉ biết giá trần hoặc chưa rõ.</summary>
        public int? PriceMin { get; set; }

        // Tính theo từng request
        public bool? OpenNow { get; set; }
        public string? OpenStatus { get; set; }
        public double? DistanceKm { get; set; }

        // ── Chỉ dùng nội bộ để lọc, không trả về ──
        [JsonIgnore] public string? HoursJson { get; set; }
        [JsonIgnore] public string SearchText { get; set; } = string.Empty;
        /// <summary>Tên + loại (không dấu), để xếp nơi khớp tên lên trước nơi chỉ khớp địa chỉ.</summary>
        [JsonIgnore] public string NameText { get; set; } = string.Empty;
        [JsonIgnore] public HashSet<string> AmenityLabels { get; set; } = new();

        public PlaceListItemDto ForResponse() => (PlaceListItemDto)MemberwiseClone();

        /// <summary>Bản sao kèm trạng thái mở cửa tại thời điểm utcNow (không sửa bản trong cache).</summary>
        public PlaceListItemDto WithStatus(DateTime utcNow)
        {
            var p = ForResponse();
            var status = Helpers.OpeningHours.GetStatus(p.HoursJson, utcNow);
            p.OpenNow = status?.IsOpen;
            p.OpenStatus = status?.Text;
            return p;
        }
    }

    public class PlaceListCategoryDto
    {
        public int Id { get; set; }
        public string Name { get; set; } = string.Empty;
        public string Slug { get; set; } = string.Empty;
        public string Icon { get; set; } = string.Empty;
    }
}
