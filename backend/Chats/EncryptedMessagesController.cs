using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Backend.Models;
using Backend.Data;
using Backend.Hubs;
using System.Data;
using Microsoft.AspNetCore.SignalR;

namespace Backend.Chats;

[ApiController]
[Route("api/chats/{chatId:guid}/messages")]
[Authorize]
public class EncryptedMessagesController : ControllerBase
{
    private const int MaximumPayloadBytes = 64 * 1024;
    private const int MaximumHistoryBatch = 100;

    private readonly AppDbContext _db;
    private readonly IHubContext<ChatHub> _hub;

    public EncryptedMessagesController(
        AppDbContext db,
        IHubContext<ChatHub> hub)
    {
        _db = db;
        _hub = hub;
    }

    [HttpPost("encrypted")]
    public async Task<ActionResult<EncryptedMessageDto>>
        SendEncrypted(
            Guid chatId,
            SendEncryptedMessageRequest request,
            CancellationToken cancellationToken)
    {
        Guid senderId = GetUserId();

        if (request.ProtocolVersion != 1)
        {
            return BadRequest(
                "Unsupported E2EE protocol version."
            );
        }

        if (request.MessageId == Guid.Empty)
        {
            return BadRequest("MessageId is required.");
        }

        if (!TryDecodeExact(
                request.PayloadNonce, 12, out _) ||
            !TryDecodeExact(
                request.PayloadMac, 16, out _) ||
            !TryDecodeExact(
                request.Signature, 64, out _))
        {
            return BadRequest(
                "Invalid payload nonce, MAC, or signature."
            );
        }

        if (!TryDecode(
                request.PayloadCiphertext,
                out byte[] payloadBytes) ||
            payloadBytes.Length is < 1
                or > MaximumPayloadBytes)
        {
            return BadRequest(
                "Invalid encrypted payload size."
            );
        }

        await using var transaction =
            await _db.Database.BeginTransactionAsync(
                IsolationLevel.Serializable,
                cancellationToken
            );

        var chat = await _db.Chats
            .Include(item => item.ChatUsers)
            .SingleOrDefaultAsync(
                item => item.Id == chatId,
                cancellationToken
            );

        if (chat is null)
        {
            return NotFound();
        }

        var memberIds = chat.ChatUsers
            .Select(item => item.UserId)
            .ToHashSet();

        if (!memberIds.Contains(senderId))
        {
            return Forbid();
        }

        if (request.MembershipVersion !=
            chat.MembershipVersion)
        {
            return Conflict(new
            {
                code = "MEMBERSHIP_CHANGED",
                currentMembershipVersion =
                    chat.MembershipVersion
            });
        }

        var profileDictionary =
            await _db.UserCryptoProfiles
                .Where(profile =>
                    memberIds.Contains(profile.UserId))
                .ToDictionaryAsync(
                    profile => profile.UserId,
                    cancellationToken
                );

        if (profileDictionary.Count != memberIds.Count)
        {
            return Conflict(
                "One or more members have no crypto profile."
            );
        }

        if (profileDictionary[senderId].KeyVersion !=
            request.SenderKeyVersion)
        {
            return Conflict(
                "The sender's crypto key version changed."
            );
        }

        if (request.Envelopes.Count != memberIds.Count)
        {
            return BadRequest(
                "Exactly one envelope is required per member."
            );
        }

        var recipientIds = request.Envelopes
            .Select(item => item.RecipientUserId)
            .ToList();

        if (recipientIds.Count !=
            recipientIds.Distinct().Count())
        {
            return BadRequest(
                "Duplicate recipient envelope."
            );
        }

        if (!recipientIds.ToHashSet()
                .SetEquals(memberIds))
        {
            return BadRequest(
                "Envelope recipients must exactly match " +
                "the current chat members."
            );
        }

        foreach (var envelope in request.Envelopes)
        {
            UserCryptoProfile recipientProfile =
                profileDictionary[
                    envelope.RecipientUserId
                ];

            if (recipientProfile.KeyVersion !=
                envelope.RecipientKeyVersion)
            {
                return Conflict(
                    "A recipient key changed. " +
                    "Refresh the crypto snapshot."
                );
            }

            if (!IsValidEnvelope(envelope))
            {
                return BadRequest(
                    "An encrypted envelope is invalid."
                );
            }
        }

        bool duplicate = await _db.Messages.AnyAsync(
            item => item.MessageId == request.MessageId,
            cancellationToken
        );

        if (duplicate)
        {
            return Conflict("MessageId already exists.");
        }

        long seq = chat.NextMessageSeq;
        chat.NextMessageSeq++;

        var message = new Message
        {
            MessageId = request.MessageId,
            ChatId = chatId,
            SenderId = senderId,
            SenderKeyVersion =
                request.SenderKeyVersion,
            Seq = seq,
            ProtocolVersion =
                request.ProtocolVersion,
            MembershipVersion =
                request.MembershipVersion,
            PayloadNonce = request.PayloadNonce,
            PayloadCiphertext =
                request.PayloadCiphertext,
            PayloadMac = request.PayloadMac,
            Signature = request.Signature,
            CreatedAt = DateTime.UtcNow
        };

        foreach (var requestEnvelope
                 in request.Envelopes)
        {
            message.Envelopes.Add(
                new MessageKeyEnvelope
                {
                    RecipientUserId =
                        requestEnvelope.RecipientUserId,

                    RecipientKeyVersion =
                        requestEnvelope
                            .RecipientKeyVersion,

                    CreatedByUserId = senderId,

                    CreatorKeyVersion =
                        request.SenderKeyVersion,

                    EnvelopeType =
                        MessageEnvelopeType
                            .OriginalDelivery,

                    WrappingEphemeralPublicKey =
                        requestEnvelope
                            .WrappingEphemeralPublicKey,

                    WrappedKeyNonce =
                        requestEnvelope.WrappedKeyNonce,

                    WrappedKeyCiphertext =
                        requestEnvelope
                            .WrappedKeyCiphertext,

                    WrappedKeyMac =
                        requestEnvelope.WrappedKeyMac,

                    EnvelopeSignature =
                        requestEnvelope
                            .EnvelopeSignature
                }
            );
        }

        _db.Messages.Add(message);

        await _db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);

        EncryptedMessageDto? senderResult = null;

        foreach (MessageKeyEnvelope envelope
                 in message.Envelopes)
        {
            EncryptedMessageDto dto =
                MapMessage(message, envelope);

            await _hub.Clients
                .User(
                    envelope.RecipientUserId
                        .ToString("D")
                )
                .SendAsync(
                    "EncryptedMessageCreated",
                    dto,
                    cancellationToken
                );

            if (envelope.RecipientUserId == senderId)
            {
                senderResult = dto;
            }
        }

        return Ok(senderResult);
    }

    [HttpGet("encrypted")]
    public async Task<
        ActionResult<List<EncryptedMessageDto>>
    > GetEncryptedHistory(
        Guid chatId,
        [FromQuery] long after = 0,
        [FromQuery] long? before = null,
        [FromQuery] int limit = 100,
        CancellationToken cancellationToken = default)
    {
        Guid userId = GetUserId();

        bool isMember = await _db.ChatUsers.AnyAsync(
            item =>
                item.ChatId == chatId &&
                item.UserId == userId,
            cancellationToken
        );

        if (!isMember)
        {
            return Forbid();
        }

        var profile = await _db.UserCryptoProfiles
            .AsNoTracking()
            .SingleOrDefaultAsync(
                item => item.UserId == userId,
                cancellationToken
            );

        if (profile is null)
        {
            return Conflict(
                "Current user has no crypto profile."
            );
        }

        limit = Math.Clamp(limit, 1, 200);

        var rows = await (
            from message in _db.Messages.AsNoTracking()
            join envelope in
                _db.MessageKeyEnvelopes.AsNoTracking()
                on message.MessageId
                equals envelope.MessageId
            where
                message.ChatId == chatId &&
                message.Seq > after &&
                (!before.HasValue ||
                    message.Seq < before.Value) &&
                envelope.RecipientUserId == userId &&
                envelope.RecipientKeyVersion ==
                    profile.KeyVersion
            orderby message.Seq
            select new
            {
                Message = message,
                Envelope = envelope
            }
        )
        .Take(limit)
        .ToListAsync(cancellationToken);

        return Ok(rows
            .Select(row => MapMessage(
                row.Message,
                row.Envelope
            ))
            .ToList());
    }

    [HttpPost("history-envelopes")]
    public async Task<IActionResult> GrantHistory(
        Guid chatId,
        GrantHistoryRequest request,
        CancellationToken cancellationToken)
    {
        Guid grantorId = GetUserId();

        if (request.Envelopes.Count is < 1
            or > MaximumHistoryBatch)
        {
            return BadRequest(
                $"Use batches of 1–{MaximumHistoryBatch}."
            );
        }

        if (request.Envelopes
                .Select(item => item.MessageId)
                .Distinct()
                .Count() != request.Envelopes.Count)
        {
            return BadRequest(
                "Duplicate message IDs in batch."
            );
        }

        bool grantorIsMember =
            await _db.ChatUsers.AnyAsync(
                item =>
                    item.ChatId == chatId &&
                    item.UserId == grantorId,
                cancellationToken
            );

        if (!grantorIsMember)
        {
            return Forbid();
        }

        var recipientMembership =
            await _db.ChatUsers.SingleOrDefaultAsync(
                item =>
                    item.ChatId == chatId &&
                    item.UserId ==
                        request.RecipientUserId,
                cancellationToken
            );

        if (recipientMembership is null)
        {
            return BadRequest(
                "Recipient is not a chat member."
            );
        }

        if (recipientMembership
                .HistorySharedFromSeq is null)
        {
            return BadRequest(
                "Old history was not approved."
            );
        }

        var recipientProfile =
            await _db.UserCryptoProfiles
                .AsNoTracking()
                .SingleOrDefaultAsync(
                    item =>
                        item.UserId ==
                            request.RecipientUserId,
                    cancellationToken
                );

        var grantorProfile =
            await _db.UserCryptoProfiles
                .AsNoTracking()
                .SingleOrDefaultAsync(
                    item => item.UserId == grantorId,
                    cancellationToken
                );

        if (recipientProfile is null ||
            grantorProfile is null)
        {
            return Conflict(
                "Missing cryptographic profile."
            );
        }

        foreach (var envelope in request.Envelopes)
        {
            if (envelope.RecipientKeyVersion !=
                    recipientProfile.KeyVersion ||
                envelope.CreatorKeyVersion !=
                    grantorProfile.KeyVersion ||
                !IsValidHistoryEnvelope(envelope))
            {
                return BadRequest(
                    "Invalid history envelope."
                );
            }
        }

        List<Guid> messageIds = request.Envelopes
            .Select(item => item.MessageId)
            .ToList();

        HashSet<Guid> permittedMessageIds =
            await _db.Messages
                .Where(message =>
                    message.ChatId == chatId &&
                    messageIds.Contains(
                        message.MessageId
                    ) &&
                    message.Seq >=
                        recipientMembership
                            .HistorySharedFromSeq.Value &&
                    message.Seq <
                        recipientMembership.JoinedAtSeq)
                .Select(message => message.MessageId)
                .ToHashSetAsync(cancellationToken);

        if (permittedMessageIds.Count !=
            messageIds.Count)
        {
            return BadRequest(
                "One or more messages are outside " +
                "the permitted history range."
            );
        }

        HashSet<Guid> grantorEnvelopeIds =
            await _db.MessageKeyEnvelopes
                .Where(envelope =>
                    envelope.RecipientUserId ==
                        grantorId &&
                    messageIds.Contains(
                        envelope.MessageId
                    ))
                .Select(envelope =>
                    envelope.MessageId)
                .ToHashSetAsync(cancellationToken);

        if (grantorEnvelopeIds.Count !=
            messageIds.Count)
        {
            return BadRequest(
                "The grantor cannot access one or " +
                "more requested messages."
            );
        }

        HashSet<Guid> existingRecipientEnvelopeIds =
            await _db.MessageKeyEnvelopes
                .Where(envelope =>
                    envelope.RecipientUserId ==
                        request.RecipientUserId &&
                    envelope.RecipientKeyVersion ==
                        recipientProfile.KeyVersion &&
                    messageIds.Contains(
                        envelope.MessageId
                    ))
                .Select(envelope =>
                    envelope.MessageId)
                .ToHashSetAsync(cancellationToken);

        foreach (HistoryEnvelopeRequest envelope
                 in request.Envelopes)
        {
            if (existingRecipientEnvelopeIds.Contains(
                    envelope.MessageId))
            {
                continue;
            }

            _db.MessageKeyEnvelopes.Add(
                new MessageKeyEnvelope
                {
                    MessageId = envelope.MessageId,
                    RecipientUserId =
                        request.RecipientUserId,
                    RecipientKeyVersion =
                        envelope.RecipientKeyVersion,
                    CreatedByUserId = grantorId,
                    CreatorKeyVersion =
                        envelope.CreatorKeyVersion,
                    EnvelopeType =
                        MessageEnvelopeType.HistoryShare,
                    WrappingEphemeralPublicKey =
                        envelope
                            .WrappingEphemeralPublicKey,
                    WrappedKeyNonce =
                        envelope.WrappedKeyNonce,
                    WrappedKeyCiphertext =
                        envelope
                            .WrappedKeyCiphertext,
                    WrappedKeyMac =
                        envelope.WrappedKeyMac,
                    EnvelopeSignature =
                        envelope.EnvelopeSignature
                }
            );
        }

        await _db.SaveChangesAsync(cancellationToken);

        await _hub.Clients
            .User(request.RecipientUserId.ToString("D"))
            .SendAsync(
                "EncryptedHistoryAvailable",
                new
                {
                    chatId,
                    count = request.Envelopes.Count
                },
                cancellationToken
            );

        return NoContent();
    }

    private static bool IsValidEnvelope(
        EncryptedEnvelopeRequest envelope)
    {
        return
            TryDecodeExact(
                envelope.WrappingEphemeralPublicKey,
                32,
                out _) &&
            TryDecodeExact(
                envelope.WrappedKeyNonce,
                12,
                out _) &&
            TryDecodeExact(
                envelope.WrappedKeyCiphertext,
                32,
                out _) &&
            TryDecodeExact(
                envelope.WrappedKeyMac,
                16,
                out _) &&
            TryDecodeExact(
                envelope.EnvelopeSignature,
                64,
                out _);
    }

    private static bool IsValidHistoryEnvelope(
        HistoryEnvelopeRequest envelope)
    {
        return
            TryDecodeExact(
                envelope.WrappingEphemeralPublicKey,
                32,
                out _) &&
            TryDecodeExact(
                envelope.WrappedKeyNonce,
                12,
                out _) &&
            TryDecodeExact(
                envelope.WrappedKeyCiphertext,
                32,
                out _) &&
            TryDecodeExact(
                envelope.WrappedKeyMac,
                16,
                out _) &&
            TryDecodeExact(
                envelope.EnvelopeSignature,
                64,
                out _);
    }

    private static bool TryDecodeExact(
        string value,
        int expectedLength,
        out byte[] bytes)
    {
        if (!TryDecode(value, out bytes))
        {
            return false;
        }

        return bytes.Length == expectedLength;
    }

    private static bool TryDecode(
        string value,
        out byte[] bytes)
    {
        try
        {
            bytes = Convert.FromBase64String(value);
            return true;
        }
        catch (FormatException)
        {
            bytes = [];
            return false;
        }
    }

    [HttpPut("{messageId:guid}/encrypted/edit")]
    public async Task<ActionResult<EncryptedMessageDto>> EditEncrypted(
        Guid chatId,
        Guid messageId,
        EditEncryptedMessageRequest request,
        CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        if (!TryDecodeExact(request.PayloadNonce, 12, out _) ||
            !TryDecodeExact(request.PayloadMac, 16, out _) ||
            !TryDecodeExact(request.Signature, 64, out _))
        {
            return BadRequest("Invalid payload nonce, MAC, or signature.");
        }

        if (!TryDecode(request.PayloadCiphertext, out byte[] payloadBytes) ||
            payloadBytes.Length is < 1 or > MaximumPayloadBytes)
        {
            return BadRequest("Invalid encrypted payload size.");
        }

        var message = await _db.Messages
            .Include(m => m.Envelopes)
            .SingleOrDefaultAsync(
                m => m.MessageId == messageId && m.ChatId == chatId,
                cancellationToken);

        if (message is null)
            return NotFound();

        // Only the original sender can edit — this is the important auth check
        if (message.SenderId != userId)
            return Forbid();

        message.PayloadNonce = request.PayloadNonce;
        message.PayloadCiphertext = request.PayloadCiphertext;
        message.PayloadMac = request.PayloadMac;
        message.Signature = request.Signature;
        message.IsEdited = true;
        message.EditedAt = DateTime.UtcNow;

        await _db.SaveChangesAsync(cancellationToken);

        EncryptedMessageDto? senderResult = null;

        foreach (var envelope in message.Envelopes)
        {
            var dto = MapMessage(message, envelope);

            await _hub.Clients
                .User(envelope.RecipientUserId.ToString("D"))
                .SendAsync("EncryptedMessageEdited", dto, cancellationToken);

            if (envelope.RecipientUserId == userId)
                senderResult = dto;
        }

        return Ok(senderResult);
    }

    [HttpDelete("{messageId:guid}/encrypted")]
    public async Task<ActionResult> DeleteEncrypted(
        Guid chatId,
        Guid messageId,
        CancellationToken cancellationToken)
    {
        Guid userId = GetUserId();

        var message = await _db.Messages
            .Include(m => m.Envelopes)
            .SingleOrDefaultAsync(
                m => m.MessageId == messageId && m.ChatId == chatId,
                cancellationToken);

        if (message is null)
            return NotFound();

        if (message.SenderId != userId)
            return Forbid();

        message.IsDeleted = true;
        message.DeletedAt = DateTime.UtcNow;

        // Wipe the actual ciphertext — no reason to keep it around once deleted,
        // and it means there's nothing left to (attempt to) decrypt.
        message.PayloadNonce = string.Empty;
        message.PayloadCiphertext = string.Empty;
        message.PayloadMac = string.Empty;
        message.Signature = string.Empty;

        var recipientIds = message.Envelopes.Select(m => m.RecipientUserId.ToString("D"));

        // The envelopes (wrapped keys) are also no longer needed — delete them
        // too, so nobody's key material for this message lingers in the DB.
        _db.MessageKeyEnvelopes.RemoveRange(message.Envelopes);

        await _db.SaveChangesAsync(cancellationToken);

        await _hub.Clients
            .Users(recipientIds)
            .SendAsync("MessageDeleted", new { chatId, messageId }, cancellationToken);

        return NoContent();
    }

    [HttpPut("{messageId:guid}/encrypted/reply")]
    public async Task<ActionResult> ReplyToMessage(ReplyEncryptedMessageRequest request)
    {
        Guid userId = GetUserId();

        // var isUserInChat = _db.ChatUsers
        //     .Where(c => c.ChatId == request.chatId)
        //     .AnyAsync(c => c.UserId == userId);

        // if (!(bool)isUserInChat)
        // {
            
        // }

        var message = await _db.Messages
            .Include(m => m.Envelopes)
            .SingleOrDefaultAsync(
                m => m.MessageId == request.messageId && m.ChatId == request.chatId,
                request.token);
        
        if (message is null)
        {
            return NotFound("Message not found");
        }

        var replyMessage = await _db.Messages
            .Include(m => m.Envelopes)
            .SingleOrDefaultAsync(
                m => m.MessageId == request.messageId && m.ChatId == request.chatId,
                request.token);

        if (replyMessage is null)
        {
            return NotFound("Reply message not found");
        }

        message.ReplyingTo = replyMessage.MessageId;

        await _db.SaveChangesAsync(request.token);

        await _hub.Clients
            .Group(request.chatId.ToString()) // or however you're grouping chat members
            .SendAsync("MessageEdited", new { request.chatId, request.messageId }, request.token);

        return Ok("Message Edited");
    }

    private static EncryptedMessageDto MapMessage(
        Message message,
        MessageKeyEnvelope envelope)
    {
        return new EncryptedMessageDto(
            message.MessageId,
            message.ChatId,
            message.SenderId,
            message.SenderKeyVersion,
            message.Seq,
            message.ProtocolVersion,
            message.MembershipVersion,
            message.PayloadNonce,
            message.PayloadCiphertext,
            message.PayloadMac, 
            message.Signature,
            new EncryptedEnvelopeDto(
                envelope.RecipientUserId,
                envelope.RecipientKeyVersion,
                envelope.CreatedByUserId,
                envelope.CreatorKeyVersion,
                (int)envelope.EnvelopeType,
                envelope.WrappingEphemeralPublicKey,
                envelope.WrappedKeyNonce,
                envelope.WrappedKeyCiphertext,
                envelope.WrappedKeyMac,
                envelope.EnvelopeSignature
            ),
            message.CreatedAt,
            message.IsEdited,
            message.EditedAt,
            message.IsDeleted,
            message.DeletedAt,
            message.ReplyingTo
        );
    }

    private Guid GetUserId()
    {
        string? raw = User.FindFirstValue(
            ClaimTypes.NameIdentifier
        );

        return Guid.TryParse(raw, out Guid userId)
            ? userId
            : throw new InvalidOperationException(
                "Invalid authenticated user ID."
            );
    }
}