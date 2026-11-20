using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;
using Microsoft.AspNetCore.Identity;

namespace DACS.Models
{
    public class Place
    {
        public int Id { get; set; }

        [Required]
        public string Name { get; set; } = string.Empty;

        public string? Address { get; set; }

        public double Latitude { get; set; }

        public double Longitude { get; set; }

        public string? Description { get; set; }

        public string? ImageUrl { get; set; }

        public string? PhoneNumber { get; set; }

        public string? PriceRange { get; set; }

        public string? BannerUrl { get; set; }

        public string? PaymentProofUrl { get; set; }

        public BannerStatus BannerStatus { get; set; } = BannerStatus.None;

        public bool IsApproved { get; set; } = false;

        // ── Categories (many-to-many) ──
        public virtual ICollection<PlaceCategory> Categories { get; set; } = new List<PlaceCategory>();

        // ── Fields chỉ dành cho Khách sạn (nullable) ──

        [Range(1, 5)]
        public int? StarRating { get; set; }

        public string? Amenities { get; set; }

        // ── Thông tin bổ sung ──
        // VD: "T2-T6: 10:00–22:00 | T7-CN: 09:00–23:00"
        public string? OpeningHours { get; set; }

        public string? Website { get; set; }

        // JSON array string: ["Có WiFi","Bãi đỗ xe","Phù hợp gia đình"]
        public string? Tags { get; set; }

        // ── AI Summary Cache ──
        /// <summary>HTML tóm tắt AI đã biên dịch, được lưu cache để tăng tốc độ tải trang.</summary>
        public string? AiSummaryCache { get; set; }

        /// <summary>Thời điểm cache AI được tạo/cập nhật lần cuối.</summary>
        public DateTime? AiSummaryCacheUpdatedAt { get; set; }

        // ── Dữ liệu lấy từ Google Maps ──
        // Các cột *Json lưu chuỗi JSON (nvarchar(max) trên SQL Server).

        [MaxLength(64)]
        public string? GooglePlaceId { get; set; }

        public double? GoogleRating { get; set; }

        public int? GoogleReviewCount { get; set; }

        /// <summary>Biểu đồ số đánh giá theo sao, vd. {"1":12,"2":5,"3":20,"4":80,"5":300}.</summary>
        public string? GoogleRatingHistogramJson { get; set; }

        [MaxLength(120)]
        public string? GoogleCategory { get; set; }

        public BusinessStatus BusinessStatus { get; set; } = BusinessStatus.Unknown;

        public string? GoogleSummary { get; set; }

        public string? GoogleReviewSummary { get; set; }

        [MaxLength(80)]
        public string? PlusCode { get; set; }

        /// <summary>Nằm trong (vd. tên trung tâm thương mại).</summary>
        [MaxLength(200)]
        public string? LocatedIn { get; set; }

        public int? PriceMin { get; set; }

        public int? PriceMax { get; set; }

        public PriceUnit PriceUnit { get; set; } = PriceUnit.None;

        public int? PriceReportCount { get; set; }

        public string? PriceDetailsJson { get; set; }

        public string? HoursJson { get; set; }

        public string? PopularTimesJson { get; set; }

        public string? ReviewTopicsJson { get; set; }

        public string? LinksJson { get; set; }

        public string? HotelInfoJson { get; set; }

        public DateTime? GoogleFetchedAt { get; set; }

        /// <summary>Mức khớp khi nhận diện nơi trên Google (vd. "cid", "exact", "fuzzy").</summary>
        [MaxLength(20)]
        public string? GoogleMatch { get; set; }

        // ── Phân tích AI ──
        public string? AiAnalysisJson { get; set; }

        public DateTime? AiAnalyzedAt { get; set; }

        // ── Owner ──
        public string? OwnerId { get; set; }

        [ForeignKey("OwnerId")]
        public virtual IdentityUser? Owner { get; set; }

        // ── Navigation ──
        public virtual ICollection<PlaceComment> Comments { get; set; } = new List<PlaceComment>();

        public virtual ICollection<PlaceImage> Images { get; set; } = new List<PlaceImage>();

        public virtual ICollection<PlaceAttribute> Attributes { get; set; } = new List<PlaceAttribute>();
    }
}
