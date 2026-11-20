using System.Collections.Generic;

namespace DACS.Models
{
    public class HomeIndexViewModel
    {
        public IEnumerable<PlaceListItemDto> Places { get; set; } = new List<PlaceListItemDto>();
    }
}
