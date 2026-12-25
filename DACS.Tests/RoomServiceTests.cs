using DACS.Data;
using DACS.Models;
using DACS.Repositories;
using DACS.Services;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace DACS.Tests;

/// <summary>Chạy trên SQLite trong bộ nhớ: có ràng buộc duy nhất, khoá ngoại và UPDATE thật, không cần SQL Server.</summary>
public sealed class RoomServiceTests : IDisposable
{
    private readonly SqliteConnection _cn = new("DataSource=:memory:");
    private readonly FakeAi _ai = new();

    public RoomServiceTests()
    {
        _cn.Open();
        using var db = Db();
        db.Database.EnsureCreated();
    }

    public void Dispose() => _cn.Dispose();

    private ApplicationDbContext Db() => new(new DbContextOptionsBuilder<ApplicationDbContext>().UseSqlite(_cn).Options);
    // Mỗi lời gọi một DbContext như một yêu cầu HTTP riêng
    private RoomService Svc() => new(Db(), new FakePlaces(), _ai);

    private async Task<(string Code, string Host, string Guest)> ReadyRoomAsync(string hostNeed = "phở", string guestNeed = "lẩu")
    {
        var (code, host) = await Svc().CreateAsync("Ăn tối", "An");
        var guest = await Svc().JoinAsync(code, "Bình");
        await Svc().SetNeedAsync(code, host, hostNeed, "motorbike", 10.78, 106.70);
        await Svc().SetNeedAsync(code, guest, guestNeed, "motorbike", 10.79, 106.70);
        return (code, host, guest);
    }

    private static async Task<int> Status(Func<Task> act) => (await Assert.ThrowsAsync<RoomException>(act)).Status;

    [Fact]
    public async Task Đi_hết_vòng_đời_từ_tạo_phòng_đến_chốt_quán()
    {
        var (code, host, guest) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        var v = await Svc().ViewAsync(code, host);
        Assert.Equal(RoomStatus.Voting, v.Status);
        Assert.Contains(v.Picks, p => p.Place.Name == "Phở Hoà");
        Assert.Contains(v.Picks, p => p.Place.Name == "Lẩu Dê");

        var lau = v.Picks.Single(p => p.Place.Name == "Lẩu Dê").Place.PlaceId;
        await Svc().VoteAsync(code, host, lau, v.Round);
        await Svc().VoteAsync(code, guest, lau, v.Round);
        await Svc().VoteAsync(code, guest, lau, v.Round);             // bấm hai lần vẫn là một phiếu
        v = await Svc().ViewAsync(code, guest);
        Assert.Equal(2, v.Picks.Single(p => p.Place.PlaceId == lau).Votes);

        await Svc().CloseAsync(code, host, v.Round);
        v = await Svc().ViewAsync(code, guest);
        Assert.Equal((RoomStatus.Closed, lau), (v.Status, v.ChosenPlaceId!.Value));
        Assert.Equal(409, await Status(() => Svc().VoteAsync(code, guest, lau, v.Round)));
        Assert.Equal(409, await Status(() => Svc().JoinAsync(code, "Chi")));
    }

    [Fact]
    public async Task Đổi_ý_thì_phiếu_chuyển_sang_quán_mới()
    {
        var (code, host, guest) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        var v = await Svc().ViewAsync(code, guest);
        await Svc().VoteAsync(code, guest, v.Picks[0].Place.PlaceId, v.Round);
        await Svc().VoteAsync(code, guest, v.Picks[1].Place.PlaceId, v.Round);
        v = await Svc().ViewAsync(code, guest);
        Assert.Equal([0, 1], v.Picks.Take(2).Select(p => p.Votes));
    }

    [Fact]
    public async Task Gợi_ý_lại_thì_phiếu_vòng_cũ_hết_hiệu_lực()
    {
        var (code, host, guest) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        var old = await Svc().ViewAsync(code, guest);
        await Svc().VoteAsync(code, guest, old.Picks[0].Place.PlaceId, old.Round);
        await Svc().SetNeedAsync(code, guest, "phở", "motorbike", 10.79, 106.70);
        Assert.True((await Svc().ViewAsync(code, host)).Stale);
        await Svc().SuggestAsync(code, host);
        var now = await Svc().ViewAsync(code, guest);
        Assert.False(now.Stale);
        Assert.All(now.Picks, p => Assert.Equal(0, p.Votes));
        Assert.Equal(409, await Status(() => Svc().VoteAsync(code, guest, old.Picks[0].Place.PlaceId, old.Round)));
    }

    [Fact]
    public async Task Hai_lần_bấm_tìm_quán_cùng_lúc_chỉ_một_lần_được_ghi()
    {
        var (code, host, _) = await ReadyRoomAsync();
        // Lần bấm thứ hai chen vào đúng lúc lần thứ nhất đang chờ AI
        _ai.OnSearch = async () => { _ai.OnSearch = null; await Svc().SuggestAsync(code, host); };
        Assert.Equal(409, await Status(() => Svc().SuggestAsync(code, host)));
        Assert.Equal(1, (await Svc().ViewAsync(code, host)).Round);
    }

    [Fact]
    public async Task Chốt_quán_khi_đang_tìm_lại_thì_phòng_không_bị_mở_lại()
    {
        var (code, host, guest) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        var v = await Svc().ViewAsync(code, guest);
        await Svc().VoteAsync(code, guest, v.Picks[0].Place.PlaceId, v.Round);
        _ai.OnSearch = async () => { _ai.OnSearch = null; await Svc().CloseAsync(code, host, 1); };
        Assert.Equal(409, await Status(() => Svc().SuggestAsync(code, host)));
        Assert.Equal(RoomStatus.Closed, (await Svc().ViewAsync(code, host)).Status);
    }

    [Fact]
    public async Task Chỉ_người_tạo_phòng_được_tìm_và_chốt()
    {
        var (code, host, guest) = await ReadyRoomAsync();
        Assert.Equal(403, await Status(() => Svc().SuggestAsync(code, guest)));
        await Svc().SuggestAsync(code, host);
        Assert.Equal(403, await Status(() => Svc().CloseAsync(code, guest, 1)));
        Assert.Equal(401, await Status(() => Svc().VoteAsync(code, "mã giả", 1, 1)));
        Assert.Equal(400, await Status(() => Svc().VoteAsync(code, guest, 999, 1)));
    }

    [Fact]
    public async Task Người_ngoài_không_thấy_nhu_cầu_và_không_ai_thấy_toạ_độ_người_khác()
    {
        var (code, host, guest) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        var outsider = await Svc().ViewAsync(code, null);
        Assert.Null(outsider.Me);
        Assert.Empty(outsider.Picks);
        Assert.All(outsider.Members, m => Assert.Null(m.Need));
        var json = System.Text.Json.JsonSerializer.Serialize(await Svc().ViewAsync(code, guest));
        Assert.DoesNotContain("\"Lat\":10.78,\"Lng\":106.7,\"VotePlaceId\"", json);   // toạ độ xuất phát của An
        Assert.DoesNotContain(RoomService.Hash(host), json);
    }

    [Fact]
    public async Task Vị_trí_được_làm_tròn_trước_khi_lưu()
    {
        var (code, host) = await Svc().CreateAsync(null, "An");
        await Svc().SetNeedAsync(code, host, "phở", "walk", 10.776543, 106.701234);
        var me = (await Svc().ViewAsync(code, host)).Me!;
        Assert.Equal((10.78, 106.70), (me.Lat!.Value, me.Lng!.Value));
    }

    [Fact]
    public async Task Trùng_tên_và_quá_số_người_bị_từ_chối()
    {
        var (code, _) = await Svc().CreateAsync(null, "An");
        Assert.Equal(409, await Status(() => Svc().JoinAsync(code, "an")));
        Assert.Equal(400, await Status(() => Svc().JoinAsync(code, "   ")));
        for (var i = 2; i <= RoomService.MaxMembers; i++) await Svc().JoinAsync(code, $"Bạn {i}");
        Assert.Equal(409, await Status(() => Svc().JoinAsync(code, "Người thừa")));
    }

    [Fact]
    public async Task Phòng_hết_hạn_thì_không_vào_được_và_bị_xoá_cùng_thành_viên()
    {
        var (code, host) = await Svc().CreateAsync(null, "An");
        using (var db = Db()) await db.GroupRooms.ExecuteUpdateAsync(s => s.SetProperty(r => r.ExpiresAt, DateTime.UtcNow.AddMinutes(-1)));
        Assert.Equal(404, await Status(() => Svc().ViewAsync(code, host)));
        Assert.False(await Svc().IsMemberAsync(code, host));
        await Svc().CreateAsync(null, "Chi");
        using var check = Db();
        Assert.Equal((1, 1), (await check.GroupRooms.CountAsync(), await check.GroupMembers.CountAsync()));
    }

    [Fact]
    public async Task AI_tắt_vẫn_gợi_ý_được_theo_từ_khoá_và_báo_cho_nhóm()
    {
        _ai.Off = true;
        var (code, host, _) = await ReadyRoomAsync("phở dưới 100k", "phở");
        await Svc().SuggestAsync(code, host);
        var v = await Svc().ViewAsync(code, host);
        Assert.Equal("Phở Hoà", v.Picks[0].Place.Name);
        Assert.Contains(v.Notes, n => n.Contains("AI đang tắt"));
    }

    [Fact]
    public async Task AI_tắt_và_câu_không_nêu_món_thì_vẫn_có_gợi_ý()
    {
        _ai.Off = true;
        var (code, host, _) = await ReadyRoomAsync("quán ngon giá rẻ dưới 100k", "ăn uống gần đây");
        await Svc().SuggestAsync(code, host);
        Assert.NotEmpty((await Svc().ViewAsync(code, host)).Picks);
    }

    [Fact]
    public async Task Chưa_có_phiếu_thì_không_chốt_được_và_người_ngoài_không_thấy_quán_đã_chốt()
    {
        var (code, host, _) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        Assert.Equal(409, await Status(() => Svc().CloseAsync(code, host, 1)));
        var pick = (await Svc().ViewAsync(code, host)).Picks[0].Place.PlaceId;
        await Svc().VoteAsync(code, host, pick, 1);
        await Svc().CloseAsync(code, host, 1);
        Assert.Equal(pick, (await Svc().ViewAsync(code, host)).ChosenPlaceId);
        Assert.Null((await Svc().ViewAsync(code, null)).ChosenPlaceId);
    }

    [Fact]
    public async Task Câu_có_chữ_hoặc_thì_nơi_đáp_ứng_một_vế_là_đúng_ý()
    {
        var (code, host, _) = await ReadyRoomAsync("phở hoặc lẩu", "phở hoặc lẩu");
        await Svc().SuggestAsync(code, host);
        var names = (await Svc().ViewAsync(code, host)).Picks.Select(p => p.Place.Name).ToList();
        Assert.Contains("Phở Hoà", names);
        Assert.Contains("Lẩu Dê", names);
    }

    [Fact]
    public async Task Vùng_chung_chỉ_có_nơi_khớp_kém_thì_không_khen_là_đúng_ý()
    {
        _ai.Fit = 0.2;
        var (code, host, _) = await ReadyRoomAsync();
        await Svc().SuggestAsync(code, host);
        Assert.Empty((await Svc().ViewAsync(code, host)).Picks);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]   // AI tắt cũng không được đưa người ăn chay tới quán mặn
    public async Task Ăn_chay_là_điều_kiện_bắt_buộc(bool aiOff)
    {
        _ai.Off = aiOff;
        var (code, host, _) = await ReadyRoomAsync("mình ăn chay", "lẩu");
        await Svc().SuggestAsync(code, host);
        var v = await Svc().ViewAsync(code, host);
        Assert.Equal(["Lẩu Chay An Lạc"], v.Picks.Select(p => p.Place.Name));
    }

    [Theory]
    [InlineData("mình ăn chay", true)]
    [InlineData("minh an chay truong", true)]
    [InlineData("quán chay gần đây", true)]
    [InlineData("mình chạy xe máy, ăn phở", false)]
    [InlineData("minh chay xe may", false)]
    [InlineData("mình không ăn chay", false)]
    [InlineData("mình không thích đồ chay", false)]
    [InlineData("mình không ăn được món chay", false)]
    [InlineData("không ăn mặn, chỉ ăn chay", true)]
    [InlineData("hủ tiếu chay", true)]
    [InlineData("nhà hàng chay yên tĩnh", true)]
    [InlineData("mình chay trường", true)]
    [InlineData("đồ vegan", true)]
    [InlineData("tránh quán chay nhé", false)]
    [InlineData("đừng chọn đồ chay", false)]
    [InlineData("dùng món chay", true)]
    [InlineData("ăn chay không quen", false)]
    [InlineData("không quá 100k quán chay", true)]
    [InlineData("không gian yên tĩnh, món chay", true)]
    [InlineData("quan chay gan day", true)]
    [InlineData(null, false)]
    public void Nhận_ra_ăn_chay_mà_không_nhầm_với_chạy_xe(string? text, bool expected) =>
        Assert.Equal(expected, RoomService.WantsVegetarian(text));

    private sealed class FakeAi : IRoomAi
    {
        public bool Off;
        public double? Fit;
        public Func<Task>? OnSearch;

        public Task<RoomNeed?> UnderstandAsync(string text, CancellationToken ct = default) =>
            Task.FromResult(Off ? null : new RoomNeed(text, new(), null, false, true));

        public async Task<List<RoomHit>?> SearchAsync(string query, IReadOnlyCollection<int> allowed, CancellationToken ct = default)
        {
            if (OnSearch != null) await OnSearch();
            if (Off) return null;
            var key = DACS.Helpers.VnText.Fold(query).Split(' ')[^1];
            return FakePlaces.All.Where(p => allowed.Contains(p.Id) && p.SearchText.Contains(key)).Select(p => new RoomHit(p.Id, 1, null, true, Fit)).ToList();
        }
    }

    private sealed class FakePlaces : IPlaceRepository
    {
        public static readonly List<PlaceListItemDto> All =
        [
            New(1, "Phở Hoà", "pho hoa pho bo"), New(2, "Lẩu Dê", "lau de lau"), New(3, "Lẩu Chay An Lạc", "lau chay an lac chay lau"),
            New(4, "Khách sạn Sao", "khach san sao", "hotel"),
        ];

        private static PlaceListItemDto New(int id, string name, string search, string type = "restaurant") => new()
        {
            Id = id, Name = name, SearchText = search, Latitude = 10.785, Longitude = 106.70, Rating = id == 3 ? 4.0 : 4.5, ReviewCount = 300, PriceMin = 50_000,
            Categories = [new() { Slug = type }],
        };

        public Task<IReadOnlyList<PlaceListItemDto>> GetApprovedListAsync() => Task.FromResult<IReadOnlyList<PlaceListItemDto>>(All);
        public Task<IEnumerable<Place>> GetAllAsync() => throw new NotSupportedException();
        public Task<IEnumerable<PlaceMapDto>> GetApprovedForMapAsync() => throw new NotSupportedException();
        public Task<IEnumerable<Place>> GetByOwnerIdAsync(string ownerId) => throw new NotSupportedException();
        public Task<Place?> GetByIdAsync(int id) => throw new NotSupportedException();
        public Task AddAsync(Place place) => throw new NotSupportedException();
        public Task UpdateAsync(Place place) => throw new NotSupportedException();
        public Task DeleteAsync(int id) => throw new NotSupportedException();
        public void InvalidatePlaceCaches() { }
    }
}
