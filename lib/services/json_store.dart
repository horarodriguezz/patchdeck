import 'dart:convert';
import 'dart:io';

/// Atomic JSON persistence: write to a temp file, then rename over the
/// target, so a crash never leaves a truncated document behind.
abstract final class JsonStore {
  static const _encoder = JsonEncoder.withIndent('  ');

  static Future<Object?> read(File file) async {
    try {
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString());
    } on FormatException {
      // Keep the broken file around for manual recovery.
      await file.rename('${file.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}');
      return null;
    }
  }

  /// Pending write per target path, so writes to the same file from this
  /// process run one after another and the last call wins.
  static final _tails = <String, Future<void>>{};
  static int _seq = 0;

  /// Delays between `rename` attempts. On Windows the rename fails while any
  /// other handle (a reader, the MCP server, an antivirus) has the target open.
  static const _renameBackoff = [10, 25, 50, 100, 200, 400];

  static Future<void> write(File file, Object json, {bool pretty = true}) {
    final key = file.absolute.path;
    final prev = _tails[key] ?? Future<void>.value();
    final next = prev.catchError((Object _) {}).then((_) => _write(file, json, pretty));
    final tail = next.catchError((Object _) {});
    _tails[key] = tail;
    tail.whenComplete(() {
      if (identical(_tails[key], tail)) _tails.remove(key);
    });
    return next;
  }

  static Future<void> _write(File file, Object json, bool pretty) async {
    await file.parent.create(recursive: true);
    // Unique per write: concurrent writers (other isolates, other processes)
    // never share, overwrite or steal each other's temp file.
    final tmp = File('${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.${_seq++}.tmp');
    try {
      await tmp.writeAsString(pretty ? _encoder.convert(json) : jsonEncode(json), flush: true);
      await _renameWithRetry(tmp, file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } on FileSystemException {
        // Best effort; a leftover temp file is harmless.
      }
      rethrow;
    }
  }

  static Future<void> _renameWithRetry(File tmp, String target) async {
    for (var attempt = 0; ; attempt++) {
      try {
        await tmp.rename(target);
        return;
      } on PathNotFoundException {
        rethrow; // our own temp file is gone: retrying can't help
      } on FileSystemException {
        if (attempt >= _renameBackoff.length) rethrow;
        await Future<void>.delayed(Duration(milliseconds: _renameBackoff[attempt]));
      }
    }
  }

  /// Modification time and size of [file], or null if it doesn't exist.
  /// Used to tell our own writes apart from other processes' (e.g. the MCP
  /// server) without reading the whole file.
  static Future<FileStamp?> stamp(File file) async {
    final s = await file.stat();
    if (s.type == FileSystemEntityType.notFound) return null;
    return (modified: s.modified, size: s.size);
  }
}

typedef FileStamp = ({DateTime modified, int size});
