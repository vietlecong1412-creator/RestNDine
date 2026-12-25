using System.Text.Json;
using System.Text.RegularExpressions;
using DACS.Helpers;
using DACS.Models;
using Xunit.Abstractions;
using static DACS.Helpers.GroupRanker;

namespace DACS.Tests;

/// <summary>
/// Thí nghiệm cho báo cáo: so cách chọn của GroupRanker với bốn cách đơn giản hơn và với chính nó khi bỏ bớt từng phần, trên quán thật và nhóm sinh ngẫu nhiên (cố định hạt giống).
/// Chạy: curl localhost:5229/api/places -o places.json; ROOM_STUDY=places.json dotnet test DACS.Tests --filter GroupStrategyStudy --logger "console;verbosity=detailed"
/// Không có biến ROOM_STUDY thì bỏ qua phần đo.
/// </summary>
public class GroupStrategyStudy(ITestOutputHelper output)
{
    private static readonly string[] Dishes = ["phở", "bún", "lẩu", "nướng", "cơm", "chay", "pizza", "hải sản", "cà phê", "trà", "bánh mì", "sushi", "ốc", "nhà hàng"];
    private static readonly (double Lat, double Lng)[] Areas = [(10.7757, 106.7004), (10.7836, 106.6870), (10.7592, 106.7049), (10.7540, 106.6634),
        (10.7340, 106.7218), (10.7746, 106.6679), (10.8106, 106.7091), (10.7992, 106.6803), (10.8015, 106.6526), (10.8387, 106.6653)];
    private static readonly double[] Radii = [5, 8, 15, 15, 15, 30];
    private static readonly int?[] Budgets = [null, null, 100_000, 150_000, 200_000, 300_000];

    [Fact]
    public void So_sánh_các_cách_gộp_ý_kiến()
    {
        if (Environment.GetEnvironmentVariable("ROOM_STUDY") is not { Length: > 0 } file) return;
        var dtos = JsonSerializer.Deserialize<List<PlaceListItemDto>>(File.ReadAllText(file), JsonSerializerOptions.Web)!
            .Where(p => p.Categories.All(c => c.Slug != "hotel")).ToList();
        var places = dtos.Select(p => new Candidate(p.Id, p.Name, p.Latitude, p.Longitude, p.Rating, p.ReviewCount, p.PriceMin, p.Categories.Select(c => c.Slug).ToList())).ToList();
        var taste = Dishes.ToDictionary(d => d, d => (IReadOnlyDictionary<int, double>)dtos
            .Where(p => $" {Regex.Replace(p.Name.Normalize().ToLowerInvariant(), @"\W+", " ")} ".Contains($" {d} ")).ToDictionary(p => p.Id, _ => 1.0));

        var rnd = new Random(2026);
        // Mọi cách đều bỏ chi nhánh trùng tên như Choose, để cùng đưa ra ba lựa chọn khác nhau
        static List<Candidate> Top(IEnumerable<Candidate> sorted) => sorted.DistinctBy(c => VnText.Fold(c.Name)).Take(3).ToList();
        var ways = new (string Name, Func<List<Person>, List<Candidate>, List<Candidate>> Pick)[]
        {
            ("Gần điểm giữa nhất", (g, pool) => Top(pool.OrderBy(c => PlaceMath.DistanceKm(g.Average(p => p.Lat), g.Average(p => p.Lng), c.Lat, c.Lng)))),
            ("Điểm sao cao nhất", (g, pool) => Top(pool.OrderByDescending(c => PlaceMath.Quality(c.Rating, c.Reviews)))),
            ("Chỉ trung bình", (g, pool) => Top(pool.OrderByDescending(c => g.Average(p => ShareOf(p, c).Satisfaction)))),
            ("Chỉ người thiệt nhất", (g, pool) => Top(pool.OrderByDescending(c => g.Min(p => ShareOf(p, c).Satisfaction)))),
            ("Bỏ cả trọng số lẫn ưu tiên", (g, pool) => Greedy(g, pool, Weight.None, 9)),
            ("Chỉ thêm trọng số", (g, pool) => Greedy(g, pool, Weight.Satisfaction, 9)),
            ("Chỉ thêm ưu tiên người chưa đúng ý", (g, pool) => Greedy(g, pool, Weight.None, 1)),
            ("RestNDine", (g, pool) => Choose(g, pool).Select(p => p.Place).ToList()),
            ("Thử: trọng số chỉ tính lúc đúng ý", (g, pool) => Greedy(g, pool, Weight.Fit, 1)),
            ("Bản cũ: chỉ ưu tiên ở chỗ cuối", (g, pool) => Greedy(g, pool, Weight.Satisfaction, 2)),
        };
        var sums = ways.ToDictionary(w => w.Name, _ => new double[8]);
        int groups = 0, empty = 0;
        while (groups < 1000)
        {
            var g = Enumerable.Range(1, rnd.Next(3, 7)).Select(i =>
            {
                var a = Areas[rnd.Next(Areas.Length)];
                return new Person(i, $"P{i}", a.Lat, a.Lng, Radii[rnd.Next(Radii.Length)], Budgets[rnd.Next(Budgets.Length)],
                    new HashSet<string>(), taste[Dishes[rnd.Next(Dishes.Length)]], null);
            }).ToList();
            var pool = places.Where(c => g.All(p => Feasible(p, c)) && g.Any(p => Relevance(p, c) >= Fit)).ToList();
            if (Top(pool).Count < 3) { empty++; continue; }
            groups++;
            Assert.Equal(Choose(g, pool).Select(p => p.Place.Id), Greedy(g, pool, Weight.Satisfaction, 1).Select(c => c.Id));
            foreach (var (name, pick) in ways)
            {
                var got = pick(g, pool);
                var first = g.Select(p => ShareOf(p, got[0]).Satisfaction).ToList();
                var s = sums[name];
                s[0] += first.Average();
                s[1] += first.Min();
                var served = g.Count(p => got.Any(c => Relevance(p, c) >= Fit));
                s[2] += served / (double)g.Count;
                s[3] += served == g.Count ? 1 : 0;
                s[4] += got.Average(c => PlaceMath.Quality(c.Rating, c.Reviews) * 2 + 3);
                // Bỏ phiếu: mỗi người chọn nơi mình hài lòng nhất; bằng phiếu thì nơi đứng trước thắng như CloseAsync
                var ballots = g.Select(p => got.MaxBy(c => ShareOf(p, c).Satisfaction)!.Id).ToLookup(id => id);
                var win = got.OrderByDescending(c => ballots[c.Id].Count()).First();
                s[5] += g.Average(p => ShareOf(p, win).Satisfaction);
                s[6] += g.Min(p => ShareOf(p, win).Satisfaction);
                s[7] += g.Average(p => Relevance(p, win) >= Fit ? 1 : 0);
            }
        }
        output.WriteLine($"{places.Count} nơi, {groups} nhóm, bỏ {empty} nhóm có dưới 3 nơi chung");
        output.WriteLine("cách | nơi đầu: hài lòng TB | nơi đầu: người thiệt nhất | người có >=1 nơi đúng ý | nhóm ai cũng có nơi đúng ý | sao TB | quán được bầu: TB | thiệt nhất | người đúng ý");
        foreach (var (name, s) in sums)
            output.WriteLine($"{name} | {s[0] / groups:0.000} | {s[1] / groups:0.000} | {s[2] / groups:P1} | {s[3] / groups:P1} | {s[4] / groups:0.00} | {s[5] / groups:0.000} | {s[6] / groups:0.000} | {s[7] / groups:P1}");
        Assert.True(sums["RestNDine"][2] >= sums["Chỉ trung bình"][2]);
    }

    private enum Weight { None, Satisfaction, Fit }

    /// <summary>Bản của GroupRanker.Choose bật tắt được từng phần; phép so ở trên bảo đảm bản đủ phần cho đúng kết quả của Choose.</summary>
    private static List<Candidate> Greedy(List<Person> g, List<Candidate> places, Weight weight, int reserveFrom)
    {
        var pool = places.Select(c => (C: c, S: g.Select(p => ShareOf(p, c)).ToList())).ToList();
        var got = new double[g.Count];
        var met = new bool[g.Count];
        var picks = new List<Candidate>();
        while (picks.Count < 3 && pool.Count > 0)
        {
            var w = got.Select(x => 1 / (1 + x)).ToArray();
            var turn = pool;
            int Helps(List<Share> s) => s.Where((x, i) => !met[i] && x.Relevance >= Fit).Count();
            if (picks.Count >= reserveFrom && pool.Max(x => Helps(x.S)) is > 0 and var most) turn = pool.Where(x => Helps(x.S) == most).ToList();
            var best = turn.OrderByDescending(x => WMean * x.S.Select((s, i) => w[i] * s.Satisfaction).Sum() / w.Sum()
                + WLeast * x.S.Min(s => s.Satisfaction) + WQuality * PlaceMath.Quality(x.C.Rating, x.C.Reviews)).ThenBy(x => x.C.Id).First();
            picks.Add(best.C);
            for (var i = 0; i < got.Length; i++)
            {
                met[i] |= best.S[i].Relevance >= Fit;
                got[i] += weight == Weight.None ? 0 : weight == Weight.Satisfaction ? best.S[i].Satisfaction : best.S[i].Relevance >= Fit ? best.S[i].Relevance : 0;
            }
            pool.RemoveAll(x => VnText.Fold(x.C.Name) == VnText.Fold(best.C.Name));
        }
        return picks;
    }
}
