using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace DACS.Data
{
    /// <summary>
    /// Dùng cho lệnh "dotnet ef ... --context ApplicationDbContext" (migration PostgreSQL / Supabase, thư mục Migrations).
    /// Không có factory này, dotnet ef dựng app theo appsettings.Development.json (Provider = SqlServer) và sinh nhầm
    /// migration SQL Server. Chuỗi kết nối lấy từ biến môi trường RESTNDINE_POSTGRES; tạo migration không cần kết nối,
    /// nên mặc định trỏ tới một Postgres trên máy.
    /// </summary>
    public class NpgsqlDesignTimeFactory : IDesignTimeDbContextFactory<ApplicationDbContext>
    {
        public ApplicationDbContext CreateDbContext(string[] args)
        {
            var cs = Environment.GetEnvironmentVariable("RESTNDINE_POSTGRES")
                     ?? "Host=localhost;Port=5432;Database=restndine;Username=postgres";
            var options = new DbContextOptionsBuilder<ApplicationDbContext>()
                .UseNpgsql(cs)
                .Options;
            return new ApplicationDbContext(options);
        }
    }
}
