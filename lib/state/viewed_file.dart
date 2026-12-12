import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../diff/diff_models.dart';
import '../diff/syntax.dart';

/// A file of the "Archivos" folder opened in the workspace: read off the UI
/// thread, numbered and (optionally) syntax-coloured.

/// Larger files are not shown (they would only freeze the view).
const int maxViewedFileBytes = 8 * 1024 * 1024;

/// What [readViewedFile] found.
sealed class ViewedFile {
  const ViewedFile();
}

class ViewedText extends ViewedFile {
  const ViewedText(this.lines);
  final List<DiffLine> lines;
}

class ViewedProblem extends ViewedFile {
  const ViewedProblem(this.message);
  final String message;
}

/// Reads [path] off the UI thread: its lines, numbered and (with
/// [highlight]) syntax-coloured, or why it can't be shown.
Future<ViewedFile> readViewedFile(String path, {required bool highlight}) => Isolate.run(() {
  final f = File(path);
  try {
    final size = f.lengthSync();
    if (size > maxViewedFileBytes) {
      return ViewedProblem('Archivo demasiado grande (${(size / (1024 * 1024)).toStringAsFixed(1)} MB)');
    }
    final bytes = f.readAsBytesSync();
    final head = bytes.length < 8000 ? bytes : bytes.sublist(0, 8000);
    if (head.contains(0)) return const ViewedProblem('Archivo binario');
    var text = utf8.decode(bytes, allowMalformed: true);
    if (text.startsWith('﻿')) text = text.substring(1);
    final raw = text.split(RegExp(r'\r?\n'));
    // A final newline doesn't start another line.
    if (raw.length > 1 && raw.last.isEmpty) raw.removeLast();
    final lang = highlight ? languageForPath(path) : null;
    var state = 0;
    final lines = <DiffLine>[];
    for (var i = 0; i < raw.length; i++) {
      final t = raw[i];
      if (lang == null) {
        lines.add(DiffLine(LineKind.context, i + 1, i + 1, t));
      } else {
        final res = tokenizeLine(t, lang, state);
        state = res.state;
        lines.add(DiffLine(LineKind.context, i + 1, i + 1, t, res.spans));
      }
    }
    return ViewedText(lines);
  } on FileSystemException catch (e) {
    return ViewedProblem('No se pudo leer: ${e.osError?.message ?? e.message}');
  }
});

/// Folders skipped by [listFolderFiles] (huge and never what you look for).
const Set<String> skippedFolders = {'.git', 'node_modules', '.dart_tool', '__pycache__', '.venv'};

/// Past this many files [listFolderFiles] stops.
const int maxListedFiles = 50000;

/// Every file under [root] (relative paths with '/'), off the UI thread, for
/// the Ctrl+P menu. Skips [skippedFolders] and doesn't follow links.
Future<List<String>> listFolderFiles(String root) => Isolate.run(() {
  final out = <String>[];
  final pending = [Directory(root)];
  final sep = RegExp(r'[\\/]');
  while (pending.isNotEmpty && out.length < maxListedFiles) {
    final dir = pending.removeLast();
    List<FileSystemEntity> kids;
    try {
      kids = dir.listSync(followLinks: false);
    } on FileSystemException {
      continue;
    }
    for (final e in kids) {
      final name = e.path.split(sep).last;
      if (e is Directory) {
        if (!skippedFolders.contains(name)) pending.add(e);
      } else if (e is File) {
        var rel = e.path.substring(root.length).replaceAll('\\', '/');
        while (rel.startsWith('/')) {
          rel = rel.substring(1);
        }
        out.add(rel);
        if (out.length >= maxListedFiles) break;
      }
    }
  }
  out.sort();
  return out;
});
