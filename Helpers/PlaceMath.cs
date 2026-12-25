using System.Globalization;
using System.Text;
using System.Text.Json;
using DACS.Models;

namespace DACS.Helpers
{
    /// <summary>Bỏ dấu tiếng Việt để tìm kiếm không phân biệt dấu ("pho" khớp "Phở").</summary>
    public static class VnText
    {
        public static string Fold(string? s)
        {
            if (string.IsNullOrEmpty(s)) return string.Empty;
            var d = s.Normalize(NormalizationForm.FormD);
            var sb = new StringBuilder(d.Length);
            foreach (var ch in d)
            {
                if (CharUnicodeInfo.GetUnicodeCategory(ch) == UnicodeCategory.NonSpacingMark) continue;
                sb.Append(ch switch { 'đ' => 'd', 'Đ' => 'd', _ => char.ToLowerInvariant(ch) });
            }
            return sb.ToString().Normalize(NormalizationForm.FormC);
        }
    }

    /// <summary>Điểm gộp Google + app và hiển thị giá.</summary>
    public static class PlaceMath
    {
        /// <summary>Biểu đồ sao Google {"5":242,...}; null nếu không đọc được.</summary>
        public static int[]? ParseHistogram(string? json)
        {
            if (string.IsNullOrWhiteSpace(json)) return null;
            try
            {
                var raw = JsonSerializer.Deserialize<Dictionary<string, int>>(json);
                if (raw == null) return null;
                var h = new int[6];
                foreach (var (k, v) in raw)
                    if (int.TryParse(k, out var star) && star is >= 1 and <= 5) h[star] = v;
                return h.Sum() > 0 ? h : null;
            }
            catch (JsonException)
            {
                return null;
            }
        }

        /// <summary>
        /// Điểm gộp = (Σk·H[k] + tổng sao app) / (ΣH + số bình luận app).
        /// Không có biểu đồ thì dùng GoogleRating × GoogleReviewCount.
        /// </summary>
        public static (double? Rating, int Count) Combined(
            string? histogramJson, double? googleRating, int? googleCount, int appSum, int appCount)
        {
            double sum = appSum;
            int count = appCount;
            var h = ParseHistogram(histogramJson);
            if (h != null)
            {
                for (int k = 1; k <= 5; k++) { sum += k * h[k]; count += h[k]; }
            }
            else if (googleRating is > 0 && googleCount is > 0)
            {
                sum += googleRating.Value * googleCount.Value;
                count += googleCount.Value;
            }
            return count == 0 ? (null, 0) : (Math.Round(sum / count, 1), count);
        }

        /// <summary>Vd. "100.000–200.000 ₫/người", "Trên 1.000.000 ₫/đêm"; null nếu không có.</summary>
        public static string? PriceText(int? min, int? max, PriceUnit unit, string? legacy = null)
        {
            var suffix = unit switch { PriceUnit.PerPerson => "/người", PriceUnit.PerNight => "/đêm", _ => "" };
            if (min is > 0 && max is > 0)
                return $"{OpeningHours.FormatVnd(min.Value)}–{OpeningHours.FormatVnd(max.Value)}{suffix}";
            if (min is > 0) return $"Trên {OpeningHours.FormatVnd(min.Value)}{suffix}";
            if (max is > 0) return $"Dưới {OpeningHours.FormatVnd(max.Value)}{suffix}";
            return string.IsNullOrWhiteSpace(legacy) ? null : legacy;
        }

        /// <summary>Mức giá 1–4 cho bộ lọc: 1 &lt;100k, 2 100–300k, 3 300–500k, 4 ≥500k (theo giá thấp nhất).</summary>
        public static int? PriceLevel(int? min, int? max)
        {
            var basis = min is > 0 ? min : max;
            if (basis is not > 0) return null;
            return basis < 100_000 ? 1 : basis < 300_000 ? 2 : basis < 500_000 ? 3 : 4;
        }

        /// <summary>Chất lượng 0–1 từ điểm sao, kéo nơi ít lượt đánh giá về 4★ (trung bình Bayes, 20 lượt giả định).</summary>
        public static double Quality(double? rating, int reviews) =>
            Math.Clamp((((rating ?? 0) * reviews + 4.0 * 20) / (reviews + 20) - 3) / 2, 0, 1);

        /// <summary>Khoảng cách km theo công thức haversine.</summary>
        public static double DistanceKm(double lat1, double lng1, double lat2, double lng2)
        {
            const double R = 6371;
            double dLat = (lat2 - lat1) * Math.PI / 180, dLng = (lng2 - lng1) * Math.PI / 180;
            double a = Math.Sin(dLat / 2) * Math.Sin(dLat / 2) +
                       Math.Cos(lat1 * Math.PI / 180) * Math.Cos(lat2 * Math.PI / 180) * Math.Sin(dLng / 2) * Math.Sin(dLng / 2);
            return 2 * R * Math.Asin(Math.Sqrt(a));
        }
    }
}
