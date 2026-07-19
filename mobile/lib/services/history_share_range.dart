/// The window of message sequence numbers that may be shared with a member
/// who was just added to a chat.
///
/// This mirrors the server's rules exactly, because
/// `EncryptedMessagesController.GrantHistory` rejects an ENTIRE batch with
/// HTTP 400 ("One or more messages are outside the permitted history range")
/// if even one envelope falls outside the window. Getting this wrong is what
/// made every "share history" attempt fail.
///
/// Server-side reference (`backend/Chats/ChatsController.cs`, `AddUser`):
/// ```csharp
/// HistoryShareMode.None         => null,
/// HistoryShareMode.Last50       => Math.Max(1, chat.NextMessageSeq - 50),
/// HistoryShareMode.AllAvailable => 1,
/// ```
/// and the check in `GrantHistory`:
/// ```csharp
/// message.Seq >= recipientMembership.HistorySharedFromSeq.Value &&
/// message.Seq <  recipientMembership.JoinedAtSeq
/// ```
class HistoryShareRange {
  /// Inclusive lower bound (the server's `HistorySharedFromSeq`).
  final int fromSeq;

  /// Exclusive upper bound (the server's `JoinedAtSeq`).
  final int untilSeq;

  const HistoryShareRange({required this.fromSeq, required this.untilSeq});

  bool includes(int seq) => seq >= fromSeq && seq < untilSeq;

  bool get isEmpty => fromSeq >= untilSeq;

  /// The server clamps the lower bound to 1, but `Chat.NextMessageSeq` starts
  /// at 0 — so a chat's very first message (seq 0) can never be shared. This
  /// is a backend bug; until it's fixed the client must not offer seq 0 or the
  /// whole batch is rejected.
  static const int serverMinimumShareableSeq = 1;

  static const int _last50Window = 50;

  /// Builds the range for [mode] given the seqs of every message that exists
  /// in the chat. Returns null when nothing can be shared.
  ///
  /// [existingSeqs] must be the messages present at the moment the member was
  /// added; the newest of them + 1 is the member's `JoinedAtSeq`.
  static HistoryShareRange? forMode(String mode, Iterable<int> existingSeqs) {
    if (mode == 'None') return null;

    var maxSeq = -1;
    for (final seq in existingSeqs) {
      if (seq > maxSeq) maxSeq = seq;
    }
    if (maxSeq < 0) return null; // no messages at all

    final untilSeq = maxSeq + 1; // == NextMessageSeq when the member joined

    final fromSeq = switch (mode) {
      'Last50' => _atLeastMinimum(untilSeq - _last50Window),
      _ => serverMinimumShareableSeq, // 'AllAvailable'
    };

    final range = HistoryShareRange(fromSeq: fromSeq, untilSeq: untilSeq);
    return range.isEmpty ? null : range;
  }

  static int _atLeastMinimum(int seq) =>
      seq < serverMinimumShareableSeq ? serverMinimumShareableSeq : seq;

  @override
  String toString() => 'HistoryShareRange($fromSeq..<$untilSeq)';
}
