using Backend.Models;
using Microsoft.EntityFrameworkCore;

namespace Backend.Data;

public class AppDbContext : DbContext
{
    public AppDbContext(DbContextOptions<AppDbContext> options) : base(options) { }

    public DbSet<User> Users => Set<User>();
    public DbSet<ChatUser> ChatUsers => Set<ChatUser>();
    public DbSet<Chat> Chats => Set<Chat>();
    public DbSet<Message> Messages => Set<Message>();

    public DbSet<UserCryptoProfile> UserCryptoProfiles => Set<UserCryptoProfile>();

    public DbSet<MessageKeyEnvelope> MessageKeyEnvelopes => Set<MessageKeyEnvelope>();

    public DbSet<Attachment> Attachments => Set<Attachment>();
    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        base.OnModelCreating(modelBuilder);

        modelBuilder.Entity<User>(entity =>
        {
            entity.HasIndex(user => user.Username)
                .IsUnique();

            entity.HasIndex(user => user.Email)
                .IsUnique();
        });

        modelBuilder.Entity<ChatUser>(entity =>
        {
            entity.HasKey(chatUser => new
            {
                chatUser.ChatId,
                chatUser.UserId
            });

            entity.HasOne(chatUser => chatUser.Chat)
                .WithMany(chat => chat.ChatUsers)
                .HasForeignKey(chatUser => chatUser.ChatId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(chatUser => chatUser.User)
                .WithMany()
                .HasForeignKey(chatUser => chatUser.UserId)
                .OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<UserCryptoProfile>(entity =>
        {
            entity.HasKey(profile => profile.UserId);

            entity.HasOne(profile => profile.User)
                .WithOne()
                .HasForeignKey<UserCryptoProfile>(
                    profile => profile.UserId
                )
                .OnDelete(DeleteBehavior.Cascade);
        });

        modelBuilder.Entity<Message>(entity =>
        {
            entity.HasKey(message => message.MessageId);

            entity.HasIndex(message => new
            {
                message.ChatId,
                message.Seq
            })
            .IsUnique();

            entity.HasOne(message => message.Chat)
                .WithMany(chat => chat.Messages)
                .HasForeignKey(message => message.ChatId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(message => message.Sender)
                .WithMany()
                .HasForeignKey(message => message.SenderId)
                .OnDelete(DeleteBehavior.Restrict);
        });

        modelBuilder.Entity<MessageKeyEnvelope>(entity =>
        {
            entity.HasKey(envelope => new
            {
                envelope.MessageId,
                envelope.RecipientUserId,
                envelope.RecipientKeyVersion
            });

            /*
            * Optional, but useful for fetching all messages
            * belonging to a particular recipient.
            */
            entity.HasIndex(envelope => new
            {
                envelope.RecipientUserId,
                envelope.MessageId,
                envelope.RecipientKeyVersion
            });

            entity.HasOne(envelope => envelope.Message)
                .WithMany(message => message.Envelopes)
                .HasForeignKey(envelope => envelope.MessageId)
                .OnDelete(DeleteBehavior.Cascade);

            entity.HasOne(envelope => envelope.RecipientUser)
                .WithMany()
                .HasForeignKey(envelope =>
                    envelope.RecipientUserId)
                .OnDelete(DeleteBehavior.Restrict);

            entity.HasOne<User>()
                .WithMany()
                .HasForeignKey(envelope =>
                    envelope.CreatedByUserId)
                .OnDelete(DeleteBehavior.Restrict);
        });
    }
}