using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace DACS.Migrations.SqlServer
{
    /// <inheritdoc />
    public partial class AddCommentSourceIndex : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_Source_PlaceId_Rating",
                table: "PlaceComments",
                columns: new[] { "Source", "PlaceId", "Rating" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_Source_PlaceId_Rating",
                table: "PlaceComments");
        }
    }
}
