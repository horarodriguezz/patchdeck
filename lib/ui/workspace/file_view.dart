import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_scope.dart';
import '../../diff/diff_layout.dart';
import '../../state/diff_search.dart';
import '../../state/scroll_memory.dart';
import '../../state/viewed_file.dart';
import '../../state/workspace_controller.dart';
import '../../theme/app_themes.dart';
import '../../theme/diff_theme.dart';
import '../diff/code_text.dart' show maxRenderedChars;
import '../diff/diff_rows.dart' show CopyPathButton;
import '../diff/static_code_line.dart';

/// One file of the "Archivos" folder, alone, in place of the diff. Ctrl+F
/// searches it, Ctrl+P opens another file of the folder and Esc (or the
/// cross) goes back to what was showing before it.
///
/// Give it a new key for every opened file
/// ([WorkspaceController.openedFileVersion]): it starts where that file was
/// left and saves its scroll when it goes away (see [ScrollMemory]).
class FileView extends StatefulWidget {
  const FileView({super.key, required this.workspace, required this.search});

  final WorkspaceController workspace;
  final DiffSearchController search;

  @override
  State<FileView> createState() => _FileViewState();
}

class _FileViewState extends State<FileView> {
  late final ScrollController _v, _h;

  @override
  void initState() {
    super.initState();
    final ws = widget.workspace;
    final path = ws.openedFile ?? '';
    _v = RememberedScrollController(ws.scrollMemory, ScrollMemory.fileKey(path));
    _h = RememberedScrollController(ws.scrollMemory, ScrollMemory.fileColumnKey(path));
    widget.workspace.addListener(_onWorkspace);
    widget.search.addListener(_rebuild);
  }

  @override
  void dispose() {
    widget.workspace.removeListener(_onWorkspace);
    widget.search.removeListener(_rebuild);
    _v.dispose();
    _h.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _onWorkspace() {
    _rebuild();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeReveal());
  }

  /// Scrolls to the line the search asked for, only if it is off screen.
  void _consumeReveal() {
    if (!mounted || !_v.hasClients || widget.workspace.openedContent is! ViewedText) return;
    final target = widget.workspace.takeFileLine();
    if (target == null) return;
    final m = DiffMetrics(AppScope.of(context).settings.settings.codeFontSize);
    final (line, column) = target;
    final top = 4 + line * m.lineHeight;
    final pos = _v.position;
    if (top < pos.pixels || top + m.lineHeight > pos.pixels + pos.viewportDimension) {
      _v.jumpTo((top - pos.viewportDimension / 3).clamp(0, pos.maxScrollExtent));
    }
    if (_h.hasClients) {
      final hp = _h.position;
      final x = column * m.charWidth;
      final gutter = _gutterWidth(m, _lineCount);
      if (x < hp.pixels || gutter + x + 40 > hp.pixels + hp.viewportDimension) {
        _h.jumpTo((x - hp.viewportDimension / 3).clamp(0, hp.maxScrollExtent));
      }
    }
  }

  int get _lineCount => switch (widget.workspace.openedContent) {
    ViewedText(:final lines) => lines.length,
    _ => 0,
  };

  static double _numberWidth(DiffMetrics m, int lines) => m.charWidth * '$lines'.length.clamp(3, 7) + 12;
  static double _gutterWidth(DiffMetrics m, int lines) => _numberWidth(m, lines) + 14;

  String _relative(String path) {
    final root = widget.workspace.folder;
    var rel = path;
    if (root != null && rel.startsWith(root)) rel = rel.substring(root.length);
    rel = rel.replaceAll('\\', '/');
    while (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    return rel.isEmpty ? path : rel;
  }

  @override
  Widget build(BuildContext context) {
    final ws = widget.workspace;
    final path = ws.openedFile;
    if (path == null) return const SizedBox.shrink();
    final t = context.diffTheme;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final fontSize = AppScope.of(context).settings.settings.codeFontSize;
    final metrics = DiffMetrics(fontSize);
    final codeStyle = TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontSize: fontSize,
      height: 1.2,
    );
    final rel = _relative(path);
    final name = rel.split('/').last;
    final dir = rel.contains('/') ? rel.substring(0, rel.lastIndexOf('/')) : '';
    final content = ws.openedContent;

    Widget body;
    switch (content) {
      case null:
        body = const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
      case ViewedProblem(:final message):
        body = Center(
          child: Text(message, style: TextStyle(color: muted)),
        );
      case ViewedText(:final lines):
        final numberWidth = _numberWidth(metrics, lines.length);
        var longest = 0;
        for (final l in lines) {
          longest = math.max(longest, l.text.length);
        }
        final contentWidth =
            _gutterWidth(metrics, lines.length) + math.min(longest, maxRenderedChars) * metrics.charWidth + 32;
        final search = widget.search;
        body = LayoutBuilder(
          builder: (context, c) => Scrollbar(
            controller: _h,
            notificationPredicate: (n) => n.depth == 0 && n.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: math.max(c.maxWidth, contentWidth),
                height: c.maxHeight,
                child: Scrollbar(
                  controller: _v,
                  child: ListView.builder(
                    controller: _v,
                    padding: const EdgeInsets.only(top: 4, bottom: 48),
                    itemExtent: metrics.lineHeight,
                    itemCount: lines.length,
                    itemBuilder: (_, i) => StaticCodeLine(
                      line: lines[i],
                      style: codeStyle,
                      numberWidth: numberWidth,
                      height: metrics.lineHeight,
                      showSign: false,
                      marks: search.marksFor((WorkspaceController.fileSearchId, 0, 0, i)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    }

    return Material(
      color: t.codeBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(bottom: BorderSide(color: theme.dividerColor)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
            child: Row(
              children: [
                Icon(Icons.insert_drive_file_outlined, size: 16, color: muted),
                const SizedBox(width: 8),
                Flexible(
                  child: Tooltip(
                    message: path,
                    waitDuration: const Duration(milliseconds: 500),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (dir.isNotEmpty)
                            TextSpan(
                              text: '   $dir',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                CopyPathButton(path: rel),
                const Spacer(),
                IconButton(
                  tooltip: 'Cerrar (Esc)',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: ws.closeFile,
                ),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
