namespace DACS.Helpers
{
    /// <summary>
    /// Chọn quán cho cả nhóm. Hai lớp:
    ///  1. Điều kiện cứng của từng người (tầm đi được, giá tối đa, ăn chay): nơi nào phạm của bất kỳ ai thì loại.
    ///  2. Mức hài lòng 0–1 của từng người, gộp bằng 50% trung bình + 30% người thiệt nhất + 20% chất lượng quán.
    /// Chọn lần lượt từng nơi; ai được đáp ứng ở nơi trước thì nhẹ phần hơn ở nơi sau (theo ý bầu chọn tỉ lệ,
    /// Proportional Approval Voting). Từ chỗ thứ hai, ưu tiên nơi giúp được nhiều người chưa có nơi đúng ý: chỉ chia trọng số thì
    /// một người khác ý ba người còn lại vẫn trắng tay.
    /// Lớp thuần tính toán: không CSDL, không AI, cùng đầu vào thì cùng kết quả.
    /// </summary>
    public static class GroupRanker
    {
        public const double WMean = 0.5, WLeast = 0.3, WQuality = 0.2;
        /// <summary>Mức khớp từ đây trở lên thì coi là đúng ý người đó.</summary>
        public const double Fit = 0.5;
        private const double MaxRadiusKm = 30;

        /// <param name="Relevance">Mức khớp 0–1 theo id nơi; null = người này không nêu món / không gian.</param>
        /// <param name="Must">Chỉ chấp nhận các nơi này (vd. có món chay); null = không ràng buộc.</param>
        public record Person(int Id, string Name, double Lat, double Lng, double RadiusKm, int? MaxPrice,
            IReadOnlySet<string> Types, IReadOnlyDictionary<int, double>? Relevance, IReadOnlySet<int>? Must);

        public record Candidate(int Id, string Name, double Lat, double Lng, double? Rating, int Reviews, int? PriceMin,
            IReadOnlyCollection<string> Types);

        public record Share(int PersonId, double Km, double Relevance, double Satisfaction);
        public record Pick(Candidate Place, double Score, List<Share> Shares);
        public enum Limit { Distance, Price, Must }
        /// <summary>Nới đúng một điều kiện của một người thì có thêm [Count] nơi hợp.</summary>
        public record Relax(Person Who, Limit What, int Count);

        public static double Km(Person p, Candidate c) => PlaceMath.DistanceKm(p.Lat, p.Lng, c.Lat, c.Lng);

        public static bool Feasible(Person p, Candidate c, Limit? ignore = null) =>
            Km(p, c) <= (ignore == Limit.Distance ? MaxRadiusKm : p.RadiusKm)
            && (ignore == Limit.Price || p.MaxPrice == null || c.PriceMin == null || c.PriceMin < p.MaxPrice)
            && (ignore == Limit.Must || p.Must == null || p.Must.Contains(c.Id));

        /// <summary>Mức khớp nhu cầu: món / không gian nếu có nói, không thì theo loại hình; không nêu gì thì trung tính.</summary>
        public static double Relevance(Person p, Candidate c) =>
            p.Relevance != null ? p.Relevance.GetValueOrDefault(c.Id)
            : p.Types.Count > 0 ? (c.Types.Any(p.Types.Contains) ? 1 : 0)
            : 0.6;

        public static Share ShareOf(Person p, Candidate c)
        {
            double km = Km(p, c), rel = Relevance(p, c);
            return new Share(p.Id, km, rel, 0.7 * rel + 0.3 * (1 - Math.Min(km / p.RadiusKm, 1)));
        }

        /// <summary>Tối đa [n] nơi, nơi đầu là phương án tốt nhất cho cả nhóm.</summary>
        public static List<Pick> Choose(IReadOnlyList<Person> people, IEnumerable<Candidate> places, int n = 3,
            double wMean = WMean, double wLeast = WLeast, double wQuality = WQuality)
        {
            var picks = new List<Pick>();
            if (people.Count == 0) return picks;
            var pool = places.Where(c => people.All(p => Feasible(p, c)))
                .Select(c => (C: c, S: people.Select(p => ShareOf(p, c)).ToList()))
                // Không ai được đúng ý thì không đem ra gợi ý
                .Where(x => x.S.Any(s => s.Relevance >= Fit)).ToList();
            var got = new double[people.Count];   // tổng mức hài lòng đã nhận từ các nơi đã chọn
            while (picks.Count < n && pool.Count > 0)
            {
                var w = got.Select(g => 1 / (1 + g)).ToArray();
                var wSum = w.Sum();
                double Score((Candidate C, List<Share> S) x) =>
                    wMean * x.S.Select((s, i) => w[i] * s.Satisfaction).Sum() / wSum
                    + wLeast * x.S.Min(s => s.Satisfaction)
                    + wQuality * PlaceMath.Quality(x.C.Rating, x.C.Reviews);
                var turn = pool;
                if (picks.Count > 0)
                {
                    var unmet = people.Select((_, i) => i).Where(i => picks.All(p => p.Shares[i].Relevance < Fit)).ToList();
                    int Helps((Candidate C, List<Share> S) x) => unmet.Count(i => x.S[i].Relevance >= Fit);
                    var most = pool.Max(Helps);
                    if (most > 0) turn = pool.Where(x => Helps(x) == most).ToList();
                }
                var best = turn.OrderByDescending(Score).ThenBy(x => x.C.Id).First();
                picks.Add(new Pick(best.C, Score(best), best.S));
                for (var i = 0; i < got.Length; i++) got[i] += best.S[i].Satisfaction;
                // Hai chi nhánh cùng tên không tính là hai lựa chọn
                var name = VnText.Fold(best.C.Name);
                pool.RemoveAll(x => x.C.Id == best.C.Id || VnText.Fold(x.C.Name) == name);
            }
            return picks;
        }

        /// <summary>Không có nơi chung: nới điều kiện nào của ai thì mở ra nhiều lựa chọn nhất; null nếu nới một điều kiện vẫn chưa đủ.</summary>
        public static Relax? BestRelax(IReadOnlyList<Person> people, IReadOnlyCollection<Candidate> places)
        {
            Relax? best = null;
            foreach (var who in people)
                foreach (var what in Enum.GetValues<Limit>())
                {
                    if (what == Limit.Price && who.MaxPrice == null || what == Limit.Must && who.Must == null
                        || what == Limit.Distance && who.RadiusKm >= MaxRadiusKm) continue;
                    var count = places.Count(c => people.All(p => Feasible(p, c, p.Id == who.Id ? what : null)));
                    if (count > (best?.Count ?? 0)) best = new Relax(who, what, count);
                }
            return best;
        }
    }
}
