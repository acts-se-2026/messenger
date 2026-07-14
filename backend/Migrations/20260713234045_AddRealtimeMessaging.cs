using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace WebAPIClient.Migrations
{
    /// <inheritdoc />
    public partial class AddRealtimeMessaging : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<long>(
                name: "NextMessageSeq",
                table: "Chats",
                type: "INTEGER",
                nullable: false,
                defaultValue: 0L);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "NextMessageSeq",
                table: "Chats");
        }
    }
}
