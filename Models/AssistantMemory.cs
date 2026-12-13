using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Identity;

namespace DACS.Models
{
    /// <summary>Sở thích lâu dài người dùng tự kể khi chat với trợ lý ("Ăn chay", "Thường đi xe máy").</summary>
    public class UserPreference
    {
        public int Id { get; set; }

        [Required]
        public string UserId { get; set; } = string.Empty;
        public virtual IdentityUser? User { get; set; }

        [Required]
        [MaxLength(80)]
        public string Text { get; set; } = string.Empty;

        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    }

    public enum AssistantEventKind : byte
    {
        Suggested = 0,   // trợ lý đã gợi ý nơi này
        Opened = 1,      // người dùng mở xem chi tiết
    }

    /// <summary>Lịch sử gợi ý / đã xem: tránh gợi ý lặp một quán, và biết quán nào là "quán quen".</summary>
    public class AssistantEvent
    {
        public long Id { get; set; }

        [Required]
        public string UserId { get; set; } = string.Empty;
        public virtual IdentityUser? User { get; set; }

        public int PlaceId { get; set; }
        public virtual Place? Place { get; set; }

        public AssistantEventKind Kind { get; set; }
        public DateTime At { get; set; } = DateTime.UtcNow;
    }
}
