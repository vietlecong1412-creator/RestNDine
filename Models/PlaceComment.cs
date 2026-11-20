using Microsoft.AspNetCore.Identity;
using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace DACS.Models
{
    public class PlaceComment
    {
        public int Id { get; set; }

        [Required]
        public string Content { get; set; } = string.Empty;

        /// <summary>Đánh giá sao: 1–5</summary>
        [Range(1, 5)]
        public int Rating { get; set; } = 5;

        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;

        /// <summary>Số lượt bình chọn "Hữu ích" từ cộng đồng.</summary>
        public int HelpfulCount { get; set; } = 0;

        [Required]
        public int PlaceId { get; set; }

        [ForeignKey("PlaceId")]
        public virtual Place? Place { get; set; }

        [Required]
        public string UserId { get; set; } = string.Empty;

        [ForeignKey("UserId")]
        public virtual IdentityUser? User { get; set; }

        // ── Nguồn và dữ liệu lấy từ Google Maps ──

        public ReviewSource Source { get; set; } = ReviewSource.App;

        /// <summary>Mã đánh giá bên Google (duy nhất khi khác null) để không nhập trùng.</summary>
        [MaxLength(200)]
        public string? ExternalId { get; set; }

        /// <summary>Dòng phụ dưới tên tác giả, vd. "Local Guide · 120 bài đánh giá".</summary>
        [MaxLength(200)]
        public string? AuthorInfo { get; set; }

        public bool IsTranslated { get; set; }

        public string? OriginalContent { get; set; }

        public bool IsEdited { get; set; }

        /// <summary>Thứ tự trong danh sách "Phù hợp nhất" của Google.</summary>
        public int? GoogleRank { get; set; }

        public int GoogleLikes { get; set; } = 0;

        public string? OwnerResponse { get; set; }

        public DateTime? OwnerResponseAt { get; set; }

        public string? PhotoUrlsJson { get; set; }

        public string? SubRatingsJson { get; set; }

        public string? AttributesJson { get; set; }

        // ── Phân tích cảm xúc (AI) ──

        /// <summary>-1 tiêu cực, 0 trung tính, 1 tích cực.</summary>
        public short? Sentiment { get; set; }

        public double? SentimentScore { get; set; }

        public string? AspectsJson { get; set; }

        public DateTime? AnalyzedAt { get; set; }

        public DateTime? ScrapedAt { get; set; }
    }
}
