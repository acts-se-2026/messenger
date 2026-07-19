import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config.dart';

class AttachmentService {
  static final instance = AttachmentService._();
  AttachmentService._();

  Future<String> _token() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('token') ?? '';
  }

  Map<String, String> _auth(String token) =>
      {'Authorization': 'Bearer $token'};

  // Step 1: Ask the server for a presigned S3 upload URL.
  // Returns (id, uploadUrl).
  Future<({String id, String uploadUrl})> initiateUpload(
      String fileName, String contentType, int sizeBytes) async {
    final token = await _token();
    final response = await http
        .post(
          Uri.parse('${Config.apiBaseUrl}/api/attachments/upload-url'),
          headers: {
            'Content-Type': 'application/json',
            ..._auth(token),
          },
          body: jsonEncode({
            'fileName': fileName,
            'contentType': contentType,
            'sizeBytes': sizeBytes,
          }),
        )
        .timeout(const Duration(seconds: 30));

    if (response.statusCode != 200) {
      throw Exception(
          'Upload initiation failed (${response.statusCode}): ${response.body}');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return (
      id: data['attachmentId'] as String,
      uploadUrl: data['uploadUrl'] as String,
    );
  }

  // Step 2: PUT raw bytes directly to the presigned S3 URL (no auth header).
  Future<void> uploadToS3(
      String uploadUrl, Uint8List bytes, String contentType) async {
    final response = await http
        .put(
          Uri.parse(uploadUrl),
          headers: {'Content-Type': contentType},
          body: bytes,
        )
        .timeout(const Duration(minutes: 5));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('S3 upload failed (${response.statusCode})');
    }
  }

  // Step 3: Tell the server the upload succeeded.
  Future<void> confirmUpload(String id) async {
    final token = await _token();
    final response = await http
        .post(
          Uri.parse('${Config.apiBaseUrl}/api/attachments/$id/confirm'),
          headers: _auth(token),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode != 204) {
      throw Exception('Confirm failed (${response.statusCode})');
    }
  }

  // Links the attachment to a message in the server's DB.
  // Non-critical: attachment download works via the ID embedded in the message
  // plaintext regardless of whether this call succeeds.
  Future<void> linkToMessage(String attachmentId, String messageId) async {
    try {
      final token = await _token();
      await http
          .post(
            Uri.parse(
                '${Config.apiBaseUrl}/api/attachments/$attachmentId/link/$messageId'),
            headers: _auth(token),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  // Returns a fresh presigned download URL for the attachment, or null on error.
  Future<String?> getDownloadUrl(String id) async {
    try {
      final token = await _token();
      final response = await http
          .get(
            Uri.parse('${Config.apiBaseUrl}/api/attachments/$id'),
            headers: _auth(token),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return data['downloadUrl'] as String?;
    } catch (_) {
      return null;
    }
  }

  // Fetches the attachment's raw bytes via a fresh presigned URL, so the file
  // can be written to local storage instead of handed off to a browser.
  // Throws on failure so the caller can surface a real reason.
  Future<Uint8List> downloadBytes(String id) async {
    final url = await getDownloadUrl(id);
    if (url == null) {
      throw Exception('Could not get a download link for this attachment.');
    }
    final response =
        await http.get(Uri.parse(url)).timeout(const Duration(minutes: 5));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Download failed (${response.statusCode})');
    }
    return response.bodyBytes;
  }
}