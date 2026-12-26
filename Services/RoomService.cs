using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using DACS.Controllers;
using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using DACS.Repositories;
using Microsoft.EntityFrameworkCore;

namespace DACS.Services
{
    /// <summary>Lỗi trả thẳng cho người dùng, kèm mã HTTP.</summary>
    public class RoomException(int status, string message) : Exception(message)
    {
        public int Status { get; } = status;
    }

    // Kết quả gợi ý lưu trong GroupRoom.ResultJson
    public record RoomShare(int MemberId, string Name, double Km, bool Fits, string? Reason);
    public record RoomPick(int PlaceId, string Name, string? Address, double Lat, double Lng, string? Image, string FallbackImage,
        double? Rating, int Reviews, string? Price, string Why, List<RoomShare> Shares);
    public record RoomResult(List<RoomPick> Picks, string Message, List<string> Notes);

    public record RoomMemberView(int Id, string Name, bool IsHost, bool Ready, string? Need, string? Transport, bool HasVoted);
    public record RoomPickView(RoomPick Place, int Votes, List<string> Voters);
    public record RoomMe(int Id, string Name, bool IsHost, string? Need, string? Transport, double? Lat, double? Lng, int? VotePlaceId);
    public record RoomView(string Code, string Title, RoomStatus Status, int Round, bool Stale, RoomMe? Me,
        List<RoomMemberView> Members, List<RoomPickView> Picks, string? Message, List<string> Notes, int? ChosenPlaceId, DateTime ExpiresAt);

    /// <summary>Vòng đời phòng chọn quán: tạo → vào phòng → nói nhu cầu → gợi ý → bỏ phiếu → chốt.</summary>
    public class RoomService
    {
        public const int MaxMembers = 12;
        private const string CodeChars = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";   // bỏ I, L, O, 0, 1 dễ đọc nhầm
        // "ăn chay" là điều kiện bắt buộc. Câu gõ không dấu phải có từ chỉ món / quán đi kèm để "chay xe may" không bị hiểu thành chay
        private static readonly Regex Vegetarian = new(@"\b(an|mon|quan|do|com|bun|pho|lau|mi|hu tieu|nha hang|buffet) chay\b(?! xe)|\bchay truong\b", RegexOptions.Compiled);
        // "không thích đồ chay" thì không phải; "không ăn mặn chỉ ăn chay", "không quá 100k quán chay" thì vẫn phải
        private static readonly Regex NotVegetarian = new(@"\b(khong|ko|chang|ghet|tranh|tru)(?: (?!chi\b|nen\b|ma\b|vi\b|gian\b|qua\b|biet\b)\w+){0,4} (chay|vegan)\b|\bchay khong (quen|duoc|hop)\b", RegexOptions.Compiled);
        private static readonly Regex AskFirst = new(@"\b(di ung|kieng|khong an duoc)\b", RegexOptions.Compiled);

        private readonly ApplicationDbContext _db;
        private readonly IPlaceRepository _repo;
        private readonly IRoomAi _ai;

        public RoomService(ApplicationDbContext db, IPlaceRepository repo, IRoomAi ai)
        {
            _db = db;
            _repo = repo;
            _ai = ai;
        }

        public static string Hash(string token) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token)));

        /// <summary>Từ (đã bỏ dấu) không nói lên món hay kiểu quán, bỏ qua khi so từ khoá.</summary>
        private static readonly HashSet<string> Filler = new("quan mon an uong minh toi em muon thich thu co cho di o gan day duoi tren khoang toi da gia re ngon k nghin ngan dong nguoi nha hang do thoi nhe a cung duoc".Split(' '));
        private static readonly Regex SaysVegetarian = new(@"\b(chay|vegan|vegetarian)\b", RegexOptions.IgnoreCase | RegexOptions.Compiled);

        public static bool WantsVegetarian(string? text)
        {
            var raw = (text ?? "").Normalize(NormalizationForm.FormC).ToLowerInvariant();
            var folded = VnText.Fold(raw);
            // "đừng" xét trên chữ có dấu vì bỏ dấu thì trùng "dùng", "đúng"
            if (NotVegetarian.IsMatch(folded) || Regex.IsMatch(raw, @"\bđừng\b[^,.;]*\bchay\b")) return false;
            // Câu có dấu thì "chay" đã khác "chạy", "cháy"
            return Regex.IsMatch(raw, @"\bvegan\b") || Regex.IsMatch(raw, @"\bchay\b(?! xe)") && (raw != folded || Vegetarian.IsMatch(folded));
        }

        public async Task<(string Code, string Token)> CreateAsync(string? title, string? name)
        {
            var now = DateTime.UtcNow;
            await DeleteExpiredAsync();
            var (host, token) = NewMember(name);
            host.IsHost = true;
            var room = new GroupRoom
            {
                Code = new string(Enumerable.Range(0, 6).Select(_ => CodeChars[RandomNumberGenerator.GetInt32(CodeChars.Length)]).ToArray()),
                Title = Clean(title, 80) ?? $"Phòng của {host.Name}",
                ExpiresAt = now.AddHours(24),
                Members = { host },
            };
            _db.GroupRooms.Add(room);
            await _db.SaveChangesAsync();
            return (room.Code, token);
        }

        public Task DeleteExpiredAsync() => _db.GroupRooms.Where(r => r.ExpiresAt < DateTime.UtcNow).ExecuteDeleteAsync();

        public async Task<string> JoinAsync(string code, string? name)
        {
            var room = await RoomAsync(code);
            if (room.Status == RoomStatus.Closed) throw new RoomException(409, "Nhóm đã chốt quán, phòng không nhận thêm người.");
            if (room.Members.Count >= MaxMembers) throw new RoomException(409, $"Phòng đã đủ {MaxMembers} người.");
            var (member, token) = NewMember(name);
            if (room.Members.Any(m => m.Name.Equals(member.Name, StringComparison.OrdinalIgnoreCase))) throw NameTaken(member.Name);
            member.RoomId = room.Id;
            _db.GroupMembers.Add(member);
            try { await _db.SaveChangesAsync(); }
            catch (DbUpdateException) { throw NameTaken(member.Name); }   // hai người cùng tên vào cùng lúc: chỉ mục duy nhất chặn
            return token;
        }

        public async Task<bool> IsMemberAsync(string code, string? token)
        {
            if (string.IsNullOrEmpty(token)) return false;
            var hash = Hash(token);
            var now = DateTime.UtcNow;
            return await _db.GroupMembers.AnyAsync(m => m.TokenHash == hash && m.Room!.Code == code && m.Room.ExpiresAt > now);
        }

        public async Task<RoomView> ViewAsync(string code, string? token)
        {
            var room = await RoomAsync(code);
            var me = Find(room, token);
            // Người chưa vào phòng chỉ thấy tên phòng và ai đang ở trong
            var result = me == null || room.ResultJson == null ? null : JsonSerializer.Deserialize<RoomResult>(room.ResultJson);
            var votes = room.Members.Where(m => m.VoteRound == room.Round && m.VotePlaceId != null).ToLookup(m => m.VotePlaceId!.Value);
            var voted = votes.SelectMany(g => g).Select(m => m.Id).ToHashSet();
            return new RoomView(room.Code, room.Title, room.Status, room.Round,
                room.Status == RoomStatus.Voting && room.Members.Any(m => m.NeedAt > room.SuggestedAt),
                me == null ? null : new RoomMe(me.Id, me.Name, me.IsHost, me.Need, me.Transport, me.Lat, me.Lng, voted.Contains(me.Id) ? me.VotePlaceId : null),
                room.Members.OrderBy(m => m.Id).Select(m => new RoomMemberView(m.Id, m.Name, m.IsHost, m.NeedAt != null,
                    me == null ? null : m.Need, me == null ? null : m.Transport, voted.Contains(m.Id))).ToList(),
                result?.Picks.Select(p => new RoomPickView(p, votes[p.PlaceId].Count(), votes[p.PlaceId].Select(m => m.Name).ToList())).ToList() ?? new(),
                result?.Message, result?.Notes ?? new(), me == null ? null : room.ChosenPlaceId, room.ExpiresAt);
        }

        public async Task SetNeedAsync(string code, string? token, string? text, string? transport, double? lat, double? lng, CancellationToken ct = default)
        {
            var (room, me) = await EnterAsync(code, token);
            if (room.Status == RoomStatus.Closed) throw new RoomException(409, "Nhóm đã chốt quán rồi.");
            if (transport == null || !AssistantController.Transports.ContainsKey(transport)) throw new RoomException(400, "Bạn chọn phương tiện đi lại nhé.");
            if (lat is not (>= -90 and <= 90) || lng is not (>= -180 and <= 180)) throw new RoomException(400, "Bạn chọn nơi xuất phát nhé.");
            text = Clean(text, 300) ?? "";

            RoomNeed need;
            if (text.Length == 0) need = new RoomNeed("", new(), null, false, false);   // "gì cũng được"
            else if (text == me.Need && me.NeedJson != null && JsonSerializer.Deserialize<RoomNeed>(me.NeedJson) is { ByAi: true } same) need = same;
            else need = await _ai.UnderstandAsync(text, ct)
                        // AI tắt: đọc giá và loại hình bằng luật, câu gốc dùng để tìm
                        ?? new RoomNeed(text, AskQuery.PlaceTypes(text).ToList(), AskQuery.MaxPriceVnd(text), false, false);

            me.Need = text;
            me.NeedJson = JsonSerializer.Serialize(need);
            me.Transport = transport;
            // Làm tròn khoảng 1 km: cả phòng thấy quãng đường tới ba quán, giữ toạ độ chính xác thì tính ngược ra được nhà
            if (await _db.GroupRooms.AnyAsync(r => r.Id == room.Id && r.Status == RoomStatus.Closed, ct)) throw new RoomException(409, "Nhóm đã chốt quán rồi.");   // chốt trong lúc AI đang đọc câu
            (me.Lat, me.Lng, me.NeedAt) = (Math.Round(lat.Value, 2), Math.Round(lng.Value, 2), DateTime.UtcNow);
            await _db.SaveChangesAsync(ct);
        }

        public async Task SuggestAsync(string code, string? token, CancellationToken ct = default)
        {
            var (room, me) = await EnterAsync(code, token);
            if (!me.IsHost) throw new RoomException(403, "Chỉ người tạo phòng bấm được nút này.");
            if (room.Status == RoomStatus.Closed) throw new RoomException(409, "Nhóm đã chốt quán rồi.");
            var ready = room.Members.Where(m => m.NeedAt != null).OrderBy(m => m.Id).ToList();
            if (ready.Count < 2) throw new RoomException(409, "Cần ít nhất 2 người nói nhu cầu.");
            var readAt = DateTime.UtcNow;

            room.ResultJson = JsonSerializer.Serialize(await RankAsync(ready, ct));
            room.SuggestedAt = readAt;
            room.Status = RoomStatus.Voting;
            room.Round++;   // phiếu của vòng trước hết hiệu lực
            try { await _db.SaveChangesAsync(ct); }
            catch (DbUpdateConcurrencyException) { throw new RoomException(409, "Phòng vừa được cập nhật, bạn xem lại gợi ý mới nhé."); }
        }

        public async Task VoteAsync(string code, string? token, int placeId, int round)
        {
            var (room, me) = await EnterAsync(code, token);
            if (room.Status == RoomStatus.Voting && room.Round == round)
            {
                if (JsonSerializer.Deserialize<RoomResult>(room.ResultJson!)!.Picks.All(p => p.PlaceId != placeId))
                    throw new RoomException(400, "Quán này không nằm trong gợi ý.");
                // Điều kiện nằm trong câu UPDATE: vòng vừa đổi hoặc phòng vừa chốt thì không ghi
                var changed = await _db.GroupMembers
                    .Where(m => m.Id == me.Id && m.Room!.Round == round && m.Room.Status == RoomStatus.Voting)
                    .ExecuteUpdateAsync(s => s.SetProperty(m => m.VotePlaceId, placeId).SetProperty(m => m.VoteRound, round));
                if (changed == 1) return;
            }
            throw new RoomException(409, "Gợi ý vừa thay đổi, bạn xem lại rồi bỏ phiếu nhé.");
        }

        /// <summary>Trưởng nhóm chốt: nơi nhiều phiếu nhất; bằng phiếu thì lấy nơi hợp nhóm hơn (đứng trước trong gợi ý).</summary>
        public async Task CloseAsync(string code, string? token, int round)
        {
            var (room, me) = await EnterAsync(code, token);
            if (!me.IsHost) throw new RoomException(403, "Chỉ người tạo phòng chốt được quán.");
            if (!room.Members.Any(m => m.VoteRound == round && m.VotePlaceId != null)) throw new RoomException(409, "Chưa có ai bỏ phiếu nên chưa chốt được.");
            // Khoá phòng trước rồi mới đếm để không sót phiếu đến giữa chừng
            var closed = await _db.GroupRooms.Where(r => r.Id == room.Id && r.Status == RoomStatus.Voting && r.Round == round)
                .ExecuteUpdateAsync(s => s.SetProperty(r => r.Status, RoomStatus.Closed));
            if (closed == 0) throw new RoomException(409, "Phòng vừa thay đổi, bạn xem lại nhé.");
            var votes = (await _db.GroupMembers.AsNoTracking().Where(m => m.RoomId == room.Id && m.VoteRound == round && m.VotePlaceId != null)
                .Select(m => m.VotePlaceId!.Value).ToListAsync()).ToLookup(x => x);
            var picks = JsonSerializer.Deserialize<RoomResult>(room.ResultJson!)!.Picks;
            var winner = picks.OrderByDescending(p => votes[p.PlaceId].Count()).FirstOrDefault()?.PlaceId;   // sắp xếp ổn định
            await _db.GroupRooms.Where(r => r.Id == room.Id).ExecuteUpdateAsync(s => s.SetProperty(r => r.ChosenPlaceId, winner));
        }

        // ── Xếp hạng ──

        private async Task<RoomResult> RankAsync(List<GroupMember> ready, CancellationToken ct)
        {
            var needs = ready.ToDictionary(m => m.Id, m => JsonSerializer.Deserialize<RoomNeed>(m.NeedJson!)!);
            var all = await _repo.GetApprovedListAsync();
            var anyHotel = needs.Values.Any(n => n.Types.Contains("hotel"));
            var openNow = needs.Values.Any(n => n.OpenNow);
            var byId = all.Where(p => p.Latitude != 0)
                // Nhóm hẹn đi ăn / đi chơi: khách sạn chỉ xét khi có người nói tới
                .Where(p => anyHotel || p.Categories.Any(c => c.Slug != "hotel"))
                .Where(p => !openNow || OpeningHours.GetStatus(p.HoursJson)?.IsOpen != false)
                .ToDictionary(p => p.Id);
            var places = byId.Values.Select(p => new GroupRanker.Candidate(p.Id, p.Name, p.Latitude, p.Longitude, p.Rating, p.ReviewCount,
                p.PriceMin, p.Categories.Select(c => c.Slug).ToList())).ToList();

            GroupRanker.Person Person(GroupMember m, IReadOnlyDictionary<int, double>? rel, IReadOnlySet<int>? must) =>
                new(m.Id, m.Name, m.Lat!.Value, m.Lng!.Value, AssistantController.Transports[m.Transport!].Km, needs[m.Id].MaxPrice,
                    needs[m.Id].Types.ToHashSet(), rel, must);

            // Ăn chay: chỉ nhận nơi ghi rõ "chay" (giữ dấu để không lẫn "chạy", "cháy") hoặc AI thấy có món chay
            HashSet<int>? vegetarian = null;
            if (ready.Any(m => WantsVegetarian(m.Need)))
            {
                vegetarian = byId.Values.Where(p => SaysVegetarian.IsMatch($"{p.Name} {p.GoogleCategory} {p.Description}".Normalize(NormalizationForm.FormC)))
                    .Select(p => p.Id).ToHashSet();
                vegetarian.UnionWith((await _ai.SearchAsync("món chay", byId.Keys, ct) ?? new()).Where(h => h.Matched != false).Select(h => h.Id));
            }
            var people = ready.Select(m => Person(m, null, WantsVegetarian(m.Need) ? vegetarian : null)).ToList();

            var notes = ready.Where(m => AskFirst.IsMatch(VnText.Fold(m.Need)))
                .Select(m => $"{m.Name} ghi “{m.Need}”: dữ liệu không đủ để chắc món nào an toàn, nhóm nên hỏi quán trước.").ToList();
            var common = places.Where(c => people.All(p => GroupRanker.Feasible(p, c))).Select(c => c.Id).ToList();
            if (common.Count == 0)
                return new RoomResult(new(), "Chưa có nơi nào thoả điều kiện bắt buộc của tất cả mọi người. " + RelaxText(GroupRanker.BestRelax(people, places))
                    + (openNow ? " Có người cần quán đang mở cửa nên những nơi đã đóng không được tính." : ""), notes);

            // Mức khớp món / không gian, chỉ tính trong vùng chung; nhiều người cùng ý chỉ hỏi AI một lần
            var queries = needs.Values.Select(n => n.Query).Where(q => q.Length > 0).Distinct().ToList();
            // Score = null: câu không nêu món hay kiểu quán nào để so (vd. AI tắt, "quán ngon dưới 100k")
            var found = new Dictionary<string, (Dictionary<int, double>? Score, Dictionary<int, string> Reason, bool ByAi)>();
            foreach (var q in queries) found[q] = await FindAsync(q, byId, common, ct);
            if (found.Values.Any(f => !f.ByAi)) notes.Add("Trợ lý AI đang tắt nên lần này chỉ so theo từ khoá.");
            foreach (var m in ready.Where(m => needs[m.Id].Query is { Length: > 0 } q && found[q].Score?.Count == 0))
                notes.Add($"Trong vùng cả nhóm cùng đi được chưa thấy nơi nào đúng “{needs[m.Id].Query}” của {m.Name}.");
            people = people.Select(p => needs[p.Id].Query is { Length: > 0 } q ? p with { Relevance = found[q].Score } : p).ToList();

            var picks = GroupRanker.Choose(people, places);
            if (picks.Count == 0)
                return new RoomResult(new(), "Có nơi cả nhóm cùng đi được nhưng chưa nơi nào đúng món hay kiểu quán ai muốn. Mọi người thử nói lại nhu cầu nhé.", notes);
            return new RoomResult(picks.Select(k =>
            {
                var p = byId[k.Place.Id];
                var shares = k.Shares.Select((s, i) => new RoomShare(s.PersonId, people[i].Name, Math.Round(s.Km, 1), s.Relevance >= GroupRanker.Fit,
                    needs[s.PersonId].Query is { Length: > 0 } q ? found[q].Reason.GetValueOrDefault(p.Id) : null)).ToList();
                return new RoomPick(p.Id, p.Name, p.Address, p.Latitude, p.Longitude, p.ThumbUrl ?? p.ImageUrl, p.FallbackImage, p.Rating,
                    p.ReviewCount, p.PriceText, Why(shares), shares);
            }).ToList(), $"Trong {common.Count.ToString("N0", Vi)} nơi thoả điều kiện của cả {ready.Count} người, đây là các lựa chọn cân bằng nhất.", notes);
        }

        private static readonly System.Globalization.CultureInfo Vi = System.Globalization.CultureInfo.GetCultureInfo("vi-VN");

        /// <summary>Nói rõ ai được đúng ý, ai nhường: ghép từ số liệu nên không có chỗ cho AI bịa.</summary>
        public static string Why(IReadOnlyList<RoomShare> shares)
        {
            var fits = shares.Where(s => s.Fits).Select(s => s.Name).ToList();
            var gives = shares.Where(s => !s.Fits).Select(s => s.Name).ToList();
            var text = gives.Count == 0 ? "Hợp ý cả nhóm." : $"Đúng ý {string.Join(", ", fits)}; {string.Join(", ", gives)} nhường lần này.";
            var far = shares.MaxBy(s => s.Km)!;
            var near = shares.MinBy(s => s.Km)!;
            return text + (far.Km - near.Km >= 1
                ? $" {far.Name} đi xa nhất ({far.Km.ToString("0.#", Vi)} km), {near.Name} gần nhất ({near.Km.ToString("0.#", Vi)} km)."
                : $" Quãng đường của mọi người gần như bằng nhau (khoảng {far.Km.ToString("0.#", Vi)} km).");
        }

        public static string RelaxText(GroupRanker.Relax? r) => r == null
            ? "Mọi người thử chọn nơi xuất phát gần nhau hơn, đổi phương tiện hoặc nới giá nhé."
            : (r.What switch
            {
                GroupRanker.Limit.Distance => $"Nếu {r.Who.Name} đi phương tiện xa hơn",
                GroupRanker.Limit.Price => $"Nếu {r.Who.Name} nới mức giá",
                _ => $"Nếu {r.Who.Name} chấp nhận quán chưa chắc có món chay",
            }) + $" thì có thêm {r.Count.ToString("N0", Vi)} nơi để chọn.";

        private async Task<(Dictionary<int, double>? Score, Dictionary<int, string> Reason, bool ByAi)> FindAsync(
            string query, Dictionary<int, PlaceListItemDto> byId, IReadOnlyCollection<int> allowed, CancellationToken ct)
        {
            // "lẩu hoặc nướng": tìm từng vế, nơi chỉ có lẩu cũng là đúng ý
            List<RoomHit>? hits = new();
            foreach (var part in Regex.Split(query, @"\s+hoặc\s+", RegexOptions.IgnoreCase))
                if (await _ai.SearchAsync(part, allowed, ct) is { } more) hits.AddRange(more);
                else { hits = null; break; }
            var byAi = hits != null;
            // AI tắt: "lẩu hoặc nướng, dưới 300k" -> [lẩu], [nướng]; nơi khớp là nơi có từ của ít nhất một ý
            if (hits == null)
            {
                var wants = Regex.Split(VnText.Fold(query), @"[,;.]|\b(?:hoac|hay|va)\b")
                    .Select(part => Regex.Matches(part, @"\w+").Select(m => m.Value).Where(w => !Filler.Contains(w) && !char.IsDigit(w[0])).ToList())
                    .Where(words => words.Count > 0).ToList();
                if (wants.Count == 0) return (null, new(), false);
                hits = allowed.Select(id =>
                {
                    var has = Regex.Matches(byId[id].SearchText, @"\w+").Select(m => m.Value).ToHashSet();
                    return new RoomHit(id, wants.Select(words => words.Count(has.Contains) / (double)words.Count).DefaultIfEmpty().Max(), null, null);
                }).Where(h => h.Score >= 0.5).ToList();
            }
            hits = hits.Where(h => h.Matched != false).GroupBy(h => h.Id).Select(g => g.MaxBy(h => h.Fit ?? h.Score)!).ToList();
            // Không chia cho điểm cao nhất trong vùng chung: vùng chỉ có nơi khớp kém thì nơi đó cũng thành "đúng ý".
            // Nhân 2,5: trên 863 cặp đã chấm (ai/eval_search) mốc "đúng ý" (0,5) hợp nhất là một phần năm mức của nơi khớp nhất
            return (hits.ToDictionary(h => h.Id, h => Math.Min(h.Fit * 2.5 ?? h.Score, 1)),
                hits.Where(h => !string.IsNullOrWhiteSpace(h.Reason)).ToDictionary(h => h.Id, h => h.Reason!), byAi);
        }

        // ── Phụ trợ ──

        private async Task<GroupRoom> RoomAsync(string code)
        {
            var now = DateTime.UtcNow;
            return await _db.GroupRooms.Include(r => r.Members).FirstOrDefaultAsync(r => r.Code == code && r.ExpiresAt > now)
                   ?? throw new RoomException(404, "Phòng không tồn tại hoặc đã hết hạn.");
        }

        private async Task<(GroupRoom, GroupMember)> EnterAsync(string code, string? token)
        {
            var room = await RoomAsync(code);
            return (room, Find(room, token) ?? throw new RoomException(401, "Bạn chưa vào phòng này."));
        }

        private static GroupMember? Find(GroupRoom room, string? token)
        {
            if (string.IsNullOrEmpty(token)) return null;
            var hash = Hash(token);
            return room.Members.FirstOrDefault(m => m.TokenHash == hash);
        }

        private static (GroupMember, string) NewMember(string? name)
        {
            var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
            return (new GroupMember { Name = Clean(name, 30) ?? throw new RoomException(400, "Bạn cho biết tên nhé."), TokenHash = Hash(token) }, token);
        }

        private static RoomException NameTaken(string name) => new(409, $"Trong phòng đã có người tên {name}, bạn thêm họ hoặc biệt danh nhé.");

        private static string? Clean(string? s, int max)
        {
            s = Regex.Replace(s ?? "", @"\s+", " ").Trim();
            return s.Length == 0 ? null : s[..Math.Min(s.Length, max)].Trim();
        }
    }
}
