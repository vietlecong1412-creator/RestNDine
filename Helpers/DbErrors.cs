using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace DACS.Helpers
{
    /// <summary>Nhận diện lỗi CSDL không phụ thuộc hệ quản trị (PostgreSQL trên Supabase, SQL Server trên máy).</summary>
    public static class DbErrors
    {
        /// <summary>Vi phạm khóa chính / chỉ mục unique (vd. hai request cùng bình chọn một bình luận).</summary>
        public static bool IsUniqueViolation(DbUpdateException ex) => ex.InnerException switch
        {
            PostgresException pg => pg.SqlState == PostgresErrorCodes.UniqueViolation,
            SqlException sql => sql.Number is 2601 or 2627,
            _ => false
        };
    }
}
