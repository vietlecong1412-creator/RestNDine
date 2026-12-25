using DACS.Models;
using Microsoft.AspNetCore.DataProtection.EntityFrameworkCore;
using Microsoft.AspNetCore.Identity.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;

namespace DACS.Data
{
    public class ApplicationDbContext : IdentityDbContext, IDataProtectionKeyContext
    {
        public ApplicationDbContext(DbContextOptions<ApplicationDbContext> options)
         : base(options)
        {
        }

        /// <summary>Cho lớp con theo từng hệ quản trị (vd. SqlServerDbContext) có migration riêng.</summary>
        protected ApplicationDbContext(DbContextOptions options)
         : base(options)
        {
        }

        // ── Bảng mới (Places) ──
        public DbSet<PlaceCategory> PlaceCategories { get; set; }
        public DbSet<Place> Places { get; set; }
        public DbSet<PlaceComment> PlaceComments { get; set; }
        public DbSet<PlaceImage> PlaceImages { get; set; }

        // ── Vote hữu ích ──
        public DbSet<CommentHelpfulVote> CommentHelpfulVotes { get; set; }

        // ── Chat thời gian thực ──
        public DbSet<ChatMessage> ChatMessages { get; set; }

        // ── Giao dịch VNPay mua banner ──
        public DbSet<BannerPayment> BannerPayments { get; set; }

        // ── Dữ liệu Google Maps / lưu địa điểm ──
        public DbSet<PlaceAttribute> PlaceAttributes { get; set; }
        public DbSet<SavedPlace> SavedPlaces { get; set; }
        public DbSet<UserPreference> UserPreferences { get; set; }
        public DbSet<AssistantEvent> AssistantEvents { get; set; }

        // ── Phòng chọn quán cho cả nhóm ──
        public DbSet<GroupRoom> GroupRooms { get; set; }
        public DbSet<GroupMember> GroupMembers { get; set; }

        /// <summary>Khoá Data Protection (cookie đăng nhập, link chia sẻ danh sách): lưu trong CSDL để không mất khi Render khởi động lại container.</summary>
        public DbSet<Microsoft.AspNetCore.DataProtection.EntityFrameworkCore.DataProtectionKey> DataProtectionKeys { get; set; }

        protected override void OnModelCreating(ModelBuilder builder)
        {
            base.OnModelCreating(builder);

            // PostgreSQL: unaccent() để tìm không dấu ("phuc vu" khớp "phục vụ"); SQL Server dùng collation *_CI_AI
            if (Database.IsNpgsql())
                builder.HasPostgresExtension("unaccent");

            // ── Places: dữ liệu Google Maps ──
            builder.Entity<Place>()
                .HasIndex(p => p.GooglePlaceId);

            // ── PlaceComments: nguồn Google + chỉ mục cho sắp xếp ──
            builder.Entity<PlaceComment>()
                .HasIndex(c => c.ExternalId)
                .IsUnique()
                .HasFilter(Database.IsNpgsql() ? "\"ExternalId\" IS NOT NULL" : "[ExternalId] IS NOT NULL");

            builder.Entity<PlaceComment>()
                .HasIndex(c => new { c.PlaceId, c.GoogleRank });
            builder.Entity<PlaceComment>()
                .HasIndex(c => new { c.PlaceId, c.CreatedAt });
            builder.Entity<PlaceComment>()
                .HasIndex(c => new { c.PlaceId, c.Rating });
            // Điểm gộp chỉ cộng bình luận của app (vài chục dòng trong ~277k): tìm theo Source trước,
            // không phải quét cả bảng kèm nội dung dài (làm truy vấn danh sách lúc khởi động quá 30 giây)
            builder.Entity<PlaceComment>()
                .HasIndex(c => new { c.Source, c.PlaceId, c.Rating });

            // ── PlaceImages: nhóm ảnh + thứ tự ──
            builder.Entity<PlaceImage>()
                .Property(i => i.Category)
                .HasDefaultValue("all");
            builder.Entity<PlaceImage>()
                .HasIndex(i => new { i.PlaceId, i.Category, i.SortOrder });

            // ── PlaceAttributes: mỗi nơi không trùng (nhóm, nhãn) ──
            builder.Entity<PlaceAttribute>()
                .HasOne(a => a.Place)
                .WithMany(p => p.Attributes)
                .HasForeignKey(a => a.PlaceId)
                .OnDelete(DeleteBehavior.Cascade);
            builder.Entity<PlaceAttribute>()
                .HasIndex(a => new { a.PlaceId, a.Group, a.Label })
                .IsUnique();

            // ── SavedPlaces: khoá ghép, xoá user hoặc nơi thì xoá luôn mục đã lưu ──
            // (FK Places.OwnerId không xoá dây chuyền nên SQL Server không báo nhiều đường cascade.)
            builder.Entity<SavedPlace>()
                .HasKey(s => new { s.UserId, s.PlaceId, s.ListName });
            builder.Entity<SavedPlace>()
                .HasOne(s => s.User)
                .WithMany()
                .HasForeignKey(s => s.UserId)
                .OnDelete(DeleteBehavior.Cascade);
            builder.Entity<SavedPlace>()
                .HasOne(s => s.Place)
                .WithMany()
                .HasForeignKey(s => s.PlaceId)
                .OnDelete(DeleteBehavior.Cascade);
            builder.Entity<SavedPlace>()
                .HasIndex(s => new { s.UserId, s.CreatedAt });

            // ── Trợ lý chat: sở thích + lịch sử gợi ý/đã xem, xoá user hoặc nơi thì xoá theo ──
            builder.Entity<UserPreference>()
                .HasOne(p => p.User).WithMany().HasForeignKey(p => p.UserId).OnDelete(DeleteBehavior.Cascade);
            builder.Entity<UserPreference>().HasIndex(p => p.UserId);
            builder.Entity<AssistantEvent>()
                .HasOne(e => e.User).WithMany().HasForeignKey(e => e.UserId).OnDelete(DeleteBehavior.Cascade);
            builder.Entity<AssistantEvent>()
                .HasOne(e => e.Place).WithMany().HasForeignKey(e => e.PlaceId).OnDelete(DeleteBehavior.Cascade);
            builder.Entity<AssistantEvent>().HasIndex(e => new { e.UserId, e.At });

            // ── Phòng nhóm: mã phòng không trùng, tên không trùng trong một phòng, xoá phòng là xoá hết thành viên ──
            builder.Entity<GroupRoom>().HasIndex(r => r.Code).IsUnique();
            builder.Entity<GroupRoom>().HasIndex(r => r.ExpiresAt);
            builder.Entity<GroupRoom>().Property(r => r.Round).IsConcurrencyToken();
            builder.Entity<GroupRoom>().Property(r => r.Status).IsConcurrencyToken();   // đang tìm lại mà phòng được chốt thì không mở lại
            builder.Entity<GroupMember>()
                .HasOne(m => m.Room).WithMany(r => r.Members).HasForeignKey(m => m.RoomId).OnDelete(DeleteBehavior.Cascade);
            builder.Entity<GroupMember>().HasIndex(m => new { m.RoomId, m.Name }).IsUnique();

            // Cột *Json: PostgreSQL dùng jsonb; SQL Server để mặc định nvarchar(max).
            if (Database.IsNpgsql())
            {
                foreach (var entity in builder.Model.GetEntityTypes())
                {
                    foreach (var prop in entity.GetProperties())
                    {
                        if (prop.ClrType == typeof(string) && prop.Name.EndsWith("Json", StringComparison.Ordinal))
                            prop.SetColumnType("jsonb");
                    }
                }
            }

            // Một Place có thể thuộc nhiều Category và ngược lại
            builder.Entity<Place>()
                .HasMany(p => p.Categories)
                .WithMany(c => c.Places)
                .UsingEntity(j => j.ToTable("PlaceCategoryAssignments"));

            // Composite PK: (CommentId, UserId) → mỗi user chỉ vote 1 lần / bình luận
            builder.Entity<CommentHelpfulVote>()
                .HasKey(v => new { v.CommentId, v.UserId });

            // Index để query nhanh "user đã vote những bình luận nào"
            builder.Entity<CommentHelpfulVote>()
                .HasIndex(v => v.UserId);

            // Configure ChatMessage relationships with Restrict to avoid multiple cascading path conflicts
            builder.Entity<ChatMessage>()
                .HasOne(m => m.Sender)
                .WithMany()
                .HasForeignKey(m => m.SenderId)
                .OnDelete(DeleteBehavior.Restrict);

            builder.Entity<ChatMessage>()
                .HasOne(m => m.Receiver)
                .WithMany()
                .HasForeignKey(m => m.ReceiverId)
                .OnDelete(DeleteBehavior.Restrict);

            builder.Entity<ChatMessage>()
                .HasOne(m => m.Place)
                .WithMany()
                .HasForeignKey(m => m.PlaceId)
                .OnDelete(DeleteBehavior.Cascade);

            // Index for faster history query
            builder.Entity<ChatMessage>()
                .HasIndex(m => new { m.PlaceId, m.SenderId, m.ReceiverId });

            builder.Entity<BannerPayment>()
                .HasIndex(p => p.TxnRef)
                .IsUnique();

            // Xóa user vẫn giữ lịch sử giao dịch
            builder.Entity<BannerPayment>()
                .HasOne(p => p.User)
                .WithMany()
                .HasForeignKey(p => p.UserId)
                .OnDelete(DeleteBehavior.SetNull);
        }
    }
}
