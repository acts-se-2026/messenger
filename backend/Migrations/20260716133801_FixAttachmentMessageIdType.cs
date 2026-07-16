using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace WebAPIClient.Migrations
{
    /// <inheritdoc />
    public partial class FixAttachmentMessageIdType : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "FK_Attachments_Messages_MessageId1",
                table: "Attachments");

            migrationBuilder.DropForeignKey(
                name: "FK_Attachments_Users_UploaderId1",
                table: "Attachments");

            migrationBuilder.DropIndex(
                name: "IX_Attachments_MessageId1",
                table: "Attachments");

            migrationBuilder.DropIndex(
                name: "IX_Attachments_UploaderId1",
                table: "Attachments");

            migrationBuilder.DropColumn(
                name: "MessageId1",
                table: "Attachments");

            migrationBuilder.DropColumn(
                name: "UploaderId1",
                table: "Attachments");

            migrationBuilder.AlterColumn<Guid>(
                name: "UploaderId",
                table: "Attachments",
                type: "TEXT",
                nullable: false,
                oldClrType: typeof(int),
                oldType: "INTEGER");

            migrationBuilder.AlterColumn<Guid>(
                name: "MessageId",
                table: "Attachments",
                type: "TEXT",
                nullable: true,
                oldClrType: typeof(int),
                oldType: "INTEGER",
                oldNullable: true);

            migrationBuilder.CreateIndex(
                name: "IX_Attachments_MessageId",
                table: "Attachments",
                column: "MessageId");

            migrationBuilder.CreateIndex(
                name: "IX_Attachments_UploaderId",
                table: "Attachments",
                column: "UploaderId");

            migrationBuilder.AddForeignKey(
                name: "FK_Attachments_Messages_MessageId",
                table: "Attachments",
                column: "MessageId",
                principalTable: "Messages",
                principalColumn: "MessageId");

            migrationBuilder.AddForeignKey(
                name: "FK_Attachments_Users_UploaderId",
                table: "Attachments",
                column: "UploaderId",
                principalTable: "Users",
                principalColumn: "Id",
                onDelete: ReferentialAction.Cascade);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "FK_Attachments_Messages_MessageId",
                table: "Attachments");

            migrationBuilder.DropForeignKey(
                name: "FK_Attachments_Users_UploaderId",
                table: "Attachments");

            migrationBuilder.DropIndex(
                name: "IX_Attachments_MessageId",
                table: "Attachments");

            migrationBuilder.DropIndex(
                name: "IX_Attachments_UploaderId",
                table: "Attachments");

            migrationBuilder.AlterColumn<int>(
                name: "UploaderId",
                table: "Attachments",
                type: "INTEGER",
                nullable: false,
                oldClrType: typeof(Guid),
                oldType: "TEXT");

            migrationBuilder.AlterColumn<int>(
                name: "MessageId",
                table: "Attachments",
                type: "INTEGER",
                nullable: true,
                oldClrType: typeof(Guid),
                oldType: "TEXT",
                oldNullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "MessageId1",
                table: "Attachments",
                type: "TEXT",
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "UploaderId1",
                table: "Attachments",
                type: "TEXT",
                nullable: true);

            migrationBuilder.CreateIndex(
                name: "IX_Attachments_MessageId1",
                table: "Attachments",
                column: "MessageId1");

            migrationBuilder.CreateIndex(
                name: "IX_Attachments_UploaderId1",
                table: "Attachments",
                column: "UploaderId1");

            migrationBuilder.AddForeignKey(
                name: "FK_Attachments_Messages_MessageId1",
                table: "Attachments",
                column: "MessageId1",
                principalTable: "Messages",
                principalColumn: "MessageId");

            migrationBuilder.AddForeignKey(
                name: "FK_Attachments_Users_UploaderId1",
                table: "Attachments",
                column: "UploaderId1",
                principalTable: "Users",
                principalColumn: "Id");
        }
    }
}
