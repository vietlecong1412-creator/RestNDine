using System.Text.Json;
using System.Text.Json.Serialization;

namespace DACS.Helpers
{
    /// <summary>
    /// Kết quả phân tích AI của một địa điểm, do ai/batch_analyze.py hoặc ai/service.py ghi vào
    /// Places.AiAnalysisJson (bộ phân loại Vietnamese_Embedding_v2 + tóm tắt Qwen3.5-4B).
    /// </summary>
    public class AiAnalysis
    {
        public int ReviewCount { get; set; }
        public SentimentPct SentimentPct { get; set; } = new();
        public List<AiAspect> Aspects { get; set; } = new();
        public List<AiQuote> Quotes { get; set; } = new();
        public string Summary { get; set; } = "";
        public List<AiPoint> Pros { get; set; } = new();
        public List<AiPoint> Cons { get; set; } = new();
        public string? GeneratedBy { get; set; }
        /// <summary>Số bài có dấu hiệu bất thường đã bị giảm trọng số.</summary>
        public int Suspicious { get; set; }
        public DateTime? AnalyzedAt { get; set; }
        /// <summary>Khoảng thời gian của các bài đánh giá.</summary>
        public AiPeriod? Period { get; set; }
        /// <summary>Thay đổi trong 12 tháng gần đây so với trước đó (cảm nhận chung đứng đầu nếu có).</summary>
        public List<AiTrend> Trends { get; set; } = new();

        /// <summary>Không có bài nào trong 2 năm gần đây: thông tin có thể không còn đúng.</summary>
        public bool IsStale => Period != null && Period.Recent2y == 0;

        public string? PeriodText => Period == null ? null
            : (Period.FromYear == Period.ToYear ? $"năm {Period.ToYear}" : $"{Period.FromYear}–{Period.ToYear}")
              + (Period.Recent2yPct >= 50 ? ", phần lớn trong 2 năm gần đây" : "");

        private static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true };

        public static AiAnalysis? Parse(string? json)
        {
            if (string.IsNullOrWhiteSpace(json)) return null;
            try
            {
                var a = JsonSerializer.Deserialize<AiAnalysis>(json, Options);
                return a == null || string.IsNullOrWhiteSpace(a.Summary) ? null : a;
            }
            catch (JsonException)
            {
                return null;
            }
        }

        public AiQuote? Quote(string id) => Quotes.FirstOrDefault(q => q.Id == id);

        /// <summary>Tóm tắt do mô hình ngôn ngữ viết (false = bản ghép câu dự phòng).</summary>
        public bool ByLlm => GeneratedBy != null && GeneratedBy != "extractive";
    }

    public class AiPeriod
    {
        public int FromYear { get; set; }
        public int ToYear { get; set; }
        public int Recent2yPct { get; set; }
        public int Recent2y { get; set; }
    }

    public class AiTrend
    {
        public string Key { get; set; } = "";
        public string Label { get; set; } = "";
        public string Direction { get; set; } = "";
        public int RecentPosPct { get; set; }
        public int OlderPosPct { get; set; }
        public int RecentNegPct { get; set; }
        public int OlderNegPct { get; set; }
        public int RecentN { get; set; }
        public int OlderN { get; set; }
        public bool Up => Direction == "up";

        /// <summary>"Dịch vụ được khen nhiều hơn (khen 75%, trước đó 40%)".</summary>
        public string Text => (Key == "overall", Up) switch
        {
            (true, true) => $"Khách hài lòng hơn trước (khen {RecentPosPct}%, trước đó {OlderPosPct}%)",
            (true, false) => $"Khách kém hài lòng hơn trước (chê {RecentNegPct}%, trước đó {OlderNegPct}%)",
            (false, true) => $"{Label} được khen nhiều hơn (khen {RecentPosPct}%, trước đó {OlderPosPct}%)",
            _ => $"{Label} bị chê nhiều hơn (chê {RecentNegPct}%, trước đó {OlderNegPct}%)",
        };
    }

    public class SentimentPct
    {
        public int Pos { get; set; }
        public int Neu { get; set; }
        public int Neg { get; set; }
    }

    public class AiAspect
    {
        public string Key { get; set; } = "";
        public string Label { get; set; } = "";
        public int Mentions { get; set; }
        public int PosPct { get; set; }
        public int NegPct { get; set; }
    }

    public class AiQuote
    {
        public string Id { get; set; } = "";
        public string Text { get; set; } = "";
        public string Aspect { get; set; } = "";
        public string Polarity { get; set; } = "";
        [JsonPropertyName("commentId")] public int CommentId { get; set; }
        /// <summary>Số khách nói ý tương tự (cỡ cụm câu).</summary>
        public int Support { get; set; } = 1;
    }

    public class AiPoint
    {
        public string Text { get; set; } = "";
        public List<string> Quotes { get; set; } = new();
    }
}
