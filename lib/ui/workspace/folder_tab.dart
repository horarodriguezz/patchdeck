import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../state/workspace_controller.dart';
import '../diff/diff_rows.dart' show CopyPathButton;

/// An entry of a listed directory.
class FolderEntry {
  const FolderEntry(this.name, this.path, {required this.isDir});
  final String name;

  /// Absolute path.
  final String path;
  final bool isDir;
}

/// Lists [dir]: folders first, then files, by name (case-insensitive).
Future<List<FolderEntry>> listFolder(String dir) async {
  final out = <FolderEntry>[];
  await for (final e in Directory(dir).list(followLinks: false)) {
    final name = e.path.split(RegExp(r'[\\/]')).last;
    var isDir = e is Directory;
    // A link to a folder is shown (and opened) as a folder.
    if (e is Link) isDir = await FileSystemEntity.isDirectory(e.path);
    out.add(FolderEntry(name, e.path, isDir: isDir));
  }
  out.sort((a, b) {
    if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return out;
}

/// "Archivos": a folder of the file system as a tree. Empty until the user
/// picks a folder (or an agent sets one through the MCP server). Clicking a
/// file opens it in a tab over the diff area.
class FolderTab extends StatefulWidget {
  const FolderTab({super.key, required this.workspace, this.pickFolder});
  final WorkspaceController workspace;

  /// Asks the user for a folder (tests override it).
  final Future<String?> Function(String? initial)? pickFolder;

  @override
  State<FolderTab> createState() => _FolderTabState();
}

class _FolderTabState extends State<FolderTab> {
  /// The folder the caches below belong to.
  String? _root;

  /// Listed directories by absolute path (absent = not listed yet).
  final Map<String, List<FolderEntry>> _children = {};
  final Map<String, String> _errors = {};
  final Set<String> _loading = {};

  /// Expanded folders, by absolute path.
  final Set<String> _open = {};

  void _syncRoot() {
    final root = widget.workspace.folder;
    if (root == _root) return;
    _root = root;
    _children.clear();
    _errors.clear();
    _loading.clear();
    _open.clear();
    if (root != null) _load(root);
  }

  Future<void> _load(String dir) async {
    if (!_loading.add(dir)) return;
    final root = _root;
    try {
      final list = await listFolder(dir);
      if (!mounted || root != _root) return;
      setState(() {
        _children[dir] = list;
        _errors.remove(dir);
      });
    } on FileSystemException catch (e) {
      if (!mounted || root != _root) return;
      setState(() {
        _children.remove(dir);
        _errors[dir] = e.osError?.message ?? e.message;
      });
    } finally {
      _loading.remove(dir);
    }
  }

  void _refresh() {
    final root = _root;
    if (root == null) return;
    _load(root);
    for (final d in _open) {
      _load(d);
    }
  }

  void _toggle(String dir) {
    setState(() {
      if (!_open.remove(dir)) {
        _open.add(dir);
        // Listed again on every expand so it isn't stale.
        _load(dir);
      }
    });
  }

  Future<void> _choose() async {
    final pick =
        widget.pickFolder ?? (initial) => getDirectoryPath(initialDirectory: initial, confirmButtonText: 'Abrir');
    final path = await pick(_root);
    if (path != null && mounted) widget.workspace.setFolder(path);
  }

  String _relative(String path) {
    final root = _root!;
    var rel = path.startsWith(root) ? path.substring(root.length) : path;
    rel = rel.replaceAll('\\', '/');
    while (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    return rel;
  }

  @override
  Widget build(BuildContext context) {
    _syncRoot();
    final root = _root;
    if (root == null) return _Empty(onChoose: _choose);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final ws = widget.workspace;

    final items = <Widget Function()>[];
    void walk(String dir, int depth) {
      final err = _errors[dir];
      final kids = _children[dir];
      if (err != null || kids == null || kids.isEmpty) {
        final text = err ?? (kids == null ? 'Cargando…' : 'Carpeta vacía');
        items.add(
          () => Padding(
            padding: EdgeInsets.fromLTRB(26.0 + depth * 14, 5, 12, 5),
            child: Text(text, style: TextStyle(color: err == null ? muted : theme.colorScheme.error, fontSize: 12)),
          ),
        );
        return;
      }
      for (final e in kids) {
        if (e.isDir) {
          final open = _open.contains(e.path);
          items.add(
            () => _FolderRow(
              depth: depth,
              name: e.name,
              icon: open ? Icons.folder_open_outlined : Icons.folder_outlined,
              chevron: open ? Icons.expand_more : Icons.chevron_right,
              onTap: () => _toggle(e.path),
            ),
          );
          if (open) walk(e.path, depth + 1);
        } else {
          final rel = _relative(e.path);
          items.add(
            () => _FolderRow(
              depth: depth,
              name: e.name,
              relativePath: rel,
              selected: ws.openedFile == e.path,
              onTap: () => ws.openFile(e.path),
            ),
          );
        }
      }
    }

    walk(root, 0);
    final name = root.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).lastOrNull ?? root;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
          child: Row(
            children: [
              Icon(Icons.folder_outlined, size: 15, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Tooltip(
                  message: root,
                  waitDuration: const Duration(milliseconds: 500),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              _HeaderButton(tooltip: 'Actualizar', icon: Icons.refresh, onPressed: _refresh),
              _HeaderButton(tooltip: 'Cambiar carpeta…', icon: Icons.drive_folder_upload_outlined, onPressed: _choose),
              _HeaderButton(tooltip: 'Cerrar carpeta', icon: Icons.close, onPressed: () => ws.setFolder(null)),
            ],
          ),
        ),
        Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.4)),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 6),
            itemCount: items.length,
            itemBuilder: (_, i) => items[i](),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onChoose});
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_open_outlined, size: 32, color: muted.withValues(alpha: 0.6)),
            const SizedBox(height: 10),
            Text('Ninguna carpeta abierta', style: TextStyle(color: muted, fontSize: 13)),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: onChoose, child: const Text('Abrir carpeta…')),
            const SizedBox(height: 12),
            Text(
              'También la puede abrir un agente con el servidor MCP.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.tooltip, required this.icon, required this.onPressed});
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    iconSize: 16,
    visualDensity: VisualDensity.compact,
    icon: Icon(icon),
    onPressed: onPressed,
  );
}

class _FolderRow extends StatefulWidget {
  const _FolderRow({
    required this.depth,
    required this.name,
    required this.onTap,
    this.icon,
    this.chevron,
    this.relativePath,
    this.selected = false,
  });

  final int depth;
  final String name;
  final VoidCallback onTap;
  final IconData? icon;
  final IconData? chevron;

  /// Set for files: their path relative to the folder.
  final String? relativePath;

  /// The file is the one open over the diff area.
  final bool selected;

  @override
  State<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends State<_FolderRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final rel = widget.relativePath;
    final row = Material(
      color: widget.selected ? theme.colorScheme.primary.withValues(alpha: 0.14) : Colors.transparent,
      child: InkWell(
        onTap: widget.onTap,
        child: SizedBox(
          height: 26,
          child: Row(
            children: [
              SizedBox(width: 8.0 + widget.depth * 14),
              SizedBox(width: 16, child: widget.chevron == null ? null : Icon(widget.chevron, size: 16, color: muted)),
              const SizedBox(width: 2),
              Icon(widget.icon ?? Icons.insert_drive_file_outlined, size: 15, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: widget.selected ? FontWeight.w600 : null),
                ),
              ),
              if (rel != null && _hover) CopyPathButton(path: rel, size: 13),
              const SizedBox(width: 10),
            ],
          ),
        ),
      ),
    );
    if (rel == null) return row;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(message: rel, waitDuration: const Duration(milliseconds: 600), child: row),
    );
  }
}
