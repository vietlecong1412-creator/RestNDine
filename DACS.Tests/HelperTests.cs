using DACS.Helpers;
using DACS.Models;
using DACS.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.WebUtilities;
using Microsoft.Extensions.Configuration;

namespace DACS.Tests;

public class HelperTests
{
    [Theory]
    [InlineData("lẩu dưới 200k cho 5 người", 200_000)]
    [InlineData("khách sạn tối đa 1,5 triệu", 1_500_000)]
    [InlineData("quán cà phê không quá 50 nghìn", 50_000)]
    [InlineData("pho ngon duoi 100", 100_000)]
    [InlineData("quán yên tĩnh", null)]
    [InlineData("tối đa 1.500.000đ", 1_500_000)]
    [InlineData("dưới 200.000", 200_000)]
    [InlineData("lẩu cho nhóm dưới 6 người", null)]
    [InlineData("quán cách dưới 1,5 km", null)]
    [InlineData("tối đa 10 người, dưới 300k", 300_000)]
    public void Đọc_giá_tối_đa_trong_câu(string text, int? expected) => Assert.Equal(expected, AskQuery.MaxPriceVnd(text));

    [Theory]
    [InlineData("khách sạn gần trung tâm giá rẻ", "hotel")]
    [InlineData("chơi bi-a", "entertainment")]
    [InlineData("barber shop", "")]
    [InlineData("phở bò ngon gần đây", "")]
    public void Nhận_loại_hình_trong_câu(string text, string expected) => Assert.Equal(expected, string.Join(",", AskQuery.PlaceTypes(text)));

    [Fact]
    public void Bỏ_dấu_tiếng_Việt_kể_cả_chữ_đ_và_dấu_tổ_hợp()
    {
        Assert.Equal("pho da dieu", VnText.Fold("Phở Đà Điểu"));
        Assert.Equal("pho", VnText.Fold("phở".Normalize(System.Text.NormalizationForm.FormD)));
        Assert.Equal("", VnText.Fold(null));
    }

    [Fact]
    public void Khoảng_cách_Bến_Thành_đến_Landmark_81_khoảng_3_7_km() =>
        Assert.InRange(PlaceMath.DistanceKm(10.7725, 106.6980, 10.7951, 106.7218), 3.4, 3.9);

    [Theory]
    [InlineData(50_000, null, 1)]
    [InlineData(100_000, 200_000, 2)]
    [InlineData(null, 400_000, 3)]
    [InlineData(500_000, null, 4)]
    [InlineData(null, null, null)]
    public void Mức_giá(int? min, int? max, int? level) => Assert.Equal(level, PlaceMath.PriceLevel(min, max));

    [Fact]
    public void Năm_sao_ít_lượt_không_hơn_quán_bốn_rưỡi_nhiều_lượt()
    {
        Assert.True(PlaceMath.Quality(5, 2) < PlaceMath.Quality(4.5, 800));
        Assert.Equal(0.5, PlaceMath.Quality(null, 0), 6);
        Assert.InRange(PlaceMath.Quality(1, 100_000), 0, 0.001);
    }

    [Fact]
    public void Điểm_gộp_Google_và_app()
    {
        Assert.Equal((4.0, 2), PlaceMath.Combined("""{"5":1}""", null, null, 3, 1));
        Assert.Equal((null, 0), PlaceMath.Combined("không phải JSON", null, null, 0, 0));
    }

    private static VnPayService Pay() => new(new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
    {
        ["VnPay:TmnCode"] = "TEST", ["VnPay:HashSecret"] = "khoa-thu-nghiem", ["VnPay:BaseUrl"] = "https://example.test/pay",
    }).Build());

    private static Dictionary<string, Microsoft.Extensions.Primitives.StringValues> SignedQuery()
    {
        var url = Pay().CreatePaymentUrl(new DefaultHttpContext(),
            new VnPayPaymentRequest { OrderId = "DH1", Amount = 200_000, OrderInfo = "Banner quán phở", CreatedAt = new DateTime(2026, 12, 25) });
        return QueryHelpers.ParseQuery(new Uri(url).Query);
    }

    [Fact]
    public void VNPay_chữ_ký_đúng_thì_nhận() => Assert.True(Pay().ValidateSignature(new QueryCollection(SignedQuery()), out _));

    [Fact]
    public void VNPay_sửa_số_tiền_thì_từ_chối()
    {
        var q = SignedQuery();
        q["vnp_Amount"] = "100";
        Assert.False(Pay().ValidateSignature(new QueryCollection(q), out _));
    }
}
