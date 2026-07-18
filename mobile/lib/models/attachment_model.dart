import 'dart:convert';

class AttachmentInfo {
  static const _prefix = '__ATT__:';

  final String id;
  final String fileName;
  final String contentType;
  final int sizeBytes;

  const AttachmentInfo({
    required this.id,
    required this.fileName,
    required this.contentType,
    required this.sizeBytes,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': fileName,
        'mime': contentType,
        'size': sizeBytes,
      };

  factory AttachmentInfo.fromJson(Map<String, dynamic> j) => AttachmentInfo(
        id: j['id'] as String,
        fileName: j['name'] as String,
        contentType: j['mime'] as String,
        sizeBytes: (j['size'] as num).toInt(),
      );

  // Encodes attachment metadata as a line-prefixed header embedded in plaintext.
  String toPlaintextPrefix() => '$_prefix${jsonEncode(toJson())}\n';

  // Parses attachment info from the start of a decrypted message plaintext.
  // Returns null if the text is not an attachment message.
  static AttachmentInfo? fromPlaintext(String text) {
    if (!text.startsWith(_prefix)) return null;
    try {
      final nlPos = text.indexOf('\n');
      final jsonStr =
          text.substring(_prefix.length, nlPos == -1 ? null : nlPos);
      return AttachmentInfo.fromJson(
          jsonDecode(jsonStr) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // Returns the text body after the attachment prefix line.
  static String bodyFrom(String text) {
    if (!text.startsWith(_prefix)) return text;
    final nlPos = text.indexOf('\n');
    return nlPos == -1 ? '' : text.substring(nlPos + 1);
  }

  String get mimeCategory {
    if (contentType.startsWith('image/')) return 'image';
    if (contentType.startsWith('video/')) return 'video';
    if (contentType.startsWith('audio/')) return 'audio';
    if (contentType == 'application/pdf') return 'pdf';
    return 'file';
  }

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}