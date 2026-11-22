using System;
using Microsoft.EntityFrameworkCore.Migrations;
using Npgsql.EntityFrameworkCore.PostgreSQL.Metadata;

#nullable disable

namespace DACS.Migrations
{
    /// <inheritdoc />
    public partial class AddGoogleMapsData : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_PlaceImages_PlaceId",
                table: "PlaceImages");

            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_PlaceId",
                table: "PlaceComments");

            migrationBuilder.AddColumn<string>(
                name: "AiAnalysisJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "AiAnalyzedAt",
                table: "Places",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "BusinessStatus",
                table: "Places",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<string>(
                name: "GoogleCategory",
                table: "Places",
                type: "character varying(120)",
                maxLength: 120,
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "GoogleFetchedAt",
                table: "Places",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "GoogleMatch",
                table: "Places",
                type: "character varying(20)",
                maxLength: 20,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "GooglePlaceId",
                table: "Places",
                type: "character varying(64)",
                maxLength: 64,
                nullable: true);

            migrationBuilder.AddColumn<double>(
                name: "GoogleRating",
                table: "Places",
                type: "double precision",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "GoogleRatingHistogramJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "GoogleReviewCount",
                table: "Places",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "GoogleReviewSummary",
                table: "Places",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "GoogleSummary",
                table: "Places",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "HotelInfoJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "HoursJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "LinksJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "LocatedIn",
                table: "Places",
                type: "character varying(200)",
                maxLength: 200,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "PlusCode",
                table: "Places",
                type: "character varying(80)",
                maxLength: 80,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "PopularTimesJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "PriceDetailsJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "PriceMax",
                table: "Places",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "PriceMin",
                table: "Places",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "PriceReportCount",
                table: "Places",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "PriceUnit",
                table: "Places",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<string>(
                name: "ReviewTopicsJson",
                table: "Places",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "Category",
                table: "PlaceImages",
                type: "character varying(30)",
                maxLength: 30,
                nullable: false,
                defaultValue: "all");

            migrationBuilder.AddColumn<string>(
                name: "ExternalId",
                table: "PlaceImages",
                type: "character varying(200)",
                maxLength: 200,
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "Height",
                table: "PlaceImages",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "SortOrder",
                table: "PlaceImages",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<int>(
                name: "Source",
                table: "PlaceImages",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<string>(
                name: "ThumbUrl",
                table: "PlaceImages",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "Width",
                table: "PlaceImages",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "AnalyzedAt",
                table: "PlaceComments",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "AspectsJson",
                table: "PlaceComments",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "AttributesJson",
                table: "PlaceComments",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "AuthorInfo",
                table: "PlaceComments",
                type: "character varying(200)",
                maxLength: 200,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "ExternalId",
                table: "PlaceComments",
                type: "character varying(200)",
                maxLength: 200,
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "GoogleLikes",
                table: "PlaceComments",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<int>(
                name: "GoogleRank",
                table: "PlaceComments",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "IsEdited",
                table: "PlaceComments",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<bool>(
                name: "IsTranslated",
                table: "PlaceComments",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<string>(
                name: "OriginalContent",
                table: "PlaceComments",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "OwnerResponse",
                table: "PlaceComments",
                type: "text",
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "OwnerResponseAt",
                table: "PlaceComments",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "PhotoUrlsJson",
                table: "PlaceComments",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "ScrapedAt",
                table: "PlaceComments",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<short>(
                name: "Sentiment",
                table: "PlaceComments",
                type: "smallint",
                nullable: true);

            migrationBuilder.AddColumn<double>(
                name: "SentimentScore",
                table: "PlaceComments",
                type: "double precision",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "Source",
                table: "PlaceComments",
                type: "integer",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<string>(
                name: "SubRatingsJson",
                table: "PlaceComments",
                type: "jsonb",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "PlaceAttributes",
                columns: table => new
                {
                    Id = table.Column<int>(type: "integer", nullable: false)
                        .Annotation("Npgsql:ValueGenerationStrategy", NpgsqlValueGenerationStrategy.IdentityByDefaultColumn),
                    PlaceId = table.Column<int>(type: "integer", nullable: false),
                    Group = table.Column<string>(type: "character varying(100)", maxLength: 100, nullable: false),
                    Label = table.Column<string>(type: "character varying(150)", maxLength: 150, nullable: false),
                    IsAvailable = table.Column<bool>(type: "boolean", nullable: false),
                    SortOrder = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_PlaceAttributes", x => x.Id);
                    table.ForeignKey(
                        name: "FK_PlaceAttributes_Places_PlaceId",
                        column: x => x.PlaceId,
                        principalTable: "Places",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "SavedPlaces",
                columns: table => new
                {
                    UserId = table.Column<string>(type: "text", nullable: false),
                    PlaceId = table.Column<int>(type: "integer", nullable: false),
                    ListName = table.Column<string>(type: "character varying(50)", maxLength: 50, nullable: false),
                    CreatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_SavedPlaces", x => new { x.UserId, x.PlaceId, x.ListName });
                    table.ForeignKey(
                        name: "FK_SavedPlaces_AspNetUsers_UserId",
                        column: x => x.UserId,
                        principalTable: "AspNetUsers",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_SavedPlaces_Places_PlaceId",
                        column: x => x.PlaceId,
                        principalTable: "Places",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Places_GooglePlaceId",
                table: "Places",
                column: "GooglePlaceId");

            migrationBuilder.CreateIndex(
                name: "IX_PlaceImages_PlaceId_Category_SortOrder",
                table: "PlaceImages",
                columns: new[] { "PlaceId", "Category", "SortOrder" });

            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_ExternalId",
                table: "PlaceComments",
                column: "ExternalId",
                unique: true,
                filter: "\"ExternalId\" IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_PlaceId_CreatedAt",
                table: "PlaceComments",
                columns: new[] { "PlaceId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_PlaceId_GoogleRank",
                table: "PlaceComments",
                columns: new[] { "PlaceId", "GoogleRank" });

            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_PlaceId_Rating",
                table: "PlaceComments",
                columns: new[] { "PlaceId", "Rating" });

            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_Source_PlaceId_Rating",
                table: "PlaceComments",
                columns: new[] { "Source", "PlaceId", "Rating" });

            migrationBuilder.CreateIndex(
                name: "IX_PlaceAttributes_PlaceId_Group_Label",
                table: "PlaceAttributes",
                columns: new[] { "PlaceId", "Group", "Label" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_SavedPlaces_PlaceId",
                table: "SavedPlaces",
                column: "PlaceId");

            migrationBuilder.CreateIndex(
                name: "IX_SavedPlaces_UserId_CreatedAt",
                table: "SavedPlaces",
                columns: new[] { "UserId", "CreatedAt" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "PlaceAttributes");

            migrationBuilder.DropTable(
                name: "SavedPlaces");

            migrationBuilder.DropIndex(
                name: "IX_Places_GooglePlaceId",
                table: "Places");

            migrationBuilder.DropIndex(
                name: "IX_PlaceImages_PlaceId_Category_SortOrder",
                table: "PlaceImages");

            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_ExternalId",
                table: "PlaceComments");

            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_PlaceId_CreatedAt",
                table: "PlaceComments");

            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_PlaceId_GoogleRank",
                table: "PlaceComments");

            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_PlaceId_Rating",
                table: "PlaceComments");

            migrationBuilder.DropIndex(
                name: "IX_PlaceComments_Source_PlaceId_Rating",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "AiAnalysisJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "AiAnalyzedAt",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "BusinessStatus",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleCategory",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleFetchedAt",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleMatch",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GooglePlaceId",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleRating",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleRatingHistogramJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleReviewCount",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleReviewSummary",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "GoogleSummary",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "HotelInfoJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "HoursJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "LinksJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "LocatedIn",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PlusCode",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PopularTimesJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PriceDetailsJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PriceMax",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PriceMin",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PriceReportCount",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "PriceUnit",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "ReviewTopicsJson",
                table: "Places");

            migrationBuilder.DropColumn(
                name: "Category",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "ExternalId",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "Height",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "SortOrder",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "Source",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "ThumbUrl",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "Width",
                table: "PlaceImages");

            migrationBuilder.DropColumn(
                name: "AnalyzedAt",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "AspectsJson",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "AttributesJson",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "AuthorInfo",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "ExternalId",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "GoogleLikes",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "GoogleRank",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "IsEdited",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "IsTranslated",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "OriginalContent",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "OwnerResponse",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "OwnerResponseAt",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "PhotoUrlsJson",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "ScrapedAt",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "Sentiment",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "SentimentScore",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "Source",
                table: "PlaceComments");

            migrationBuilder.DropColumn(
                name: "SubRatingsJson",
                table: "PlaceComments");

            migrationBuilder.CreateIndex(
                name: "IX_PlaceImages_PlaceId",
                table: "PlaceImages",
                column: "PlaceId");

            migrationBuilder.CreateIndex(
                name: "IX_PlaceComments_PlaceId",
                table: "PlaceComments",
                column: "PlaceId");
        }
    }
}
