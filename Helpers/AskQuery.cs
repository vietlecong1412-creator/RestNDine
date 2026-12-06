using System.Text.RegularExpressions;

namespace DACS.Helpers
{
    /// <summary>Đọc giới hạn giá trong câu hỏi tự nhiên: "dưới 200k", "tối đa 1,5 triệu", "không quá 150 nghìn".</summary>
    public static class AskQuery
    {
        private static readonly Regex MaxPrice = new(
            @"(?:duoi|toi da|khong qua|<=?|re hon)\s*(\d+(?:[.,]\d+)?)\s*(k|nghin|ngan|tr|trieu|cu|d|dong|000)?\b",
            RegexOptions.Compiled);

        /// <summary>Giá tối đa (đồng); null nếu câu hỏi không nói.</summary>
        public static int? MaxPriceVnd(string question)
        {
            var m = MaxPrice.Match(VnText.Fold(question));
            if (!m.Success) return null;
            var n = double.Parse(m.Groups[1].Value.Replace(',', '.'), System.Globalization.CultureInfo.InvariantCulture);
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

        /// <summary>
        /// Chọn [take] nơi từ danh sách đã theo độ khớp: trong nhóm khớp ngang nhau (Score của AI ≥ 85% [best], điểm của
        /// nơi khớp nhất trước khi lọc khoảng cách) nơi gần lên trước; thiếu thì lấy tiếp theo độ khớp.
        /// Nơi khớp kém hẳn không vượt lên chỉ vì gần.
        /// </summary>
        public static List<T> Rerank<T>(IList<(T Item, double Km, double Score)> byRelevance, double best, int take = 3)
        {
            var close = byRelevance.Where(c => c.Score >= best * 0.85).OrderBy(c => c.Km);
            return close.Concat(byRelevance.Where(c => c.Score < best * 0.85)).Take(take).Select(c => c.Item).ToList();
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
            // a khớp nhất nhưng xa 8 km; b, c khớp ngang nhau và gần hơn; d gần nhất nhưng khớp kém hẳn
            var c = new[] { ("a", 8.0, 1.0), ("b", 1.0, 0.9), ("c", 0.5, 0.86), ("d", 0.1, 0.6) };
            System.Diagnostics.Debug.Assert(string.Join("", Rerank(c, best: 1.0)) == "cba");
            System.Diagnostics.Debug.Assert(string.Join("", Rerank(c, best: 1.0, take: 4)) == "cbad");
            // nơi khớp nhất (1.0) đã bị lọc vì xa: mốc vẫn theo nó, nơi 0.8 không được kéo lên
            System.Diagnostics.Debug.Assert(string.Join("", Rerank(new[] { ("b", 5.0, 0.9), ("d", 0.1, 0.8) }, best: 1.0)) == "bd");
        }
    }
}
