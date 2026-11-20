using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace DACS.Models
{
    public class PlaceImage
    {
        public int Id { get; set; }

        [Required]
        public string ImageUrl { get; set; } = string.Empty;

        public int PlaceId { get; set; }

        [ForeignKey("PlaceId")]
        public virtual Place? Place { get; set; }

        public ImageSource Source { get; set; } = ImageSource.Upload;

        /// <summary>Nhóm ảnh theo Google (vd. "all", "menu", "food", "vibe").</summary>
        [Required]
        [MaxLength(30)]
        public string Category { get; set; } = "all";

        public int SortOrder { get; set; }

        public int? Width { get; set; }

        public int? Height { get; set; }

        public string? ThumbUrl { get; set; }

        [MaxLength(200)]
        public string? ExternalId { get; set; }
    }
}
