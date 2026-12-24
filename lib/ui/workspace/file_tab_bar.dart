import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../state/workspace_controller.dart';

/// Tabs of the files of the "Archivos" folder that are open. Click shows
/// one; its cross or a middle click closes it. Closing the last one goes back
/// to what was showing before the files.
class FileTabBar extends StatelessWidget {
  const FileTabBar({super.key, required this.workspace});
  final WorkspaceController workspace;

  static List<String> _segments(String path) => path.split(RegExp(r'[\\/]'));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final files = workspace.openFiles;
    final names = [for (final f in files) _segments(f).last];
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, path) in files.indexed)
                    _FileTab(
                      key: ValueKey(path),
                      path: path,
                      name: names[i],
                      // Files with the same name are told apart by folder.
                      folder: names.where((n) => n == names[i]).length > 1 ? _segments(path).reversed.elementAt(1) : null,
                      selected: path == workspace.openedFile,
                      onTap: () => workspace.selectFile(path),
                      onClose: () => workspace.closeFile(path),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Cerrar todos los archivos',
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close),
            onPressed: workspace.closeAllFiles,
          ),
        ],
      ),
    );
  }
}

class _FileTab extends StatefulWidget {
  const _FileTab({
    super.key,
    required this.path,
    required this.name,
    required this.folder,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  final String path, name;
  final String? folder;
  final bool selected;
  final VoidCallback onTap, onClose;

  @override
  State<_FileTab> createState() => _FileTabState();
}

class _FileTabState extends State<_FileTab> {
  @override
  void initState() {
    super.initState();
    if (widget.selected) _scrollIntoView();
  }

  @override
  void didUpdateWidget(_FileTab old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _scrollIntoView();
  }

  void _scrollIntoView() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    // Each one only scrolls if that edge is out of view.
    for (final edge in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      Scrollable.ensureVisible(context, alignmentPolicy: edge);
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final selected = widget.selected;
    final fg = selected ? theme.colorScheme.onSurface : muted;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: widget.path,
        waitDuration: const Duration(milliseconds: 700),
        child: Listener(
          onPointerDown: (e) {
            if (e.buttons == kMiddleMouseButton) widget.onClose();
          },
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: widget.onTap,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 260),
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              decoration: BoxDecoration(
                color: selected ? theme.colorScheme.surfaceContainerHigh : null,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: selected ? theme.dividerColor : Colors.transparent),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.insert_drive_file_outlined, size: 15, color: fg),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      widget.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                  if (widget.folder != null) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.folder!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: muted),
                      ),
                    ),
                  ],
                  const SizedBox(width: 4),
                  Tooltip(
                    message: selected ? 'Cerrar (Esc)' : 'Cerrar',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: widget.onClose,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(Icons.close, size: 14, color: fg),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
