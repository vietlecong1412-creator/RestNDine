using System.Security.Claims;
using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using DACS.Repositories;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace DACS.Controllers
{
    /// <summary>
    /// Trợ lý chat tư vấn quán (thay cho bộ lọc). Mỗi lượt:
    ///  1. Qwen (ai/assistant.py) đọc cả hội thoại + sở thích đã nhớ → phương tiện, món/không gian, giá, loại, quen/lạ.
    ///  2. Chưa biết phương tiện thì hỏi trước; biết rồi thì chỉ xét nơi trong bán kính của phương tiện đó.
    ///  3. Dịch vụ AI xếp theo nghĩa trong các nơi đó; ở đây chấm điểm nhiều yếu tố (khớp, chất lượng, hợp gu, gần),
    ///     hạ điểm nơi vừa gợi ý rồi bốc ngẫu nhiên có trọng số: hỏi lại không ra mãi một quán.
    ///  4. Gợi ý 1 quán quen + 1 quán lạ (hoặc 2 quán lạ / 2 quán quen nếu người dùng nói rõ); Qwen viết lời tư vấn.
    /// Hội thoại do client giữ và gửi lại mỗi lượt; người dùng đăng nhập thì sở thích và lịch sử lưu trong CSDL.
    /// </summary>
    [ApiController]
    [Route("api/assistant")]
    public class AssistantController : ControllerBase
    {
        private readonly ApplicationDbContext _db;
        private readonly IPlaceRepository _repo;
        private readonly IHttpClientFactory _http;
        private readonly string _aiUrl;
        private static readonly System.Globalization.CultureInfo Vi = System.Globalization.CultureInfo.GetCultureInfo("vi-VN");

        // Bán kính tối đa theo phương tiện (km); đi bộ theo yêu cầu của thầy: 5 km đổ lại
        public static readonly Dictionary<string, (double Km, string Label)> Transports = new()
        {
            ["walk"] = (5, "đi bộ"),
            ["bike"] = (8, "xe đạp"),
            ["motorbike"] = (15, "xe máy"),
            ["car"] = (30, "ô tô"),
        };
        private static readonly string[] TransportChips = { "🚶 Đi bộ", "🚲 Xe đạp", "🛵 Xe máy", "🚗 Ô tô" };
        private static readonly string[] AfterChips = { "Gợi ý quán khác", "Muốn thử quán mới", "Rẻ hơn chút" };

        public AssistantController(ApplicationDbContext db, IPlaceRepository repo, IHttpClientFactory http, IConfiguration config)
        {
            _db = db;
            _repo = repo;
            _http = http;
            _aiUrl = (config.GetValue("Ai:ServiceUrl", "http://127.0.0.1:8008") ?? "").TrimEnd('/');
        }

        public record ChatMsg(string Role, string Text);
        public record ChatRequest(List<ChatMsg>? Messages, double? Lat, double? Lng, bool Center = false, List<int>? Seen = null);
        private record Intent(string? Transport, string Query, List<string> Types, int? Max_price, bool Open_now,
                              int? People, string Mode, List<string> Remember, bool Chitchat);
        private record Hit(int Id, double Score, string? Reason, bool? Matched);
        private record HitList(List<Hit> Results, bool? Specific = null);
        private record ReplyText(string Text);

        // POST /api/assistant/chat  { messages: [{role: "user"|"assistant", text}], lat, lng, center, seen: [id] }
        [HttpPost("chat")]
        public async Task<IActionResult> Chat([FromBody] ChatRequest req)
        {
            var msgs = (req.Messages ?? new()).Where(m => !string.IsNullOrWhiteSpace(m.Text))
                .Select(m => new ChatMsg(m.Role == "assistant" ? "assistant" : "user", m.Text.Trim()[..Math.Min(m.Text.Trim().Length, 500)]))
                .TakeLast(12).ToList();
            if (msgs.Count == 0 || msgs[^1].Role != "user" || msgs[^1].Text.Length > 300)
                return BadRequest(new { success = false, message = "Bạn hãy gõ câu hỏi (tối đa 300 ký tự)." });
            if (string.IsNullOrEmpty(_aiUrl))
                return StatusCode(503, new { success = false, message = "Trợ lý AI đang tắt." });

            var userId = (await CurrentUserAsync()).FindFirstValue(ClaimTypes.NameIdentifier);
            var prefs = userId == null ? new List<UserPreference>()
                : await _db.UserPreferences.Where(p => p.UserId == userId).OrderBy(p => p.CreatedAt).ToListAsync();

            Intent? intent;
            try
            {
                intent = await PostAi<Intent>("/chat/understand",
                    new { messages = msgs.Select(m => new { role = m.Role, text = m.Text }), profile = new { prefs = prefs.Select(p => p.Text) } });
            }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
            {
                return StatusCode(503, new { success = false, message = "Trợ lý AI chưa chạy. Hãy bật ai/start_ai.ps1 rồi thử lại." });
            }
            if (intent == null) return StatusCode(503, new { success = false, message = "Trợ lý AI chưa trả lời được." });

            var remembered = userId == null ? new List<string>() : await RememberAsync(userId, prefs, intent.Remember);
            var last = msgs[^1].Text;
            var types = intent.Types.Concat(AskQuery.PlaceTypes(last)).ToHashSet();
            var query = intent.Query;
            // shortcut: Qwen hay quên áp "ăn chay" trong hồ sơ vào câu tìm; chỉ chắc chắn cho ăn chay, sở thích khác vẫn nhờ Qwen
            if (query.Length > 0 && prefs.Concat(remembered.Select(t => new UserPreference { Text = t })).Any(p => VnText.Fold(p.Text).Contains("chay"))
                && !VnText.Fold(query).Contains("chay"))
                query += " chay";

            // ── Thiếu thông tin thì hỏi lại; phương tiện là yếu tố đầu tiên ──
            if (intent.Chitchat && query.Length == 0 && types.Count == 0)
                return Ok(Say("Chào bạn! 👋 Mình là trợ lý tìm quán của RestNDine. Bạn muốn ăn gì, uống gì hay đi chơi đâu? " +
                              "Cho mình biết luôn bạn đi bằng gì để mình tìm trong tầm phù hợp nhé.",
                    new[] { "Cơm trưa", "Cà phê làm việc", "Đi nhậu với bạn" }, remembered));
            if (intent.Transport == null || !Transports.TryGetValue(intent.Transport, out var tr))
                return Ok(Say((query.Length > 0 ? $"Ok, mình tìm “{query}” cho bạn. " : "") +
                              "Bạn định đi bằng gì? Mình sẽ chỉ gợi ý chỗ trong tầm đi được: đi bộ ≤ 5 km, xe đạp ≤ 8 km, xe máy ≤ 15 km, ô tô ≤ 30 km.",
                    TransportChips, remembered));
            if (query.Length == 0 && types.Count == 0)
                return Ok(Say($"Bạn đi {tr.Label} nhé. Giờ bạn muốn ăn món gì, uống gì, hay cần không gian thế nào (yên tĩnh, có view, cho nhóm đông…)?",
                    new[] { "Phở / bún", "Cà phê yên tĩnh", "Lẩu nướng cho nhóm" }, remembered));
            if (req.Lat is not double lat || req.Lng is not double lng)
                return Ok(Say("Mình chưa biết bạn đang ở đâu. Bạn bật định vị (nút 📍 trên bản đồ) rồi hỏi lại nhé.", null, remembered));

            // ── Nơi trong bán kính phương tiện, đúng loại / giá / giờ mở ──
            var maxPrice = intent.Max_price is > 0 ? intent.Max_price : AskQuery.MaxPriceVnd(last);
            // Danh sách đã cache (IPlaceRepository): đủ toạ độ, điểm gộp, giá, giờ mở, loại; không truy vấn CSDL mỗi lượt
            var all = await _repo.GetApprovedListAsync();
            var me = userId == null ? new Me() : await LoadMeAsync(userId, all);
            var cands = all
                .Where(c => c.Latitude != 0 && !me.Disliked.Contains(c.Id))
                .Select(c => new Cand(c, PlaceMath.DistanceKm(lat, lng, c.Latitude, c.Longitude)))
                .Where(c => c.Km <= tr.Km)
                .Where(c => types.Count == 0 || c.P.Categories.Any(k => types.Contains(k.Slug)))
                .Where(c => maxPrice == null || c.P.PriceLevel == null || PriceFloor(c.P.PriceLevel.Value) <= maxPrice)
                .Where(c => !intent.Open_now || OpeningHours.GetStatus(c.P.HoursJson)?.IsOpen != false)
                .ToDictionary(c => c.P.Id);
            var where = $"trong {tr.Km:0} km {(req.Center ? "quanh chỗ bạn đang xem trên bản đồ" : "quanh bạn")} ({tr.Label})";
            if (cands.Count == 0)
                return Ok(Say($"Tiếc quá, {where} chưa có nơi nào hợp" +
                              (maxPrice != null ? $" với giá dưới {maxPrice.Value.ToString("N0", Vi)} ₫" : "") +
                              (intent.Open_now ? " mà đang mở cửa" : "") +
                              ". Bạn đi phương tiện khác để mình tìm xa hơn, hoặc nới điều kiện nhé?",
                    TransportChips.Where(t => !t.Contains(tr.Label, StringComparison.OrdinalIgnoreCase)), remembered));

            // ── Xếp theo nghĩa (chỉ trong các nơi trên) ──
            List<Hit> hits;
            var specific = false;
            if (query.Length > 0)
            {
                try
                {
                    var found = await PostAi<HitList>("/search", new { q = query, allowed = cands.Keys, k = 40 });
                    hits = found?.Results ?? new();
                    specific = found?.Specific == true;
                }
                catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
                {
                    return StatusCode(503, new { success = false, message = "Trợ lý AI chưa chạy. Hãy bật ai/start_ai.ps1 rồi thử lại." });
                }
                // Câu nói rõ loại thì mọi nơi đúng loại đều được; không thì chỉ nơi thật sự chứa từ có nghĩa của câu
                // (Qwen gắn "restaurant" cho mọi câu hỏi món: "đà điểu" không được lấy nhà hàng bất kỳ)
                if (types.Count == 0 || (specific && types.SetEquals(new[] { "restaurant" }))) hits = hits.Where(h => h.Matched != false).ToList();
            }
            else hits = cands.Values.Select(c => new Hit(c.P.Id, 1, null, true)).ToList();   // chỉ nói loại: xếp theo chất lượng
            hits = hits.Where(h => cands.ContainsKey(h.Id)).ToList();
            // Chỉ xét nhóm khớp sát câu hỏi (≥ 70% điểm nơi khớp nhất, tối thiểu 5 nơi để còn lựa chọn):
            // nơi gần / điểm cao không vượt lên khi sai món
            if (hits.Count > 0)
            {
                var top = hits.Max(h => h.Score);
                hits = hits.OrderByDescending(h => h.Score).Where((h, i) => i < 5 || h.Score >= 0.7 * top).ToList();
            }
            if (hits.Count == 0)
                return Ok(Say($"{char.ToUpper(where[0])}{where[1..]} mình chưa thấy chỗ nào đúng “{query}”. " +
                              "Bạn thử tả khác, hoặc đi phương tiện khác để mình tìm xa hơn nhé?",
                    TransportChips.Where(t => !t.Contains(tr.Label, StringComparison.OrdinalIgnoreCase)), remembered));

            // ── Chấm điểm, chọn quen / lạ ──
            var seen = (req.Seen ?? new()).Concat(me.RecentlySuggested).ToHashSet();
            var best = hits.Max(h => h.Score);
            var scored = hits.Select(h => (Hit: h, C: cands[h.Id], S: Score(h.Score / best, cands[h.Id], me, tr.Km, seen.Contains(h.Id))))
                .OrderByDescending(x => x.S).ToList();
            var familiar = scored.Where(x => me.Familiar.Contains(x.Hit.Id)).ToList();
            var fresh = scored.Where(x => !me.Familiar.Contains(x.Hit.Id)).ToList();
            var picks = new List<(Hit Hit, Cand C, double S, string Tag)>();
            var note = "";
            if (intent.Mode == "familiar")
            {
                picks.AddRange(Draw(familiar, 2).Select(x => (x.Hit, x.C, x.S, "quen")));
                if (picks.Count == 0) note = "Bạn ấy muốn quán quen nhưng chưa có quán quen nào hợp; hãy nói vậy rồi mời thử quán mới.";
            }
            else if (intent.Mode == "mix" && familiar.Count > 0)
                picks.AddRange(Draw(familiar, 1).Select(x => (x.Hit, x.C, x.S, "quen")));
            picks.AddRange(Draw(fresh, 2 - picks.Count).Select(x => (x.Hit, x.C, x.S, "mới")));

            if (userId != null)
            {
                _db.AssistantEvents.AddRange(picks.Select(p => new AssistantEvent { UserId = userId, PlaceId = p.Hit.Id, Kind = AssistantEventKind.Suggested }));
                await _db.SaveChangesAsync();
            }

            // ── Lời tư vấn: Qwen viết từ dữ liệu thật của các nơi đã chọn; lỗi thì ghép câu sẵn ──
            var ids = picks.Select(p => p.Hit.Id).ToList();
            var ai = await _db.Places.AsNoTracking().Where(p => ids.Contains(p.Id))
                .Select(p => new { p.Id, p.AiAnalysisJson }).ToDictionaryAsync(p => p.Id, p => AiAnalysis.Parse(p.AiAnalysisJson));
            var facts = picks.Select(p => new
            {
                name = p.C.P.Name, km = Math.Round(p.C.Km, 1), rating = p.C.P.Rating, reviews = p.C.P.ReviewCount, tag = p.Tag,
                price = p.C.P.PriceText,
                // lý do khớp câu hỏi đứng đầu ("3 khách nhắc tới “đà điểu”")
                pros = new[] { p.Hit.Reason ?? "" }.Concat((ai.GetValueOrDefault(p.Hit.Id)?.Pros ?? new()).Select(x => x.Text)).Where(t => !string.IsNullOrWhiteSpace(t)).Distinct().Take(3).ToList(),
            }).ToList();
            note = $"Đã lọc {where}" + (maxPrice != null ? $", giá dưới {maxPrice.Value.ToString("N0", Vi)} ₫" : "") + ". " + note;
            string reply;
            try
            {
                reply = (await PostAi<ReplyText>("/chat/reply",
                    new { messages = msgs.Select(m => new { role = m.Role, text = m.Text }), picks = facts, note, radius = tr.Km }))?.Text ?? "";
            }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException)
            {
                reply = "";
            }
            if (string.IsNullOrWhiteSpace(reply))
                reply = $"Mình tìm {where} và chọn được: " + string.Join("; ", facts.Select(f =>
                    $"{f.name} ({(f.tag == "quen" ? "quán quen của bạn" : "bạn chưa đến")}, cách {f.km.ToString("0.#", Vi)} km)")) + ".";

            return Ok(new
            {
                success = true,
                reply,
                transport = intent.Transport,
                radiusKm = tr.Km,
                remembered,
                places = picks.Select(p => new
                {
                    id = p.Hit.Id,
                    name = p.C.P.Name,
                    km = Math.Round(p.C.Km, 1),
                    tag = p.Tag,
                    reason = p.Hit.Reason,
                }),
                quickReplies = AfterChips,
            });
        }

        // GET /api/assistant/profile — sở thích trợ lý đã nhớ (để người dùng xem / xoá)
        [HttpGet("profile")]
        public async Task<IActionResult> Profile()
        {
            var userId = (await CurrentUserAsync()).FindFirstValue(ClaimTypes.NameIdentifier);
            if (userId == null) return Ok(new { prefs = Array.Empty<object>() });
            return Ok(new { prefs = await _db.UserPreferences.Where(p => p.UserId == userId).OrderBy(p => p.CreatedAt)
                .Select(p => new { p.Id, p.Text }).ToListAsync() });
        }

        // DELETE /api/assistant/profile/5 — quên một sở thích
        [HttpDelete("profile/{id:int}")]
        public async Task<IActionResult> Forget(int id)
        {
            var userId = (await CurrentUserAsync()).FindFirstValue(ClaimTypes.NameIdentifier);
            if (userId == null) return Unauthorized();
            await _db.UserPreferences.Where(p => p.Id == id && p.UserId == userId).ExecuteDeleteAsync();
            return NoContent();
        }

        /// <summary>Ghi "đã xem" khi người dùng đăng nhập mở chi tiết một nơi (gọi từ GET /api/places/{id}); 6 giờ ghi một lần.</summary>
        public static async Task RecordOpenAsync(ApplicationDbContext db, string? userId, int placeId)
        {
            if (userId == null) return;
            var since = DateTime.UtcNow.AddHours(-6);
            if (await db.AssistantEvents.AnyAsync(e => e.UserId == userId && e.PlaceId == placeId && e.Kind == AssistantEventKind.Opened && e.At > since))
                return;
            db.AssistantEvents.Add(new AssistantEvent { UserId = userId, PlaceId = placeId, Kind = AssistantEventKind.Opened });
            await db.SaveChangesAsync();
        }

        private record Cand(PlaceListItemDto P, double Km);

        // Giá thấp nhất của mức giá 1–4 (PlaceMath.PriceLevel): "dưới 100k" loại nơi mức 2 trở lên
        private static int PriceFloor(int level) => level switch { 1 => 0, 2 => 100_000, 3 => 300_000, _ => 500_000 };

        /// <summary>Gu của người dùng, suy từ nơi đã lưu, đã chấm sao, đã mở xem.</summary>
        private class Me
        {
            public HashSet<int> Familiar = new();          // đã lưu, chấm ≥ 4★ hoặc đã mở xem
            public HashSet<int> Disliked = new();          // đã chấm ≤ 2★: không gợi ý nữa
            public HashSet<int> RecentlySuggested = new(); // trợ lý gợi ý trong 3 ngày qua
            public Dictionary<string, double> TypeShare = new();   // tỉ lệ từng loại trong các nơi thích
            public double? PriceLevel;                     // mức giá trung bình (1–4) của các nơi thích
        }

        private async Task<Me> LoadMeAsync(string userId, IReadOnlyList<PlaceListItemDto> all)
        {
            var saved = await _db.SavedPlaces.Where(s => s.UserId == userId).Select(s => s.PlaceId).Distinct().ToListAsync();
            var rated = await _db.PlaceComments.Where(c => c.UserId == userId && c.Source == ReviewSource.App)
                .Select(c => new { c.PlaceId, c.Rating }).ToListAsync();
            var since = DateTime.UtcNow.AddDays(-60);
            var events = await _db.AssistantEvents.Where(e => e.UserId == userId && e.At > since)
                .Select(e => new { e.PlaceId, e.Kind, e.At }).ToListAsync();
            var me = new Me
            {
                Disliked = rated.Where(r => r.Rating <= 2).Select(r => r.PlaceId).ToHashSet(),
                RecentlySuggested = events.Where(e => e.Kind == AssistantEventKind.Suggested && e.At > DateTime.UtcNow.AddDays(-3))
                    .Select(e => e.PlaceId).ToHashSet(),
            };
            var liked = saved.Concat(rated.Where(r => r.Rating >= 4).Select(r => r.PlaceId)).ToHashSet();
            me.Familiar = liked.Concat(events.Where(e => e.Kind == AssistantEventKind.Opened).Select(e => e.PlaceId)).ToHashSet();
            me.Familiar.ExceptWith(me.Disliked);
            if (liked.Count > 0)
            {
                var info = all.Where(p => liked.Contains(p.Id)).ToList();
                me.TypeShare = info.SelectMany(p => p.Categories.Select(c => c.Slug)).GroupBy(s => s)
                    .ToDictionary(g => g.Key, g => (double)g.Count() / Math.Max(info.Count, 1));
                var levels = info.Select(p => p.PriceLevel).OfType<int>().ToList();
                if (levels.Count > 0) me.PriceLevel = levels.Average();
            }
            return me;
        }

        /// <summary>
        /// Điểm 0–1: 45% khớp câu hỏi, 20% chất lượng (điểm sao có hiệu chỉnh số lượt), 20% hợp gu (loại + mức giá
        /// hay chọn), 15% gần (so với bán kính phương tiện). Nơi vừa gợi ý chỉ còn 35% điểm để lượt sau ra quán khác.
        /// </summary>
        private static double Score(double relevance, Cand c, Me me, double radiusKm, bool seen)
        {
            var bayes = ((c.P.Rating ?? 0) * c.P.ReviewCount + 4.0 * 20) / (c.P.ReviewCount + 20);   // ít lượt thì kéo về 4★
            var quality = Math.Clamp((bayes - 3) / 2, 0, 1);
            var typeAff = c.P.Categories.Count == 0 ? 0 : c.P.Categories.Max(k => me.TypeShare.GetValueOrDefault(k.Slug));
            var priceAff = me.PriceLevel is double pl && c.P.PriceLevel is int l ? 1 - Math.Abs(l - pl) / 3 : 0.5;
            var taste = me.TypeShare.Count == 0 ? 0.5 : 0.6 * typeAff + 0.4 * priceAff;   // chưa biết gu: trung tính
            var near = 1 - Math.Min(c.Km / radiusKm, 1);
            var s = 0.45 * relevance + 0.2 * quality + 0.2 * taste + 0.15 * near;
            return seen ? s * 0.35 : s;
        }

        /// <summary>Bốc [n] nơi trong 8 nơi điểm cao nhất, xác suất theo điểm mũ 3: nơi tốt hay ra hơn nhưng không độc chiếm.</summary>
        private static List<(Hit Hit, Cand C, double S)> Draw(List<(Hit Hit, Cand C, double S)> byScore, int n)
        {
            var pool = byScore.Take(8).ToList();
            var outList = new List<(Hit Hit, Cand C, double S)>();
            while (outList.Count < n && pool.Count > 0)
            {
                var w = pool.Select(x => Math.Pow(Math.Max(x.S, 1e-6), 3)).ToList();
                var r = Random.Shared.NextDouble() * w.Sum();
                var i = 0;
                for (; i < pool.Count - 1 && (r -= w[i]) > 0; i++) { }
                outList.Add(pool[i]);
                pool.RemoveAt(i);
            }
            return outList;
        }

        private async Task<List<string>> RememberAsync(string userId, List<UserPreference> prefs, List<string> fresh)
        {
            var known = prefs.Select(p => VnText.Fold(p.Text)).ToHashSet();
            var added = fresh.Where(t => !string.IsNullOrWhiteSpace(t) && known.Add(VnText.Fold(t))).Select(t => t.Trim()).ToList();
            if (added.Count == 0) return added;
            _db.UserPreferences.AddRange(added.Select(t => new UserPreference { UserId = userId, Text = t[..Math.Min(t.Length, 80)] }));
            // Giữ 20 sở thích mới nhất
            _db.UserPreferences.RemoveRange(prefs.Take(Math.Max(0, prefs.Count + added.Count - 20)));
            await _db.SaveChangesAsync();
            return added;
        }

        private static object Say(string reply, IEnumerable<string>? quick, List<string> remembered) =>
            new { success = true, reply, places = Array.Empty<object>(), quickReplies = quick?.ToArray() ?? Array.Empty<string>(), remembered };

        private async Task<T?> PostAi<T>(string path, object body)
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(HttpContext.RequestAborted);
            cts.CancelAfter(TimeSpan.FromSeconds(45));   // Qwen nạp lần đầu / mã hoá câu hỏi
            var res = await _http.CreateClient("ai").PostAsJsonAsync(_aiUrl + path, body, cts.Token);
            res.EnsureSuccessStatusCode();
            return await res.Content.ReadFromJsonAsync<T>(cts.Token);
        }

        // Endpoint không có [Authorize] chỉ đọc cookie mặc định, nên phải tự đọc JWT cho client mobile
        private async Task<ClaimsPrincipal> CurrentUserAsync()
        {
            if (User.Identity?.IsAuthenticated == true) return User;
            var jwt = await HttpContext.AuthenticateAsync(JwtBearerDefaults.AuthenticationScheme);
            return jwt.Succeeded && jwt.Principal != null ? jwt.Principal : User;
        }
    }
}
