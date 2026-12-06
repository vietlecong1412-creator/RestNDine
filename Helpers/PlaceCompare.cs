using DACS.Models;

namespace DACS.Helpers
{
    /// <summary>
    /// So sánh hai nơi: điểm sao, giá, giờ mở cửa, tỉ lệ khen từng khía cạnh (tóm tắt AI) và một câu kết luận.
    /// Trang /Place/Compare và GET /api/places/compare (app) dùng chung để hai bên nói giống nhau.
    /// </summary>
    public static class PlaceCompare
    {
        /// <summary>Khía cạnh phải có ít nhất chừng này lượt nhắc ở cả hai nơi mới đem ra so.</summary>
        private const int MinMentions = 5;
        /// <summary>Chênh lệch tỉ lệ khen (điểm %) đủ để nói nơi nào hơn.</summary>
        private const int MinGap = 10;

        public record Side(int Id, string Name, double? Rating, int ReviewCount, string? Price, int? PriceMin,
            string? OpenText, bool? IsOpen, List<string> Pros, List<string> Cons, string? Summary);

        public record AspectRow(string Key, string Label, int A, int B);

        public record Result(Side A, Side B, List<AspectRow> Aspects, List<string> Points, string Verdict);

        public static Side SideOf(Place p)
        {
            var appRated = p.Comments.Where(c => c.Source == ReviewSource.App && c.Rating is >= 1 and <= 5).ToList();
            var (rating, count) = PlaceMath.Combined(p.GoogleRatingHistogramJson, p.GoogleRating, p.GoogleReviewCount,
                appRated.Sum(c => c.Rating), appRated.Count);
            var ai = AiAnalysis.Parse(p.AiAnalysisJson);
            var open = OpeningHours.GetStatus(p.HoursJson);
            return new Side(p.Id, p.Name, rating, count, PlaceMath.PriceText(p.PriceMin, p.PriceMax, p.PriceUnit, p.PriceRange),
                p.PriceMin, open?.Text, open?.IsOpen,
                ai?.Pros.Select(x => x.Text).Take(3).ToList() ?? new(), ai?.Cons.Select(x => x.Text).Take(3).ToList() ?? new(),
                ai?.Summary);
        }

        public static Result Build(Place a, Place b) =>
            Build(SideOf(a), SideOf(b), AiAnalysis.Parse(a.AiAnalysisJson)?.Aspects, AiAnalysis.Parse(b.AiAnalysisJson)?.Aspects);

        public static Result Build(Side a, Side b, List<AiAspect>? aa, List<AiAspect>? ba)
        {
            var rows = new List<AspectRow>();
            foreach (var x in aa ?? new())
            {
                var y = ba?.FirstOrDefault(t => t.Key == x.Key);
                if (y == null || x.Mentions < MinMentions || y.Mentions < MinMentions) continue;
                rows.Add(new AspectRow(x.Key, x.Label, x.PosPct, y.PosPct));
            }

            // Ưu điểm từng bên: khía cạnh chênh nhiều nhất trước
            var points = new List<string>();
            int winsA = 0, winsB = 0;
            var aWins = new List<string>();
            var bWins = new List<string>();
            foreach (var r in rows.OrderByDescending(r => Math.Abs(r.A - r.B)))
            {
                if (Math.Abs(r.A - r.B) < MinGap) continue;
                var aBetter = r.A > r.B;
                if (aBetter) { winsA++; aWins.Add(r.Label.ToLowerInvariant()); } else { winsB++; bWins.Add(r.Label.ToLowerInvariant()); }
                if (points.Count < 3)
                    points.Add($"{r.Label}: {(aBetter ? a.Name : b.Name)} được khen nhiều hơn ({Math.Max(r.A, r.B)}% so với {Math.Min(r.A, r.B)}%).");
            }
            if (a.PriceMin is int pa && b.PriceMin is int pb && pa != pb)
                points.Add($"Giá: {(pa < pb ? a.Name : b.Name)} rẻ hơn ({a.Price} so với {b.Price}).");
            if (a.Rating is double ra && b.Rating is double rb && Math.Abs(ra - rb) >= 0.2)
                points.Add($"Điểm sao: {(ra > rb ? a.Name : b.Name)} cao hơn ({Math.Max(ra, rb):0.0}★ so với {Math.Min(ra, rb):0.0}★).");

            string verdict;
            if (rows.Count == 0)
                verdict = "Chưa đủ bài đánh giá ở cả hai nơi để AI so từng mặt; bạn xem điểm sao và giá bên dưới nhé.";
            else if (winsA == winsB)
                verdict = winsA == 0
                    ? "Hai nơi được khen gần như ngang nhau; chọn theo giá hoặc chỗ nào gần bạn hơn."
                    : $"Mỗi nơi mạnh một kiểu: {a.Name} hơn về {string.Join(", ", aWins)}, còn {b.Name} hơn về {string.Join(", ", bWins)}.";
            else
            {
                var (win, lose, wins) = winsA > winsB ? (a, b, aWins) : (b, a, bWins);
                verdict = $"Nhìn chung nghiêng về {win.Name}: được khen hơn về {string.Join(", ", wins)}.";
            }
            return new Result(a, b, rows, points, verdict);
        }

        /// <summary>Tự kiểm khi chạy ở chế độ Debug (Program.cs).</summary>
        public static void SelfCheck()
        {
            Side S(string n, int? price) => new(0, n, 4.5, 100, price?.ToString(), price, null, null, new(), new(), null);
            List<AiAspect> A(params (string k, int pos)[] xs) =>
                xs.Select(x => new AiAspect { Key = x.k, Label = x.k == "food" ? "Đồ ăn" : "Dịch vụ", Mentions = 20, PosPct = x.pos }).ToList();
            var r = Build(S("A", 100), S("B", 200), A(("food", 90), ("service", 50)), A(("food", 60), ("service", 52)));
            System.Diagnostics.Debug.Assert(r.Verdict.StartsWith("Nhìn chung nghiêng về A"), r.Verdict);
            System.Diagnostics.Debug.Assert(r.Points[0].StartsWith("Đồ ăn: A"), r.Points[0]);
            System.Diagnostics.Debug.Assert(r.Points.Any(p => p.StartsWith("Giá: A rẻ hơn")));
            var none = Build(S("A", null), S("B", null), null, null);
            System.Diagnostics.Debug.Assert(none.Aspects.Count == 0 && none.Verdict.StartsWith("Chưa đủ"));
        }
    }
}
