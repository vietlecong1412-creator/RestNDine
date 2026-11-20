using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace DACS.Models
{
    /// <summary>Một tiện ích/đặc điểm của địa điểm (tab "Giới thiệu" trên Google Maps), vd. nhóm "Tiện nghi" – "Wi-Fi miễn phí".</summary>
    public class PlaceAttribute
    {
        public int Id { get; set; }

        public int PlaceId { get; set; }

        [ForeignKey("PlaceId")]
        public virtual Place? Place { get; set; }

        [Required]
        [MaxLength(100)]
        public string Group { get; set; } = string.Empty;

        [Required]
        [MaxLength(150)]
        public string Label { get; set; } = string.Empty;

        /// <summary>true = có; false = Google ghi rõ là không có.</summary>
        public bool IsAvailable { get; set; } = true;

        public int SortOrder { get; set; }
    }
}
