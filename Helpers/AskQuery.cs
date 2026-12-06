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

        /// <summary>Tự kiểm khi chạy ở chế độ Debug (Program.cs), vì dự án không có bộ test C#.</summary>
        public static void SelfCheck()
        {
            System.Diagnostics.Debug.Assert(MaxPriceVnd("lẩu dưới 200k cho 5 người") == 200_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("khách sạn tối đa 1,5 triệu") == 1_500_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("quán cà phê không quá 50 nghìn") == 50_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("phở ngon dưới 100") == 100_000);
            System.Diagnostics.Debug.Assert(MaxPriceVnd("quán yên tĩnh") == null);
        }
    }
}
