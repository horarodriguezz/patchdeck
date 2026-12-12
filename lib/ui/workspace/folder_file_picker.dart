import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/viewed_file.dart';

/// Files of [all] that contain every word of [query] (case-insensitive),
/// best first: the file name matching the last word, then shorter paths.
List<String> filterFolderFiles(List<String> all, String query, {int limit = 200}) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return all.take(limit).toList();
  final hits = <(int, String)>[];
  for (final f in all) {
    final lower = f.toLowerCase();
    if (!words.every(lower.contains)) continue;
    final name = lower.substring(lower.lastIndexOf('/') + 1);
    final last = words.last;
    final rank = name.startsWith(last)
        ? 0
        : name.contains(last)
        ? 1
        : 2;
    hits.add((rank, f));
  }
  hits.sort((a, b) {
    if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
    if (a.$2.length != b.$2.length) return a.$2.length.compareTo(b.$2.length);
    return a.$2.compareTo(b.$2);
  });
  return [for (final h in hits.take(limit)) h.$2];
}

/// "Ir a archivo" for the folder of the "Archivos" tab (Ctrl+P while a file
/// of it is open): type to filter, arrows to move, Enter to open. Returns
/// the chosen path relative to [root].
Future<String?> showFolderFilePicker(BuildContext context, String root) => showDialog<String>(
  context: context,
  builder: (_) => _FolderFilePicker(root: root),
);

class _FolderFilePicker extends StatefulWidget {
  const _FolderFilePicker({required this.root});
  final String root;

  @override
  State<_FolderFilePicker> createState() => _FolderFilePickerState();
}

class _FolderFilePickerState extends State<_FolderFilePicker> {
  late final Future<List<String>> _files = listFolderFiles(widget.root);
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  int _index = 0;
  List<String> _shown = const [];

  static const double _rowHeight = 30;

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _move(int d) {
    if (_shown.isEmpty) return;
    setState(() => _index = (_index + d).clamp(0, _shown.length - 1));
    if (!_scroll.hasClients) return;
    final top = _index * _rowHeight;
    final p = _scroll.position;
    if (top < p.pixels) _scroll.jumpTo(top);
    if (top + _rowHeight > p.pixels + p.viewportDimension) _scroll.jumpTo(top + _rowHeight - p.viewportDimension);
  }

  bool _picked = false;

  /// Enter can arrive both as a shortcut and as the field's submit: pop once.
  void _pick([int? i]) {
    final k = i ?? _index;
    if (_picked || k < 0 || k >= _shown.length) return;
    _picked = true;
    Navigator.of(context).pop(_shown[k]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Dialog(
      alignment: const Alignment(0, -0.6),
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 460),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () => _move(10),
            const SingleActivator(LogicalKeyboardKey.pageUp): () => _move(-10),
            const SingleActivator(LogicalKeyboardKey.enter): _pick,
            const SingleActivator(LogicalKeyboardKey.numpadEnter): _pick,
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Ir a archivo de la carpeta…',
                    prefixIcon: Icon(Icons.search, size: 18),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() => _index = 0),
                  onSubmitted: (_) => _pick(),
                ),
              ),
              Flexible(
                child: FutureBuilder<List<String>>(
                  future: _files,
                  builder: (context, snap) {
                    final all = snap.data;
                    if (all == null) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
                      );
                    }
                    _shown = filterFolderFiles(all, _text.text);
                    if (_shown.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text('Ningún archivo coincide', style: TextStyle(color: muted, fontSize: 12.5)),
                      );
                    }
                    return ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemExtent: _rowHeight,
                      itemCount: _shown.length,
                      itemBuilder: (_, i) {
                        final rel = _shown[i];
                        final slash = rel.lastIndexOf('/');
                        final name = rel.substring(slash + 1);
                        final dir = slash < 0 ? '' : rel.substring(0, slash);
                        return Material(
                          color: i == _index ? theme.colorScheme.primary.withValues(alpha: 0.14) : Colors.transparent,
                          child: InkWell(
                            onTap: () => _pick(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Row(
                                children: [
                                  Icon(Icons.insert_drive_file_outlined, size: 15, color: muted),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(text: name),
                                          if (dir.isNotEmpty)
                                            TextSpan(
                                              text: '   $dir',
                                              style: TextStyle(color: muted, fontSize: 11.5),
                                            ),
                                        ],
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
