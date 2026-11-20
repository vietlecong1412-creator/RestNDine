using DACS.Models;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage.ValueConversion;

namespace DACS.Data
{
    /// <summary>
    /// Cùng mô hình với ApplicationDbContext nhưng chạy trên SQL Server (CSDL test trên máy).
    /// Là một kiểu riêng để có bộ migration riêng (Migrations/SqlServer), không lẫn với migration PostgreSQL của Supabase.
    /// </summary>
    public class SqlServerDbContext : ApplicationDbContext
    {
        public SqlServerDbContext(DbContextOptions<SqlServerDbContext> options) : base(options)
        {
        }

        protected override void OnModelCreating(ModelBuilder builder)
        {
            base.OnModelCreating(builder);

            // SQL Server cấm một bảng bị xóa dây chuyền theo hai đường: xóa user đã xóa bình luận của họ,
            // và bình luận lại xóa phiếu "Hữu ích". Bỏ đường user → phiếu; code xóa user tự xóa phiếu trước.
            builder.Entity<CommentHelpfulVote>()
                .HasOne(v => v.User)
                .WithMany()
                .HasForeignKey(v => v.UserId)
                .OnDelete(DeleteBehavior.NoAction);
        }

        protected override void ConfigureConventions(ModelConfigurationBuilder configurationBuilder)
        {
            base.ConfigureConventions(configurationBuilder);

            // Cột datetime2 không lưu "UTC hay giờ địa phương". Code luôn ghi giờ UTC, nên khi đọc ra gắn lại Kind = Utc,
            // để JSON có hậu tố Z và app đổi đúng sang giờ Việt Nam (PostgreSQL timestamptz tự làm việc này).
            configurationBuilder.Properties<DateTime>().HaveConversion<UtcDateTimeConverter>();
            configurationBuilder.Properties<DateTime?>().HaveConversion<UtcNullableDateTimeConverter>();
        }

        private sealed class UtcDateTimeConverter : ValueConverter<DateTime, DateTime>
        {
            public UtcDateTimeConverter() : base(
                v => v.Kind == DateTimeKind.Local ? v.ToUniversalTime() : v,
                v => DateTime.SpecifyKind(v, DateTimeKind.Utc))
            {
            }
        }

        private sealed class UtcNullableDateTimeConverter : ValueConverter<DateTime?, DateTime?>
        {
            public UtcNullableDateTimeConverter() : base(
                v => v.HasValue && v.Value.Kind == DateTimeKind.Local ? v.Value.ToUniversalTime() : v,
                v => v.HasValue ? DateTime.SpecifyKind(v.Value, DateTimeKind.Utc) : v)
            {
            }
        }
    }
}
