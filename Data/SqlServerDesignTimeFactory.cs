using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace DACS.Data
{
    /// <summary>
    /// Dùng cho lệnh "dotnet ef ... --context SqlServerDbContext" (tạo migration / cập nhật CSDL SQL Server trên máy).
    /// Chuỗi kết nối lấy từ biến môi trường RESTNDINE_SQLSERVER, mặc định là CSDL RestNDine trên .\SQLEXPRESS.
    /// </summary>
    public class SqlServerDesignTimeFactory : IDesignTimeDbContextFactory<SqlServerDbContext>
    {
        public SqlServerDbContext CreateDbContext(string[] args)
        {
            var cs = Environment.GetEnvironmentVariable("RESTNDINE_SQLSERVER")
                     ?? @"Server=.\SQLEXPRESS;Database=RestNDine;Trusted_Connection=True;TrustServerCertificate=True;MultipleActiveResultSets=True";
            var options = new DbContextOptionsBuilder<SqlServerDbContext>()
                .UseSqlServer(cs)
                .Options;
            return new SqlServerDbContext(options);
        }
    }
}
