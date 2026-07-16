using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace WebAPIClient.Migrations
{
    /// <inheritdoc />
    public partial class AddBasicE2eeV1 : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "FK_ChatUsers_Users_UserId",
                table: "ChatUsers");

            migrationBuilder.DropIndex(
                name: "IX_Messages_ChatId",
                table: "Messages");

            migrationBuilder.AlterColumn<string>(
                name: "Content",
                table: "Messages",
                type: "TEXT",
                nullable: true,
                oldClrType: typeof(string),
                oldType: "TEXT",
                oldMaxLength: 4000);

            migrationBuilder.AddColumn<long>(
                name: "MembershipVersion",
                table: "Messages",
                type: "INTEGER",
                nullable: false,
                defaultValue: 0L);

            migrationBuilder.AddColumn<string>(
                name: "PayloadCiphertext",
                table: "Messages",
                type: "TEXT",
                nullable: false,
                defaultValue: "");

            migrationBuilder.AddColumn<string>(
                name: "PayloadMac",
                table: "Messages",
                type: "TEXT",
                maxLength: 32,
                nullable: false,
                defaultValue: "");

            migrationBuilder.AddColumn<string>(
                name: "PayloadNonce",
                table: "Messages",
                type: "TEXT",
                maxLength: 32,
                nullable: false,
                defaultValue: "");

            migrationBuilder.AddColumn<int>(
                name: "ProtocolVersion",
                table: "Messages",
                type: "INTEGER",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<int>(
                name: "SenderKeyVersion",
                table: "Messages",
                type: "INTEGER",
                nullable: false,
                defaultValue: 0);

            migrationBuilder.AddColumn<string>(
                name: "Signature",
                table: "Messages",
                type: "TEXT",
                maxLength: 128,
                nullable: false,
                defaultValue: "");

            migrationBuilder.AddColumn<long>(
                name: "HistorySharedFromSeq",
                table: "ChatUsers",
                type: "INTEGER",
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "JoinedAt",
                table: "ChatUsers",
                type: "TEXT",
                nullable: false,
                defaultValue: new DateTime(1, 1, 1, 0, 0, 0, 0, DateTimeKind.Unspecified));

            migrationBuilder.AddColumn<long>(
                name: "JoinedAtSeq",
                table: "ChatUsers",
                type: "INTEGER",
                nullable: false,
                defaultValue: 0L);

            migrationBuilder.AddColumn<long>(
                name: "MembershipVersion",
                table: "Chats",
                type: "INTEGER",
                nullable: false,
                defaultValue: 0L);

            migrationBuilder.CreateTable(
                name: "MessageKeyEnvelopes",
                columns: table => new
                {
                    MessageId = table.Column<Guid>(type: "TEXT", nullable: false),
                    RecipientUserId = table.Column<Guid>(type: "TEXT", nullable: false),
                    RecipientKeyVersion = table.Column<int>(type: "INTEGER", nullable: false),
                    CreatedByUserId = table.Column<Guid>(type: "TEXT", nullable: false),
                    CreatorKeyVersion = table.Column<int>(type: "INTEGER", nullable: false),
                    EnvelopeType = table.Column<int>(type: "INTEGER", nullable: false),
                    WrappingEphemeralPublicKey = table.Column<string>(type: "TEXT", maxLength: 64, nullable: false),
                    WrappedKeyNonce = table.Column<string>(type: "TEXT", maxLength: 32, nullable: false),
                    WrappedKeyCiphertext = table.Column<string>(type: "TEXT", maxLength: 64, nullable: false),
                    WrappedKeyMac = table.Column<string>(type: "TEXT", maxLength: 32, nullable: false),
                    EnvelopeSignature = table.Column<string>(type: "TEXT", maxLength: 128, nullable: false),
                    CreatedAt = table.Column<DateTime>(type: "TEXT", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MessageKeyEnvelopes", x => new { x.MessageId, x.RecipientUserId, x.RecipientKeyVersion });
                    table.ForeignKey(
                        name: "FK_MessageKeyEnvelopes_Messages_MessageId",
                        column: x => x.MessageId,
                        principalTable: "Messages",
                        principalColumn: "MessageId",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_MessageKeyEnvelopes_Users_CreatedByUserId",
                        column: x => x.CreatedByUserId,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                    table.ForeignKey(
                        name: "FK_MessageKeyEnvelopes_Users_RecipientUserId",
                        column: x => x.RecipientUserId,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "UserCryptoProfiles",
                columns: table => new
                {
                    UserId = table.Column<Guid>(type: "TEXT", nullable: false),
                    KeyVersion = table.Column<int>(type: "INTEGER", nullable: false),
                    EncryptionPublicKey = table.Column<string>(type: "TEXT", maxLength: 64, nullable: false),
                    SigningPublicKey = table.Column<string>(type: "TEXT", maxLength: 64, nullable: false),
                    EncryptedBackupJson = table.Column<string>(type: "TEXT", nullable: false),
                    CreatedAt = table.Column<DateTime>(type: "TEXT", nullable: false),
                    UpdatedAt = table.Column<DateTime>(type: "TEXT", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_UserCryptoProfiles", x => x.UserId);
                    table.ForeignKey(
                        name: "FK_UserCryptoProfiles_Users_UserId",
                        column: x => x.UserId,
                        principalTable: "Users",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Messages_ChatId_Seq",
                table: "Messages",
                columns: new[] { "ChatId", "Seq" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_MessageKeyEnvelopes_CreatedByUserId",
                table: "MessageKeyEnvelopes",
                column: "CreatedByUserId");

            migrationBuilder.CreateIndex(
                name: "IX_MessageKeyEnvelopes_RecipientUserId_MessageId_RecipientKeyVersion",
                table: "MessageKeyEnvelopes",
                columns: new[] { "RecipientUserId", "MessageId", "RecipientKeyVersion" });

            migrationBuilder.AddForeignKey(
                name: "FK_ChatUsers_Users_UserId",
                table: "ChatUsers",
                column: "UserId",
                principalTable: "Users",
                principalColumn: "Id",
                onDelete: ReferentialAction.Restrict);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "FK_ChatUsers_Users_UserId",
                table: "ChatUsers");

            migrationBuilder.DropTable(
                name: "MessageKeyEnvelopes");

            migrationBuilder.DropTable(
                name: "UserCryptoProfiles");

            migrationBuilder.DropIndex(
                name: "IX_Messages_ChatId_Seq",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "MembershipVersion",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "PayloadCiphertext",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "PayloadMac",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "PayloadNonce",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "ProtocolVersion",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "SenderKeyVersion",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "Signature",
                table: "Messages");

            migrationBuilder.DropColumn(
                name: "HistorySharedFromSeq",
                table: "ChatUsers");

            migrationBuilder.DropColumn(
                name: "JoinedAt",
                table: "ChatUsers");

            migrationBuilder.DropColumn(
                name: "JoinedAtSeq",
                table: "ChatUsers");

            migrationBuilder.DropColumn(
                name: "MembershipVersion",
                table: "Chats");

            migrationBuilder.AlterColumn<string>(
                name: "Content",
                table: "Messages",
                type: "TEXT",
                maxLength: 4000,
                nullable: false,
                defaultValue: "",
                oldClrType: typeof(string),
                oldType: "TEXT",
                oldNullable: true);

            migrationBuilder.CreateIndex(
                name: "IX_Messages_ChatId",
                table: "Messages",
                column: "ChatId");

            migrationBuilder.AddForeignKey(
                name: "FK_ChatUsers_Users_UserId",
                table: "ChatUsers",
                column: "UserId",
                principalTable: "Users",
                principalColumn: "Id",
                onDelete: ReferentialAction.Cascade);
        }
    }
}
