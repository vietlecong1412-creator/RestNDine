using System.ComponentModel.DataAnnotations;

namespace DACS.Models
{
    public enum RoomStatus : byte
    {
        Collecting = 0,   // mọi người đang nói nhu cầu
        Voting = 1,       // đã có gợi ý, đang bỏ phiếu
        Closed = 2,       // trưởng nhóm đã chốt
    }

    /// <summary>
    /// Phòng chọn quán cho cả nhóm. Khách vào bằng link, không cần tài khoản. Phòng tự xoá sau 24 giờ
    /// (có vị trí và nhu cầu của từng người nên không giữ lâu).
    /// </summary>
    public class GroupRoom
    {
        public int Id { get; set; }

        [Required, MaxLength(8)]
        public string Code { get; set; } = string.Empty;

        [Required, MaxLength(80)]
        public string Title { get; set; } = string.Empty;

        public RoomStatus Status { get; set; }

        /// <summary>Số lần đã gợi ý. Phiếu ghi kèm vòng nên phiếu của gợi ý cũ tự hết hiệu lực; cũng là khoá chống
        /// hai lần bấm "Tìm quán" cùng lúc ghi đè nhau (concurrency token).</summary>
        public int Round { get; set; }

        public string? ResultJson { get; set; }
        /// <summary>Thời điểm đọc nhu cầu cho lần gợi ý gần nhất: ai đổi ý sau mốc này thì gợi ý đã cũ.</summary>
        public DateTime? SuggestedAt { get; set; }
        public int? ChosenPlaceId { get; set; }
        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
        public DateTime ExpiresAt { get; set; }

        public virtual List<GroupMember> Members { get; set; } = new();
    }

    public class GroupMember
    {
        public int Id { get; set; }
        public int RoomId { get; set; }
        public virtual GroupRoom? Room { get; set; }

        [Required, MaxLength(30)]
        public string Name { get; set; } = string.Empty;

        /// <summary>SHA-256 của mã riêng mà trình duyệt giữ; mã gốc không lưu.</summary>
        [Required, MaxLength(64)]
        public string TokenHash { get; set; } = string.Empty;

        public bool IsHost { get; set; }

        [MaxLength(300)]
        public string? Need { get; set; }
        /// <summary>Nhu cầu đã được AI (hoặc luật dự phòng) tách ra: <see cref="Services.RoomNeed"/>.</summary>
        public string? NeedJson { get; set; }
        [MaxLength(12)]
        public string? Transport { get; set; }
        public double? Lat { get; set; }
        public double? Lng { get; set; }
        /// <summary>null = chưa nói nhu cầu.</summary>
        public DateTime? NeedAt { get; set; }

        public int? VotePlaceId { get; set; }
        public int VoteRound { get; set; }
        public DateTime JoinedAt { get; set; } = DateTime.UtcNow;
    }
}
