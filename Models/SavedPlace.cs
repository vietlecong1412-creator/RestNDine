using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;
using Microsoft.AspNetCore.Identity;

namespace DACS.Models
{
    /// <summary>Địa điểm người dùng đã lưu vào một danh sách. Khoá chính (UserId, PlaceId, ListName).</summary>
    public class SavedPlace
    {
        [Required]
        public string UserId { get; set; } = string.Empty;

        [ForeignKey("UserId")]
        public virtual IdentityUser? User { get; set; }

        public int PlaceId { get; set; }

        [ForeignKey("PlaceId")]
        public virtual Place? Place { get; set; }

        [Required]
        [MaxLength(50)]
        public string ListName { get; set; } = "Yêu thích";

        public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    }
}
