using System.Text.RegularExpressions;

namespace DACS.Helpers
{
    /// <summary>Đọc giới hạn giá trong câu hỏi tự nhiên: "dưới 200k", "tối đa 1,5 triệu", "không quá 150 nghìn".</summary>
    public static class AskQuery
    {
        private static readonly Regex MaxPrice = new(
            @"(?:duoi|toi da|khong qua|<=?|re hon)\s*(\d{1,3}(?:[.,]\d{3})+|\d+(?:[.,]\d+)?)\s*(k|nghin|ngan|tr|trieu|cu|d|dong|000)?\b"
            + @"(?![.,]?\d|\s*(?:nguoi|ban|khach|em|dua|km|cay|phut|gio|tieng|tuoi|sao|met)\b)",   // "dưới 6 người", "dưới 5 km" không phải giá
            RegexOptions.Compiled);

        /// <summary>Giá tối đa (đồng); null nếu câu hỏi không nói.</summary>
        public static int? MaxPriceVnd(string question)
        {
            var m = MaxPrice.Match(VnText.Fold(question));
            if (!m.Success) return null;
            var digits = Regex.Replace(m.Groups[1].Value, @"[.,](?=\d{3})", "");   // "1.500.000": dấu ngăn hàng nghìn
            var n = double.Parse(digits.Replace(',', '.'), System.Globalization.CultureInfo.InvariantCulture);
            var v = m.Groups[2].Value switch
            {
                "k" or "nghin" or "ngan" => n * 1_000,
                "tr" or "trieu" or "cu" => n * 1_000_000,
                "000" => n * 1_000,
                _ => n < 1_000 ? n * 1_000 : n,   // "dưới 200" ở quán ăn là 200 nghìn
            };
            return (int)Math.Min(v, int.MaxValue);
        }

        // Loại hình người dùng nói thẳng trong câu (slug của PlaceCategory). "trung tâm" một mình không phải loại:
        // "khách sạn gần trung tâm" vẫn chỉ là khách sạn, không lẫn trung tâm thương mại / hội nghị
        private static readonly (string Slug, Regex Words)[] Types =
        {
            ("hotel", new(@"\b(khach san|nha nghi|homestay|resort|hotel|luu tru|cho ngu)\b", RegexOptions.Compiled)),
            ("cafe", new(@"\b(ca phe|cafe|coffee|tra sua)\b", RegexOptions.Compiled)),
            ("restaurant", new(@"\b(nha hang|quan an|restaurant)\b", RegexOptions.Compiled)),
            ("bar", new(@"\b(bar|pub|cocktail)\b", RegexOptions.Compiled)),
            ("entertainment", new(@"\b(karaoke|rap phim|rap chieu|bowling|bi a|bida|billiards?|vui choi|giai tri)\b", RegexOptions.Compiled)),
            ("shopping", new(@"\b(mua sam|trung tam thuong mai|cho dem|shopping)\b", RegexOptions.Compiled)),
        };

        /// <summary>Các loại hình câu hỏi nhắc tới; rỗng nếu không nói loại nào.</summary>
        public static HashSet<string> PlaceTypes(string question)
        {
            var q = VnText.Fold(question).Replace('-', ' ');   // "bi-a" như "bi a"
            return Types.Where(t => t.Words.IsMatch(q)).Select(t => t.Slug).ToHashSet();
        }

        /// <summary>Tự kiểm khi chạy ở chế độ Debug (Program.cs), vì dự án không có bộ test C#.</summary>
        public static void SelfCheck()
        {
            System.Diagnostics.Debug.Assert(MaxPriceVnd("lẩu dưới 200k cho 5 người") == 200_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("khách sạn tối đa 1,5 triệu") == 1_500_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("quán cà phê không quá 50 nghìn") == 50_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("phở ngon dưới 100") == 100_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("quán yên tĩnh") == null);
            System.Diagnostics.Debug.Assert(PlaceTypes("khách sạn gần trung tâm giá rẻ").SetEquals(new[] { "hotel" }));
            System.Diagnostics.Debug.Assert(PlaceTypes("Cà phê yên tĩnh để làm việc").SetEquals(new[] { "cafe" }));
            System.Diagnostics.Debug.Assert(PlaceTypes("chỗ cho trẻ em vui chơi").SetEquals(new[] { "entertainment" }));
            System.Diagnostics.Debug.Assert(PlaceTypes("phở bò ngon gần đây").Count == 0);
            System.Diagnostics.Debug.Assert(PlaceTypes("barber shop").Count == 0);
            System.Diagnostics.Debug.Assert(PlaceTypes("chơi bi-a").SetEquals(new[] { "entertainment" }));
        }
    }
}
