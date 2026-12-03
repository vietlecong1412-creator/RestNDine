using System.Security.Claims;
using DACS.Data;
using DACS.Helpers;
using DACS.Models;
using Microsoft.EntityFrameworkCore;

namespace DACS.Services
{
    public enum HelpfulVoteStatus
    {
        Success,
        NotFound,
        AlreadyVoted
    }

    public record HelpfulVoteResult(HelpfulVoteStatus Status, int HelpfulCount = 0);

    /// <summary>
    /// Nghiệp vụ bình luận và vote "Hữu ích", dùng chung cho web (MVC) và API mobile.
    /// Các controller chỉ còn lo kiểm tra quyền xem địa điểm và định dạng response.
    /// </summary>
    public class PlaceReviewService
    {
        public const int MaxCommentLength = 2000;

        private readonly ApplicationDbContext _context;
        private readonly IReviewAnalysisQueue _analysis;
        private readonly Repositories.IPlaceRepository _repo;

        public PlaceReviewService(ApplicationDbContext context, IReviewAnalysisQueue analysis, Repositories.IPlaceRepository repo)
        {
            _context = context;
            _analysis = analysis;
            _repo = repo;
        }

        /// <param name="place">Place đang được DbContext theo dõi.</param>
        public async Task<PlaceComment> AddCommentAsync(Place place, string userId, string content, int rating)
        {
            var comment = new PlaceComment
            {
                PlaceId = place.Id,
                Content = content.Trim(),
                Rating = Math.Clamp(rating, 1, 5),
                UserId = userId,
                CreatedAt = DateTime.UtcNow,
                Source = ReviewSource.App
            };
            _context.PlaceComments.Add(comment);

            await _context.SaveChangesAsync();

            // AI chấm bình luận mới và viết lại tóm tắt ở nền (bản cũ vẫn hiện trong lúc chờ)
            _analysis.Enqueue(place.Id);

            // Điểm gộp và số đánh giá trên danh sách/bản đồ đổi theo bình luận mới
            _repo.InvalidatePlaceCaches();
            return comment;
        }

        public async Task<HelpfulVoteResult> VoteHelpfulAsync(int commentId, string userId, ClaimsPrincipal user)
        {
            var comment = await _context.PlaceComments
                .AsNoTracking()
                .Include(c => c.Place)
                .FirstOrDefaultAsync(c => c.Id == commentId);
            if (comment?.Place == null || !PlaceAccess.CanView(comment.Place, user))
                return new HelpfulVoteResult(HelpfulVoteStatus.NotFound);

            if (await _context.CommentHelpfulVotes.AnyAsync(v => v.CommentId == commentId && v.UserId == userId))
                return new HelpfulVoteResult(HelpfulVoteStatus.AlreadyVoted);

            // Retry chạy lại cả khối, nên phiếu của lần thử trước phải được gỡ khỏi change tracker
            CommentHelpfulVote? vote = null;
            var strategy = _context.Database.CreateExecutionStrategy();
            return await strategy.ExecuteAsync(async () =>
            {
                if (vote != null) _context.Entry(vote).State = EntityState.Detached;

                await using var transaction = await _context.Database.BeginTransactionAsync();

                vote = new CommentHelpfulVote { CommentId = commentId, UserId = userId, VotedAt = DateTime.UtcNow };
                _context.CommentHelpfulVotes.Add(vote);
                try
                {
                    await _context.SaveChangesAsync();
                }
                catch (DbUpdateException ex) when (DbErrors.IsUniqueViolation(ex))
                {
                    // Hai request cùng lúc đều qua bước kiểm tra trên; khóa chính (CommentId, UserId) chặn request sau
                    _context.Entry(vote).State = EntityState.Detached;
                    return new HelpfulVoteResult(HelpfulVoteStatus.AlreadyVoted);
                }

                // Tăng bằng SQL để các vote đồng thời của nhiều người không ghi đè nhau
                await _context.PlaceComments
                    .Where(c => c.Id == commentId)
                    .ExecuteUpdateAsync(s => s.SetProperty(c => c.HelpfulCount, c => c.HelpfulCount + 1));

                var helpfulCount = await _context.PlaceComments
                    .Where(c => c.Id == commentId)
                    .Select(c => c.HelpfulCount)
                    .FirstAsync();

                await transaction.CommitAsync();
                return new HelpfulVoteResult(HelpfulVoteStatus.Success, helpfulCount);
            });
        }
    }
}
