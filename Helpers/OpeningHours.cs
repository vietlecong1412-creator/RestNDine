using System.Globalization;
using System.Text.Json;

namespace DACS.Helpers
{
    /// <summary>
    /// Giờ mở cửa có cấu trúc lưu ở <c>Place.HoursJson</c>.
    /// Định dạng: {"T2":["07:00-23:00"],"T3":["06:00-11:00","16:00-22:00"],...,"CN":["00:00-24:00"]}
    /// — khoá T2..T7, CN; mảng rỗng = đóng cả ngày; "00:00-24:00" = mở cả ngày;
    /// giờ đóng ≤ giờ mở nghĩa là đóng sau nửa đêm (vd. "18:00-02:00").
    /// Mọi giờ tính theo giờ Việt Nam (UTC+7).
    /// </summary>
    public static class OpeningHours
    {
        public static readonly string[] DayKeys = { "CN", "T2", "T3", "T4", "T5", "T6", "T7" }; // theo DayOfWeek
        private static readonly string[] DayNames = { "Chủ Nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy" };
        private static readonly TimeSpan VnOffset = TimeSpan.FromHours(7);

        public record Range(int OpenMin, int CloseMin); // phút tính từ 0h; CloseMin có thể > 1440 (qua đêm)

        public record Status(bool IsOpen, string Text, bool Is24h);

        public record DayRow(string Key, string Name, string Text, bool IsToday);

        public static DateTime NowVn(DateTime? utcNow = null) => (utcNow ?? DateTime.UtcNow) + VnOffset;

        /// <summary>Đọc HoursJson; null nếu không có hoặc sai định dạng.</summary>
        public static Dictionary<int, List<Range>>? Parse(string? json)
        {
            if (string.IsNullOrWhiteSpace(json)) return null;
            try
            {
                var raw = JsonSerializer.Deserialize<Dictionary<string, List<string>>>(json);
                if (raw == null || raw.Count == 0) return null;
                var result = new Dictionary<int, List<Range>>();
                for (int d = 0; d < 7; d++)
                {
                    if (!raw.TryGetValue(DayKeys[d], out var list)) continue;
                    var ranges = new List<Range>();
                    foreach (var s in list)
                    {
                        var parts = s.Split('-', '–');
                        if (parts.Length != 2 || !TryMin(parts[0], out var o) || !TryMin(parts[1], out var c)) continue;
                        if (c <= o) c += 1440;
                        ranges.Add(new Range(o, c));
                    }
                    result[d] = ranges.OrderBy(r => r.OpenMin).ToList();
                }
                return result.Count == 0 ? null : result;
            }
            catch (JsonException)
            {
                return null;
            }
        }

        private static bool TryMin(string s, out int minutes)
        {
            minutes = 0;
            var p = s.Trim().Split(':');
            if (p.Length != 2 || !int.TryParse(p[0], out var h) || !int.TryParse(p[1], out var m)) return false;
            minutes = h * 60 + m;
            return h is >= 0 and <= 24 && m is >= 0 and < 60;
        }

        private static string Fmt(int minutes)
        {
            minutes %= 1440;
            return $"{minutes / 60:00}:{minutes % 60:00}";
        }

        private static bool Is24h(List<Range> ranges) => ranges.Any(r => r.OpenMin == 0 && r.CloseMin >= 1440);

        /// <summary>Trạng thái hiện tại, vd. "Đang mở cửa · Đóng cửa lúc 22:00", "Đã đóng cửa · Mở cửa lúc 07:00 Th 5".</summary>
        public static Status? GetStatus(Dictionary<int, List<Range>>? week, DateTime? utcNow = null)
        {
            if (week == null) return null;
            var now = NowVn(utcNow);
            int today = (int)now.DayOfWeek;
            int nowMin = now.Hour * 60 + now.Minute;

            // Khung đang mở: của hôm nay, hoặc khung qua đêm của hôm qua
            var candidates = new List<(int open, int close)>();
            if (week.TryGetValue(today, out var t)) candidates.AddRange(t.Select(r => (r.OpenMin, r.CloseMin)));
            if (week.TryGetValue((today + 6) % 7, out var y))
                candidates.AddRange(y.Where(r => r.CloseMin > 1440).Select(r => (r.OpenMin - 1440, r.CloseMin - 1440)));

            var open = candidates.FirstOrDefault(c => c.open <= nowMin && nowMin < c.close);
            if (open != default)
            {
                if (week.Values.All(r => r.Count > 0 && Is24h(r)))
                    return new Status(true, "Mở cửa 24 giờ", true);
                if (open.close >= 1440 && open.open <= 0 && t != null && Is24h(t))
                    return new Status(true, "Đang mở cửa · Mở cả ngày", true);
                var closeIn = open.close - nowMin;
                var text = closeIn <= 60 ? $"Sắp đóng cửa · {Fmt(open.close)}" : $"Đang mở cửa · Đóng cửa lúc {Fmt(open.close)}";
                return new Status(true, text, false);
            }

            // Lần mở kế tiếp trong 7 ngày tới
            for (int i = 0; i < 7; i++)
            {
                int d = (today + i) % 7;
                if (!week.TryGetValue(d, out var ranges)) continue;
                var next = ranges.FirstOrDefault(r => i > 0 || r.OpenMin > nowMin);
                if (next == null) continue;
                var when = i == 0 ? "" : i == 1 ? " ngày mai" : " " + ShortDay(d);
                var soon = i == 0 && next.OpenMin - nowMin <= 60 ? "Sắp mở cửa" : "Đã đóng cửa";
                return new Status(false, $"{soon} · Mở cửa lúc {Fmt(next.OpenMin)}{when}", false);
            }
            return new Status(false, "Đã đóng cửa", false);
        }

        public static Status? GetStatus(string? hoursJson, DateTime? utcNow = null) => GetStatus(Parse(hoursJson), utcNow);

        private static string ShortDay(int d) => d == 0 ? "CN" : $"Th {d + 1}";

        /// <summary>Bảng giờ 7 ngày, bắt đầu từ hôm nay như Google Maps.</summary>
        public static List<DayRow> Weekly(string? hoursJson, DateTime? utcNow = null)
        {
            var week = Parse(hoursJson);
            var rows = new List<DayRow>();
            if (week == null) return rows;
            int today = (int)NowVn(utcNow).DayOfWeek;
            for (int i = 0; i < 7; i++)
            {
                int d = (today + i) % 7;
                string text;
                if (!week.TryGetValue(d, out var r)) text = "Không rõ";
                else if (r.Count == 0) text = "Đóng cửa";
                else if (Is24h(r)) text = "Mở cửa cả ngày";
                else text = string.Join(", ", r.Select(x => $"{Fmt(x.OpenMin)}–{Fmt(x.CloseMin)}"));
                rows.Add(new DayRow(DayKeys[d], DayNames[d], text, i == 0));
            }
            return rows;
        }

        public static string FormatVnd(int amount) => amount.ToString("#,0", CultureInfo.InvariantCulture).Replace(',', '.') + " ₫";
    }
}
