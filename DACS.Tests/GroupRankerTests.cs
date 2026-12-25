using DACS.Helpers;
using static DACS.Helpers.GroupRanker;

namespace DACS.Tests;

public class GroupRankerTests
{
    // 0,009 độ vĩ ≈ 1 km
    private static Candidate C(int id, double km = 0, double rating = 4.5, int? price = 50_000, string type = "restaurant", string? name = null) =>
        new(id, name ?? $"Quán {id}", 10.78 + km * 0.009, 106.7, rating, 500, price, new[] { type });

    private static Person P(int id, double km = 0, double radius = 15, int? max = null, Dictionary<int, double>? rel = null,
        string[]? types = null, int[]? must = null) =>
        new(id, $"P{id}", 10.78 + km * 0.009, 106.7, radius, max, (types ?? []).ToHashSet(), rel, must?.ToHashSet());

    private static Dictionary<int, double> Rel(params (int, double)[] xs) => xs.ToDictionary(x => x.Item1, x => x.Item2);

    [Fact]
    public void Nơi_ngoài_tầm_của_một_người_bị_loại_dù_rất_hợp_người_khác()
    {
        var walker = P(1, km: 0, radius: 5, rel: Rel((1, 1), (2, 1)));
        var rider = P(2, km: 10, radius: 15, rel: Rel((1, 1), (2, 1)));
        var picks = Choose([walker, rider], [C(1, km: 9), C(2, km: 4)]);
        Assert.Equal([2], picks.Select(p => p.Place.Id));
    }

    [Fact]
    public void Giá_tối_đa_của_người_ít_tiền_nhất_được_tôn_trọng()
    {
        var picks = Choose([P(1, max: 150_000), P(2)], [C(1, price: 200_000), C(2, price: 100_000), C(3, price: null)]);
        Assert.DoesNotContain(picks, p => p.Place.Id == 1);
        Assert.Contains(picks, p => p.Place.Id == 3);                // chưa rõ giá thì không loại oan
    }

    [Fact]
    public void Ăn_chay_chỉ_nhận_nơi_trong_danh_sách_bắt_buộc()
    {
        var picks = Choose([P(1, must: [2]), P(2, rel: Rel((1, 1), (2, 0.6)))], [C(1), C(2)]);
        Assert.Equal([2], picks.Select(p => p.Place.Id));
    }

    [Fact]
    public void Người_thiểu_số_có_ít_nhất_một_lựa_chọn_đúng_ý()
    {
        // Ba người thích phở (quán 1–4), một người thích lẩu (quán 5)
        var pho = Rel((1, 1), (2, 0.98), (3, 0.96), (4, 0.94));
        Person[] people = [P(1, rel: pho), P(2, rel: pho), P(3, rel: pho), P(4, rel: Rel((5, 1)))];
        var places = Enumerable.Range(1, 5).Select(i => C(i)).ToList();
        var picks = Choose(people, places);
        Assert.Equal(1, picks[0].Place.Id);                           // số đông được ưu tiên trước
        Assert.Contains(picks, p => p.Place.Id == 5);
        // Lấy 3 nơi điểm trung bình cao nhất thì người thứ tư trắng tay
        var naive = places.OrderByDescending(c => people.Average(p => Relevance(p, c))).Take(3);
        Assert.DoesNotContain(naive, c => c.Id == 5);
    }

    [Fact]
    public void Quán_dung_hoà_thắng_quán_chỉ_hợp_một_người()
    {
        Person[] people = [P(1, rel: Rel((1, 1), (3, 0.7))), P(2, rel: Rel((2, 1), (3, 0.7)))];
        Assert.Equal(3, Choose(people, [C(1), C(2), C(3)])[0].Place.Id);
    }

    [Fact]
    public void Không_gợi_ý_nơi_chẳng_ai_muốn_và_không_lặp_chi_nhánh()
    {
        Person[] people = [P(1, rel: Rel((1, 1), (2, 0.9))), P(2, rel: Rel((1, 1), (2, 0.9)))];
        var picks = Choose(people, [C(1, name: "Phở Ông A"), C(2, name: "PHO ONG A"), C(3)]);
        Assert.Equal([1], picks.Select(p => p.Place.Id));
    }

    [Fact]
    public void Kết_quả_không_đổi_khi_đảo_thứ_tự_quán()
    {
        Person[] people = [P(1), P(2, km: 3)];
        var places = Enumerable.Range(1, 20).Select(i => C(i, km: i % 7)).ToList();
        Assert.Equal(Choose(people, places).Select(p => p.Place.Id), Choose(people, Enumerable.Reverse(places)).Select(p => p.Place.Id));
    }

    [Fact]
    public void Chỉ_ra_đúng_điều_kiện_đang_chặn_cả_nhóm()
    {
        Person[] people = [P(1, km: 0, radius: 5), P(2, km: 12, radius: 15)];
        var r = BestRelax(people, [C(1, km: 14), C(2, km: 16)]);
        Assert.NotNull(r);
        Assert.Equal((1, Limit.Distance, 2), (r.Who.Id, r.What, r.Count));
        Assert.Null(BestRelax([P(1, km: 0, radius: 5), P(2, km: 200, radius: 5)], [C(1, km: 100)]));
    }

    [Fact]
    public void Nhóm_rỗng_hoặc_không_có_quán_thì_trả_rỗng()
    {
        Assert.Empty(Choose([], [C(1)]));
        Assert.Empty(Choose([P(1)], []));
    }
}
