import 'package:flutter_test/flutter_test.dart';

import 'package:messenger/models/attachment_model.dart';
import 'package:messenger/models/chat_model.dart';
import 'package:messenger/services/chat_service.dart';
import 'package:messenger/services/history_share_range.dart';

void main() {
  // Issue 2 — adding a member with history returned HTTP 400 because the client
  // offered message seqs the server refuses to share.
  group('HistoryShareRange', () {
    test('excludes seq 0, which the server can never share', () {
      // A chat whose messages are 0,1,2. The server clamps its lower bound to
      // 1, so offering seq 0 gets the whole batch rejected with a 400.
      final range = HistoryShareRange.forMode('AllAvailable', [0, 1, 2]);

      expect(range, isNotNull);
      expect(range!.includes(0), isFalse,
          reason: 'seq 0 is outside the server-permitted range');
      expect(range.includes(1), isTrue);
      expect(range.includes(2), isTrue);
    });

    test('upper bound is exclusive and equals JoinedAtSeq', () {
      final range = HistoryShareRange.forMode('AllAvailable', [0, 1, 2]);

      // JoinedAtSeq == NextMessageSeq at add time == newest existing seq + 1.
      expect(range!.untilSeq, 3);
      expect(range.includes(3), isFalse,
          reason: 'messages sent after the member joined are not history');
    });

    test('Last50 shares only the newest 50 messages', () {
      final seqs = List<int>.generate(200, (i) => i); // 0..199
      final range = HistoryShareRange.forMode('Last50', seqs);

      expect(range!.fromSeq, 150); // 200 - 50
      expect(range.untilSeq, 200);
      expect(range.includes(149), isFalse);
      expect(range.includes(150), isTrue);
      expect(range.includes(199), isTrue);
      expect(seqs.where(range.includes).length, 50);
    });

    test('Last50 on a short chat still respects the seq-0 floor', () {
      // Fewer than 50 messages: the window would start below 0, but the server
      // clamps to 1, so the client must too.
      final range = HistoryShareRange.forMode('Last50', [0, 1, 2, 3]);

      expect(range!.fromSeq, HistoryShareRange.serverMinimumShareableSeq);
      expect(range.includes(0), isFalse);
      expect([0, 1, 2, 3].where(range.includes).toList(), [1, 2, 3]);
    });

    test('returns null for None and for an empty chat', () {
      expect(HistoryShareRange.forMode('None', [0, 1, 2]), isNull);
      expect(HistoryShareRange.forMode('AllAvailable', const []), isNull);
    });

    test('returns null when the only message is the unshareable seq 0', () {
      // Nothing to share, and importantly no batch is sent — which is what
      // used to produce the 400.
      expect(HistoryShareRange.forMode('AllAvailable', [0]), isNull);
    });
  });

  // Issues 3 & 7 — the deleted-message indicator.
  group('deleted message display', () {
    test('carries the restricted emoji and no trash emoji', () {
      expect(kDeletedMessagePreview, contains('🚫'));
      expect(kDeletedMessagePreview, isNot(contains('🗑')));
      expect(kDeletedMessageText, isNot(contains('🗑')));
      expect(kDeletedMessageText, 'This message was deleted');
    });

    test('preview is the plain text plus the emoji', () {
      expect(kDeletedMessagePreview, endsWith(kDeletedMessageText));
    });

    test('a user typing the deleted text is not treated as deleted', () {
      // Deletion is a flag, not a magic string, so no message body can
      // impersonate a deletion.
      final impostor = MessageModel(
        messageId: 'm2',
        chatId: 'c1',
        senderId: 'u1',
        seq: 5,
        content: kDeletedMessageText,
        createdAt: DateTime(2026, 7, 19),
      );
      expect(impostor.isDeleted, isFalse);
    });

    test('parses the server isDeleted flag', () {
      final parsed = MessageModel.fromJson({
        'messageId': 'm1',
        'chatId': 'c1',
        'senderId': 'u1',
        'seq': 3,
        'content': '',
        'createdAt': '2026-07-19T10:00:00Z',
        'isDeleted': true,
      });
      expect(parsed.isDeleted, isTrue);
    });

    test('asDeleted preserves identity and ordering', () {
      final original = MessageModel(
        messageId: 'm1',
        chatId: 'c1',
        senderId: 'u1',
        seq: 7,
        content: 'secret',
        createdAt: DateTime(2026, 7, 19),
      );
      final deleted = original.asDeleted();

      expect(deleted.isDeleted, isTrue);
      expect(deleted.messageId, original.messageId);
      expect(deleted.seq, original.seq);
      expect(deleted.createdAt, original.createdAt);
      // Plaintext must not linger on a deleted message.
      expect(deleted.content, isEmpty);
    });
  });

  // Issue 5 — failures used to be indistinguishable from one another.
  group('describeChatDeleteFailure', () {
    test('explains the attachment foreign-key failure on 500', () {
      final message = describeChatDeleteFailure(500);
      expect(message, contains('attachment'));
    });

    test('distinguishes no-response, missing chat, and other statuses', () {
      expect(describeChatDeleteFailure(0), contains('no response'));
      expect(describeChatDeleteFailure(404), contains('no longer exists'));
      expect(describeChatDeleteFailure(403), contains('403'));
    });
  });

  // Issue 1 — attachment metadata survives the encrypt/decrypt round trip.
  group('AttachmentInfo', () {
    const info = AttachmentInfo(
      id: 'abc-123',
      fileName: 'report.pdf',
      contentType: 'application/pdf',
      sizeBytes: 2048,
    );

    test('round-trips through the plaintext prefix', () {
      final text = '${info.toPlaintextPrefix()}here you go';
      final parsed = AttachmentInfo.fromPlaintext(text);

      expect(parsed, isNotNull);
      expect(parsed!.id, info.id);
      expect(parsed.fileName, info.fileName);
      expect(parsed.sizeBytes, info.sizeBytes);
      expect(AttachmentInfo.bodyFrom(text), 'here you go');
    });

    test('leaves ordinary messages alone', () {
      expect(AttachmentInfo.fromPlaintext('just a message'), isNull);
      expect(AttachmentInfo.bodyFrom('just a message'), 'just a message');
    });

    test('reports a usable size and category', () {
      expect(info.formattedSize, '2.0 KB');
      expect(info.mimeCategory, 'pdf');
    });
  });
}