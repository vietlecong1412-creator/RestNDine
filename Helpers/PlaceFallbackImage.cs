using DACS.Models;

namespace DACS.Helpers
{
    /// <summary>
    /// Ảnh minh hoạ khi địa điểm không có ảnh hoặc link ảnh Google đã hết hạn.
    /// Chọn theo loại Google + tên quán ("Phở…" → ảnh phở, "Nhà nghỉ…" → phòng nhà nghỉ),
    /// không khớp gì thì theo loại chính (cà phê / nhà hàng / khách sạn).
    /// API trả sẵn đường dẫn (fallbackImage) để web và app Flutter dùng chung một quy tắc;
    /// app có bản sao cùng tên file trong assets/fallback.
    /// </summary>
    public static class PlaceFallbackImage
    {
        // Số ảnh của mỗi nhóm trong wwwroot/images/fallback (<nhóm>-1.jpg …)
        private static readonly Dictionary<string, int> Counts = new()
        {
            ["cafe-coc"] = 4, ["cafe"] = 4, ["tra-sua"] = 3,
            ["com"] = 4, ["pho-bun"] = 4, ["hai-san"] = 4, ["lau-nuong"] = 2, ["quan-nhau"] = 3,
            ["an-vat"] = 4, ["nhat-han"] = 4, ["au"] = 3, ["chay"] = 3,
            ["nha-nghi"] = 4, ["homestay"] = 3, ["khach-san"] = 3,
            ["giai-tri"] = 3, ["mua-sam"] = 3, ["bar"] = 3,
        };

        // Nhóm vui chơi: một ảnh chung cho mỗi loại (slug loại chính → nhóm ảnh)
        private static readonly (string Slug, string Group)[] LeisureGroups =
        {
            ("entertainment", "giai-tri"), ("shopping", "mua-sam"), ("bar", "bar"),
        };

        // Thứ tự quan trọng: luật cụ thể đứng trước. Từ khoá viết không dấu, so theo nguyên từ.
        private static readonly (string Group, string[] Keywords)[] HotelRules =
        {
            ("homestay", new[] { "homestay", "home stay", "guest house", "guesthouse", "nha khach", "villa" }),
            ("nha-nghi", new[] { "nha nghi", "motel", "hostel", "nha tro", "phong tro", "can ho dich vu" }),
        };

        private static readonly (string Group, string[] Keywords)[] FoodRules =
        {
            ("chay", new[] { "chay", "vegetarian", "vegan" }),
            ("tra-sua", new[] { "tra sua", "milk tea", "bubble tea", "boba", "tran chau" }),
            ("nhat-han", new[] { "nhat ban", "han quoc", "sushi", "sashimi", "ramen", "udon", "japanese", "korean", "kimbap", "tokbokki", "yakiniku", "izakaya", "han sik", "hansik" }),
            ("au", new[] { "pizza", "bit tet", "beefsteak", "steak", "phuong tay", "burger", "pasta", "spaghetti", "western", "italian" }),
            ("hai-san", new[] { "hai san", "seafood", "oc", "tom hum", "cua bien" }),
            ("lau-nuong", new[] { "lau", "nuong", "bbq", "grill", "hot pot", "hotpot", "buffet", "do nuong", "thit nuong" }),
            ("quan-nhau", new[] { "nhau", "bia", "beer", "pub", "bar", "bia hoi", "quan bia" }),
            ("pho-bun", new[] { "pho", "bun", "mi", "mien", "hu tieu", "hu tiu", "banh canh", "noodle", "quan mi" }),
            ("com", new[] { "com", "com tam", "rice", "com ga", "com nieu", "binh dan", "thit ga" }),
            ("an-vat", new[] { "banh mi", "an vat", "che", "kem", "banh", "bakery", "an sang", "bua sang", "xoi", "sinh to", "dessert", "an nhe" }),
        };

        private static readonly string[] CafeCocKeywords = { "phin", "ca phe coc", "cafe coc", "via he", "sua da", "muoi" };

        private static readonly string[] RestaurantPool = { "com", "pho-bun", "hai-san", "an-vat" };

        public static string Url(Place place) =>
            For(place.Id, place.Categories.Select(c => c.Slug), place.GoogleCategory, place.Name);

        /// <param name="slugs">Slug loại chính: "restaurant", "cafe", "hotel", "entertainment", "shopping", "bar".</param>
        public static string For(int id, IEnumerable<string> slugs, string? googleCategory, string? name)
        {
            var slugSet = slugs.ToHashSet();
            if (!slugSet.Contains("hotel"))
                foreach (var (slug, leisureGroup) in LeisureGroups)
                    if (slugSet.Contains(slug))
                        return $"/images/fallback/{leisureGroup}-{(id / 7) % Counts[leisureGroup] + 1}.jpg";
            var text = " " + VnText.Fold($"{googleCategory} {name}")
                .Replace('-', ' ').Replace('|', ' ').Replace('&', ' ').Replace(',', ' ').Replace('.', ' ') + " ";
            text = System.Text.RegularExpressions.Regex.Replace(text, @"\s+", " ");
            bool Has(string kw) => text.Contains(" " + kw + " ", StringComparison.Ordinal);

            var gcat = VnText.Fold(googleCategory);
            var isHotel = slugSet.Contains("hotel") && !slugSet.Contains("restaurant") && !slugSet.Contains("cafe")
                || gcat.Contains("khach san") || gcat.Contains("nha nghi") || gcat.Contains("homestay") || gcat.Contains("hostel");
            var nameHasCafe = Has("cafe") || Has("coffee") || Has("ca phe") || Has("caphe") || Has("cafe coffee");
            var isCafe = !isHotel && (gcat.Contains("ca phe") || gcat.Contains("cafe") || gcat.Contains("tra sua")
                || (string.IsNullOrEmpty(gcat) && slugSet.Contains("cafe") && (!slugSet.Contains("restaurant") || nameHasCafe)));

            string group;
            if (isHotel)
            {
                group = HotelRules.FirstOrDefault(r => r.Keywords.Any(Has)).Group ?? "khach-san";
            }
            else if (isCafe)
            {
                if (FoodRules[1].Keywords.Any(Has)) group = "tra-sua";
                else group = CafeCocKeywords.Any(Has) || id % 2 == 0 ? "cafe-coc" : "cafe";
            }
            else
            {
                group = FoodRules.FirstOrDefault(r => r.Keywords.Any(Has)).Group
                        ?? RestaurantPool[id % RestaurantPool.Length];
            }

            var n = Counts[group];
            return $"/images/fallback/{group}-{(id / 7) % n + 1}.jpg";
        }
    }
}
