import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Persists downloaded attachments to the app's documents directory so they
/// survive app restarts.
///
/// Files live at `<appDocuments>/attachments/<attachmentId>/<fileName>`. The
/// per-id subdirectory means two attachments can share a file name without
/// colliding, and it makes "is this downloaded?" a plain existence check —
/// there is no separate index that can drift out of sync with the file system.
class AttachmentStore {
  static final instance = AttachmentStore._();
  AttachmentStore._();

  static const _folder = 'attachments';

  // Caches resolved on-disk paths so list rebuilds don't hit the file system.
  // Absent key = not looked up yet; null value = looked up, not present.
  final Map<String, String?> _pathCache = {};

  Directory? _root;

  Future<Directory> _rootDir() async {
    return _root ??= Directory(
      '${(await getApplicationDocumentsDirectory()).path}'
      '${Platform.pathSeparator}$_folder',
    );
  }

  Future<File> _fileFor(String attachmentId, String fileName) async {
    final root = await _rootDir();
    final sep = Platform.pathSeparator;
    return File('${root.path}$sep$attachmentId$sep${_sanitize(fileName)}');
  }

  /// Strips path separators and characters Windows rejects, so a hostile or
  /// merely awkward file name can't escape the attachment directory.
  static String _sanitize(String fileName) {
    final cleaned =
        fileName.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') return 'file';
    // Leave room for the directory prefix on filesystems with path limits.
    return cleaned.length > 120 ? cleaned.substring(0, 120) : cleaned;
  }

  /// Returns the local path if this attachment has already been downloaded,
  /// otherwise null. Cheap after the first call for a given id.
  Future<String?> localPath(String attachmentId, String fileName) async {
    if (_pathCache.containsKey(attachmentId)) return _pathCache[attachmentId];
    try {
      final file = await _fileFor(attachmentId, fileName);
      final exists = await file.exists();
      return _pathCache[attachmentId] = exists ? file.path : null;
    } catch (_) {
      return _pathCache[attachmentId] = null;
    }
  }

  /// Synchronous cache read for use inside `build` — only ever returns a path
  /// that a previous [localPath] or [save] call already resolved.
  String? cachedPath(String attachmentId) => _pathCache[attachmentId];

  /// Writes [bytes] to local storage and returns the saved file's path.
  Future<String> save(
      String attachmentId, String fileName, Uint8List bytes) async {
    final file = await _fileFor(attachmentId, fileName);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    _pathCache[attachmentId] = file.path;
    return file.path;
  }

  /// Resolves local paths for many attachments at once, used when a chat loads.
  Future<void> warmCache(
      Iterable<({String id, String fileName})> attachments) async {
    await Future.wait([
      for (final a in attachments)
        if (!_pathCache.containsKey(a.id)) localPath(a.id, a.fileName),
    ]);
  }

  /// Drops every locally stored attachment. Called on logout / account delete
  /// so one user's files aren't visible to the next account on the device.
  Future<void> clear() async {
    _pathCache.clear();
    try {
      final root = await _rootDir();
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {}
  }
}
